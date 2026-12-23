@preconcurrency import AVFoundation
import Foundation
import Speech

/// Hört dauerhaft über das Mikrofon zu und liefert nach jeder Sprechpause das gesprochene Wort bzw. die Wortgruppe.
/// Erkennung mit Apples SpeechAnalyzer, ausschließlich auf dem Gerät.
@MainActor
final class SpeechListener {
    /// Vorläufig erkannter Text (während des Sprechens)
    var OnPartial: ((String) -> Void)?
    /// Fertig gesprochener Text und ähnlich klingende Alternativen
    var OnUtterance: ((String, [String]) -> Void)?
    var OnLevel: ((Double) -> Void)?
    /// Zuhören wurde von außen beendet (Anruf, Fehler)
    var OnStopped: ((String) -> Void)?

    private let Capture = MicrophoneCapture()
    private var Analyzer: SpeechAnalyzer?
    private var ResultsTask: Task<Void, Never>?
    private var StableTask: Task<Void, Never>?
    private var Assembler = UtteranceAssembler()
    private var ShownText = ""
    private var PauseSeconds = 0.7
    private var IsFinishing = false
    private(set) var IsRunning = false
    private var Observers: [NSObjectProtocol] = []

    /// Während des Vorlesens wird das Mikrofon ignoriert, damit die App sich nicht selbst übersetzt.
    func SetMuted(_ Muted: Bool) { Capture.SetMuted(Muted) }

    func Start(LocaleIdentifier: String, PauseSeconds: Double) async throws {
        guard !IsRunning else { return }
        guard await AVAudioApplication.requestRecordPermission() else {
            throw AppError.Message("Kein Zugriff auf das Mikrofon. Bitte in den iOS-Einstellungen unter Apps → Translate DE → Mikrofon erlauben.")
        }
        guard SpeechTranscriber.isAvailable,
              let Locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: LocaleIdentifier)) else {
            throw AppError.Message("Die Spracherkennung von Apple steht auf diesem Gerät nicht zur Verfügung.")
        }

        let Module = SpeechTranscriber(
            locale: Locale,
            transcriptionOptions: [],
            // Ohne .fastResults: etwas später, aber bei einzelnen Wörtern zuverlässiger
            reportingOptions: [.volatileResults, .alternativeTranscriptions],
            attributeOptions: []
        )
        if let Request = try await AssetInventory.assetInstallationRequest(supporting: [Module]) {
            try await Request.downloadAndInstall()
        }
        guard let Format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [Module]) else {
            throw AppError.Message("Das Sprachmodell für Englisch ist noch nicht bereit. Bitte später erneut versuchen.")
        }

        let NewAnalyzer = SpeechAnalyzer(modules: [Module])
        let (Stream, Continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
        Assembler = UtteranceAssembler()
        ShownText = ""
        self.PauseSeconds = PauseSeconds
        IsFinishing = false

        ResultsTask = Task { [weak self] in
            do {
                for try await Result in Module.results {
                    let Text = String(Result.text.characters)
                    let Alternatives = Result.alternatives.map { String($0.characters) }
                    self?.Handle(Text, Alternatives: Alternatives, IsFinal: Result.isFinal,
                                 Start: Result.range.start.seconds, End: Result.range.end.seconds)
                }
            } catch is CancellationError {
            } catch {
                await self?.StopFromOutside("Spracherkennung beendet: \(error.localizedDescription)")
            }
        }

        do {
            let Session = AVAudioSession.sharedInstance()
            try Session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try Session.setActive(true)
            try await NewAnalyzer.start(inputSequence: Stream)
            Analyzer = NewAnalyzer
            Capture.OnLevel = { [weak self] Level in Task { @MainActor in self?.OnLevel?(Level) } }
            Capture.OnPause = { [weak self] in Task { @MainActor in await self?.FinishUtterance() } }
            try Capture.Start(Target: Format, Continuation: Continuation, PauseSeconds: PauseSeconds)
        } catch {
            Continuation.finish()
            await NewAnalyzer.cancelAndFinishNow()
            ResultsTask?.cancel()
            ResultsTask = nil
            Analyzer = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            throw error
        }
        IsRunning = true
        AddObservers()
    }

    func Stop() async {
        guard IsRunning else { return }
        IsRunning = false
        Observers.forEach(NotificationCenter.default.removeObserver)
        Observers = []
        StableTask?.cancel()
        Capture.Stop()
        try? await Analyzer?.finalizeAndFinishThroughEndOfInput()
        await ResultsTask?.value
        ResultsTask = nil
        Analyzer = nil
        Commit()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: Ergebnisse

    private func Handle(_ Text: String, Alternatives: [String], IsFinal: Bool, Start: Double, End: Double) {
        Assembler.Add(Text, Alternatives: Alternatives, IsFinal: IsFinal, Start: Start, End: End)
        ShowPartial()
    }

    /// Anzeige nur bei tatsächlicher Änderung aktualisieren.
    private func ShowPartial() {
        let Text = Assembler.DisplayText
        guard Text != ShownText else { return }
        ShownText = Text
        OnPartial?(Text)

        // Zweite Absicherung neben der Pausenerkennung (z. B. bei Hintergrundgeräuschen):
        // Ändert sich der Text eine Weile nicht mehr, gilt das Wort als beendet.
        StableTask?.cancel()
        guard IsRunning, !Text.isEmpty else { return }
        let Delay = max(1.6, PauseSeconds + 0.8)
        StableTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Delay))
            guard !Task.isCancelled else { return }
            // Eigener Task: eintreffende Ergebnisse brechen StableTask ab, das Auswerten soll aber weiterlaufen
            Task { await self?.FinishUtterance() }
        }
    }

    /// Sprechpause: Apple soll das bisher Gehörte sofort abschließend auswerten.
    private func FinishUtterance() async {
        guard IsRunning, !IsFinishing, let Analyzer else { return }
        IsFinishing = true
        Assembler.BeginFinish(At: Capture.FedSeconds)
        try? await Analyzer.finalize(through: nil)
        // Das endgültige Ergebnis trifft über ResultsTask ein; höchstens 0,6 s darauf warten
        for _ in 0..<30 where !Assembler.SawFinal {
            try? await Task.sleep(for: .milliseconds(20))
        }
        IsFinishing = false
        guard IsRunning else { return }   // zwischenzeitlich beendet: Stop() übernimmt das Wort
        Commit()
    }

    private func Commit() {
        let Finished = Assembler.Commit()
        if let Finished { OnUtterance?(Finished.Text, Finished.Alternatives) }
        ShowPartial()
    }

    // MARK: Unterbrechungen

    private func AddObservers() {
        let Center = NotificationCenter.default
        Observers.append(Center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] Note in
            let RawType = Note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt ?? 0
            guard AVAudioSession.InterruptionType(rawValue: RawType) == .began else { return }
            Task { @MainActor in await self?.StopFromOutside("Zuhören wurde unterbrochen") }
        })
        // Kopfhörer verbunden oder getrennt: Mikrofon mit dem neuen Gerät neu starten
        Observers.append(Center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.IsRunning else { return }
                do { try self.Capture.Restart() } catch {
                    await self.StopFromOutside("Mikrofon nicht mehr verfügbar")
                }
            }
        })
    }

    private func StopFromOutside(_ Reason: String) async {
        guard IsRunning else { return }
        // Nicht auf ResultsTask warten, falls der Aufruf von dort kommt
        IsRunning = false
        Observers.forEach(NotificationCenter.default.removeObserver)
        Observers = []
        StableTask?.cancel()
        Capture.Stop()
        await Analyzer?.cancelAndFinishNow()
        ResultsTask = nil
        Analyzer = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        OnStopped?(Reason)
    }
}

/// Liest das Mikrofon, wandelt in das Format der Spracherkennung um und erkennt Sprechpausen.
/// Läuft bewusst außerhalb des Main-Threads (Audio-Thread und eigene Warteschlange).
final class MicrophoneCapture: @unchecked Sendable {
    var OnLevel: (@Sendable (Double) -> Void)?
    var OnPause: (@Sendable () -> Void)?

    private let Engine = AVAudioEngine()
    private let ProcessQueue = DispatchQueue(label: "Translate.MicrophoneCapture")
    private var Target: AVAudioFormat?
    private var Continuation: AsyncStream<AnalyzerInput>.Continuation?

    // Nur in ProcessQueue verwenden
    private var Converter: AVAudioConverter?
    private var Muted = false
    private var PauseSeconds = 0.7
    private var NoiseFloor: Double?
    private var SpeechDuration = 0.0
    private var SilenceDuration = 0.0
    private var FedFrames: Int64 = 0

    /// Länge des bisher an die Erkennung übergebenen Tons (Sekunden)
    var FedSeconds: Double {
        ProcessQueue.sync { Double(FedFrames) / (Target?.sampleRate ?? 16000) }
    }

    func Start(Target: AVAudioFormat, Continuation: AsyncStream<AnalyzerInput>.Continuation, PauseSeconds: Double) throws {
        self.Target = Target
        self.Continuation = Continuation
        ProcessQueue.sync {
            self.PauseSeconds = PauseSeconds
            Muted = false
            NoiseFloor = nil
            FedFrames = 0
        }
        try StartEngine()
    }

    func Restart() throws {
        Engine.inputNode.removeTap(onBus: 0)
        Engine.stop()
        try StartEngine()
    }

    func Stop() {
        Engine.inputNode.removeTap(onBus: 0)
        Engine.stop()
        ProcessQueue.sync { }   // noch ausstehende Daten verarbeiten
        Continuation?.finish()
        Continuation = nil
        OnLevel?(0)
    }

    func SetMuted(_ Value: Bool) {
        ProcessQueue.async {
            self.Muted = Value
            self.SpeechDuration = 0
            self.SilenceDuration = 0
        }
    }

    private func StartEngine() throws {
        let Input = Engine.inputNode
        let InputFormat = Input.outputFormat(forBus: 0)
        guard let Target, InputFormat.sampleRate > 0, InputFormat.channelCount > 0,
              let NewConverter = AVAudioConverter(from: InputFormat, to: Target) else {
            throw AppError.Message("Kein Mikrofon verfügbar.")
        }
        NewConverter.primeMethod = .none
        ProcessQueue.sync {
            Converter = NewConverter
            SpeechDuration = 0
            SilenceDuration = 0
        }
        Input.removeTap(onBus: 0)
        Input.installTap(onBus: 0, bufferSize: 2048, format: InputFormat) { [weak self] Buffer, _ in
            guard let self else { return }
            self.ProcessQueue.async { self.Process(Buffer) }
        }
        Engine.prepare()
        try Engine.start()
    }

    private func Process(_ Buffer: AVAudioPCMBuffer) {
        guard !Muted else { return }
        if let Output = Convert(Buffer) {
            FedFrames += Int64(Output.frameLength)
            Continuation?.yield(AnalyzerInput(buffer: Output))
        }
        DetectPause(Buffer)
    }

    private func Convert(_ Buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let Converter, let Target, Converter.inputFormat == Buffer.format else { return nil }
        let Ratio = Target.sampleRate / Buffer.format.sampleRate
        let Capacity = AVAudioFrameCount(Double(Buffer.frameLength) * Ratio + 64)
        guard let Output = AVAudioPCMBuffer(pcmFormat: Target, frameCapacity: Capacity) else { return nil }
        var Supplied = false
        var ConversionError: NSError?
        Converter.convert(to: Output, error: &ConversionError) { _, Status in
            if Supplied {
                Status.pointee = .noDataNow
                return nil
            }
            Supplied = true
            Status.pointee = .haveData
            return Buffer
        }
        return ConversionError == nil && Output.frameLength > 0 ? Output : nil
    }

    private func DetectPause(_ Buffer: AVAudioPCMBuffer) {
        guard let Channel = Buffer.floatChannelData?[0], Buffer.frameLength > 0 else { return }
        let Count = Int(Buffer.frameLength)
        var Sum: Float = 0
        for Index in 0..<Count { Sum += Channel[Index] * Channel[Index] }
        let Decibel = 20 * log10(sqrt(Double(Sum) / Double(Count)) + 1e-9)
        let Duration = Double(Count) / Buffer.format.sampleRate

        // Grundrauschen mitführen, um Sprache von Stille zu unterscheiden
        if let Floor = NoiseFloor {
            NoiseFloor = Decibel < Floor ? Floor * 0.9 + Decibel * 0.1 : Floor + (Decibel - Floor) * 0.005
        } else {
            NoiseFloor = min(Decibel, -45)
        }
        if Decibel > max((NoiseFloor ?? -60) + 10, -55) {
            SpeechDuration += Duration
            SilenceDuration = 0
        } else {
            SilenceDuration += Duration
            if SilenceDuration >= PauseSeconds, SpeechDuration > 0 {
                let WasSpeech = SpeechDuration >= 0.1
                SpeechDuration = 0
                if WasSpeech { OnPause?() }
            }
        }
        OnLevel?(min(1, max(0, (Decibel + 60) / 50)))
    }
}
