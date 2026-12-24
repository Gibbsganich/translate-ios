import AVFoundation
import Observation
import UIKit

/// Steuert Zuhören, Übersetzen, Vorlesen und Verlauf.
@MainActor
@Observable
final class LookupModel {
    enum ListenState { case Idle, Preparing, Listening }

    private(set) var State = ListenState.Idle
    private(set) var Level = 0.0
    private(set) var PartialText = ""
    private(set) var StatusText = LookupModel.IdleText
    /// Verlauf beider Richtungen, neueste zuerst
    private var AllEntries: [LookupEntry] = HistoryStore.Load()
    /// Groß angezeigter Eintrag je Richtung
    private var SelectedIds: [Direction: UUID] = [:]
    private(set) var MeaningsLoadingId: UUID?
    var ErrorMessage: String?
    /// true: Die Oberfläche soll den Download der Übersetzungssprachen anbieten
    var NeedsLanguageDownload = false

    var Mode: Direction { Prefs.Mode }
    /// Verlauf der aktuellen Richtung
    var Entries: [LookupEntry] { AllEntries.filter { $0.Mode == Mode } }
    var Current: LookupEntry? {
        guard let Id = SelectedIds[Mode] else { return nil }
        return AllEntries.first { $0.Id == Id }
    }

    private static let IdleText = "Tippen, um das Zuhören zu starten"
    private static let FailedText = "–"

    @ObservationIgnored private let Prefs: AppSettings
    @ObservationIgnored private let Listener = SpeechListener()
    @ObservationIgnored private let Voice = Speaker()
    @ObservationIgnored private let Service = Translator()
    @ObservationIgnored private var LastActivity = Date()
    @ObservationIgnored private var IdleTask: Task<Void, Never>?
    /// Getippter Text, der auf den Download der Sprachen wartet
    @ObservationIgnored private var WaitingText: String?

    init(Prefs: AppSettings) {
        self.Prefs = Prefs
        Listener.OnPartial = { [weak self] Text in
            self?.PartialText = Text
            self?.LastActivity = Date()
        }
        Listener.OnUtterance = { [weak self] Text, Alternatives in
            self?.HandleUtterance(Text, Alternatives: Alternatives)
        }
        Listener.OnLevel = { [weak self] Value in self?.Level = Value }
        Listener.OnStopped = { [weak self] Reason in self?.DidStop(Reason) }
        Voice.OnSpeakingChanged = { [weak self] Speaking in
            guard let self else { return }
            self.Listener.SetMuted(Speaking)
            // Vorlesen ohne Zuhören: danach andere Audio-Apps wieder in normaler Lautstärke spielen lassen
            if !Speaking, self.State == .Idle {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
    }

    // MARK: Zuhören

    func Toggle() {
        switch State {
        case .Idle: Task { await Start() }
        case .Listening: Task { await Stop("Zuhören beendet") }
        case .Preparing: break
        }
    }

    private func Start(AfterDownload: Bool = false) async {
        guard State == .Idle else { return }
        State = .Preparing
        StatusText = "Wird vorbereitet … (beim ersten Mal lädt iOS die Sprachmodelle)"
        do {
            guard try await LanguagesReady(AfterDownload: AfterDownload) else {
                State = .Idle
                return
            }
            Voice.Stop()
            let LocaleIdentifier = SpeechLocale(Mode, Target: false)
            try await Listener.Start(LocaleIdentifier: LocaleIdentifier, PauseSeconds: Prefs.PauseSeconds)
            State = .Listening
            StatusText = "Ich höre zu – einfach \(Mode.SourceAdverb) sprechen"
            LastActivity = Date()
            UIApplication.shared.isIdleTimerDisabled = true
            WatchIdleTime()
        } catch {
            State = .Idle
            StatusText = Self.IdleText
            ErrorMessage = error.localizedDescription
        }
    }

    private func Stop(_ Reason: String) async {
        guard State == .Listening else { return }
        State = .Preparing
        Voice.Stop()
        await Listener.Stop()
        DidStop(Reason)
    }

    private func DidStop(_ Reason: String) {
        IdleTask?.cancel()
        IdleTask = nil
        State = .Idle
        Level = 0
        PartialText = ""
        StatusText = Reason
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// Richtung wechseln. Läuft das Zuhören gerade, geht es in der neuen Sprache weiter.
    func SwitchDirection() {
        guard State != .Preparing else { return }
        Task {
            let WasListening = State == .Listening
            if WasListening { await Stop(Self.IdleText) }   // zuletzt Gesprochenes gehört noch zur alten Richtung
            Prefs.Mode = Mode.Reversed
            StatusText = Self.IdleText
            if WasListening { await Start() }
        }
    }

    /// Prüft, ob die Übersetzungssprachen installiert sind, und stößt sonst den Download an.
    private func LanguagesReady(AfterDownload: Bool) async throws -> Bool {
        if try await Translator.LanguagesInstalled(Mode) { return true }
        if AfterDownload {
            StatusText = "Die Sprachen werden noch geladen – bitte gleich noch einmal versuchen"
        } else {
            StatusText = "Übersetzungssprachen werden benötigt"
            NeedsLanguageDownload = true
        }
        return false
    }

    /// Download der Sprachen bestätigt: mit dem weitermachen, was der Nutzer wollte.
    func DownloadFinished() {
        if let Text = WaitingText {
            WaitingText = nil
            Task { await LookUpTyped(Text, AfterDownload: true) }
        } else {
            Task { await Start(AfterDownload: true) }
        }
    }

    func DownloadFailed(_ Reason: String) {
        WaitingText = nil
        ErrorMessage = "Ohne die Übersetzungssprachen kann die App nicht übersetzen. Bitte den Download erlauben (\(Reason))."
    }

    /// Nach längerer Stille abschalten, um den Akku zu schonen.
    private func WatchIdleTime() {
        IdleTask?.cancel()
        IdleTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, let self else { return }
                let Minutes = self.Prefs.AutoStopMinutes
                if Minutes > 0, Date().timeIntervalSince(self.LastActivity) > Double(Minutes) * 60 {
                    // Eigener Task, weil DidStop diesen hier abbricht
                    Task { await self.Stop("Nach \(Minutes) Minuten Stille beendet") }
                    return
                }
            }
        }
    }

    // MARK: Nachschlagen

    /// Getippter Text: genau so übersetzen, wie er eingegeben wurde.
    func LookUpTyped(_ RawText: String, AfterDownload: Bool = false) async {
        let Text = RawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !Text.isEmpty else { return }
        LastActivity = Date()
        do {
            guard try await LanguagesReady(AfterDownload: AfterDownload) else {
                if !AfterDownload { WaitingText = Text }
                return
            }
            LookUp(Text, Alternatives: [])
        } catch {
            ErrorMessage = error.localizedDescription
        }
    }

    private func HandleUtterance(_ Text: String, Alternatives: [String]) {
        PartialText = ""
        LastActivity = Date()
        guard let Cleaned = WordCleaner.Clean(Text, Mode: Mode) else { return }
        var Others: [String] = []
        // Bei Sätzen wären die Alternativen lange, fast gleiche Texte – nur bei Wörtern und kurzen Gruppen anbieten
        if Cleaned.split(separator: " ").count <= WordCleaner.MaxPhraseWords {
            for Alternative in Alternatives {
                guard let Other = WordCleaner.Clean(Alternative, Mode: Mode), Other.lowercased() != Cleaned.lowercased(),
                      !Others.contains(where: { $0.lowercased() == Other.lowercased() }) else { continue }
                Others.append(Other)
            }
        }
        LookUp(Cleaned, Alternatives: Array(Others.prefix(3)))
    }

    /// Alternative gewählt: ersetzt das falsch verstandene Wort im Verlauf.
    func UseAlternative(_ Word: String, For Entry: LookupEntry) {
        let Others = [Entry.SourceText] + Entry.Alternatives.filter { $0 != Word }
        AllEntries.removeAll { $0.Id == Entry.Id }
        LookUp(Word, Alternatives: Others)
    }

    private func LookUp(_ Text: String, Alternatives: [String]) {
        // Schon nachgeschlagen: vorhandenen Eintrag nach oben holen, ohne ihn neu aufzubauen.
        // Im Deutschen ist Groß-/Kleinschreibung wesentlich („Weg“/„weg“), im Englischen nicht.
        let Mode = self.Mode
        if let Index = AllEntries.firstIndex(where: {
            $0.Mode == Mode && (Mode == .GermanToEnglish ? $0.SourceText == Text : $0.SourceText.lowercased() == Text.lowercased())
        }) {
            var Known = AllEntries.remove(at: Index)
            if !Known.TargetText.isEmpty, Known.TargetText != Self.FailedText {
                Known.LookupDate = Date()
                AllEntries.insert(Known, at: 0)
                SelectedIds[Mode] = Known.Id
                HistoryStore.Save(AllEntries)
                SpeakResult(Known)
                return
            }
        }
        let Entry = LookupEntry(Mode: Mode, SourceText: Text, Alternatives: Alternatives)
        AllEntries.insert(Entry, at: 0)
        if AllEntries.count > HistoryStore.MaxEntries { AllEntries.removeLast(AllEntries.count - HistoryStore.MaxEntries) }
        SelectedIds[Mode] = Entry.Id
        Task { await Fill(Entry) }
    }

    private func Fill(_ Entry: LookupEntry) async {
        do {
            let Translation = try await Service.Translate(Entry.SourceText, Mode: Entry.Mode)
            Update(Entry.Id) { $0.TargetText = Translation }
            var Finished = Entry
            Finished.TargetText = Translation
            SpeakResult(Finished)
        } catch {
            Update(Entry.Id) { $0.TargetText = Self.FailedText }
            StatusText = "Übersetzung nicht möglich: \(error.localizedDescription)"
        }

        guard Prefs.ShowMeanings, Entry.WordCount <= MeaningFinder.MaxWords else { return }
        MeaningsLoadingId = Entry.Id
        let Meanings = await MeaningFinder.Find(Entry.SourceText, Mode: Entry.Mode)
        if MeaningsLoadingId == Entry.Id { MeaningsLoadingId = nil }
        Update(Entry.Id) { $0.Meanings = Meanings }
    }

    private func Update(_ Id: UUID, _ Change: (inout LookupEntry) -> Void) {
        guard let Index = AllEntries.firstIndex(where: { $0.Id == Id }) else { return }
        Change(&AllEntries[Index])
        HistoryStore.Save(AllEntries)
    }

    // MARK: Vorlesen und Verlauf

    /// Sprache für Erkennung und Vorlesen
    private func SpeechLocale(_ Mode: Direction, Target: Bool) -> String {
        let IsEnglish = (Mode == .EnglishToGerman) != Target
        return IsEnglish ? Prefs.RecognitionLocale : "de-DE"
    }

    /// Automatisches Vorlesen, falls der Lautsprecher eingeschaltet ist.
    private func SpeakResult(_ Entry: LookupEntry) {
        if Prefs.SpeakAloud, State != .Preparing, Entry.Mode == Mode { Speak(Entry, Target: true) }
    }

    func Speak(_ Entry: LookupEntry, Target: Bool) {
        if State == .Idle {
            let Session = AVAudioSession.sharedInstance()
            try? Session.setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
            try? Session.setActive(true)
        }
        Voice.Speak(Target ? Entry.TargetText : Entry.SourceText, Language: SpeechLocale(Entry.Mode, Target: Target))
    }

    func ToggleSpeakAloud() {
        Prefs.SpeakAloud.toggle()
        if !Prefs.SpeakAloud { Voice.Stop() }
    }

    func Select(_ Entry: LookupEntry) { SelectedIds[Entry.Mode] = Entry.Id }

    func Delete(_ Entry: LookupEntry) {
        AllEntries.removeAll { $0.Id == Entry.Id }
        HistoryStore.Save(AllEntries)
    }

    /// Löscht nur den Verlauf der aktuellen Richtung.
    func DeleteAll() {
        AllEntries.removeAll { $0.Mode == Mode }
        SelectedIds[Mode] = nil
        HistoryStore.Save(AllEntries)
    }
}
