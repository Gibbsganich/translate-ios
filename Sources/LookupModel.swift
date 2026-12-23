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
    private(set) var StatusText = "Tippen, um das Zuhören zu starten"
    private(set) var Entries: [LookupEntry] = HistoryStore.Load()
    /// Aktuell groß angezeigtes Wort
    var CurrentId: UUID?
    private(set) var MeaningsLoadingId: UUID?
    var ErrorMessage: String?
    /// true: Die Oberfläche soll den Download der Übersetzungssprachen anbieten
    var NeedsLanguageDownload = false

    var Current: LookupEntry? { Entries.first { $0.Id == CurrentId } }

    @ObservationIgnored private let Prefs: AppSettings
    @ObservationIgnored private let Listener = SpeechListener()
    @ObservationIgnored private let Voice = Speaker()
    @ObservationIgnored private let Service = Translator()
    @ObservationIgnored private var LastActivity = Date()
    @ObservationIgnored private var IdleTask: Task<Void, Never>?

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
        Voice.OnSpeakingChanged = { [weak self] Speaking in self?.Listener.SetMuted(Speaking) }
    }

    // MARK: Zuhören

    func Toggle() {
        switch State {
        case .Idle: Task { await Start() }
        case .Listening: Task { await Stop("Zuhören beendet") }
        case .Preparing: break
        }
    }

    func Start(AfterDownload: Bool = false) async {
        guard State == .Idle else { return }
        State = .Preparing
        StatusText = "Wird vorbereitet … (beim ersten Mal lädt iOS die Sprachmodelle)"
        do {
            guard try await Translator.LanguagesInstalled() else {
                State = .Idle
                if AfterDownload {
                    StatusText = "Die Sprachen werden noch geladen – bitte gleich noch einmal tippen"
                } else {
                    StatusText = "Übersetzungssprachen werden benötigt"
                    NeedsLanguageDownload = true
                }
                return
            }
            Voice.Stop()
            try await Listener.Start(LocaleIdentifier: Prefs.RecognitionLocale, PauseSeconds: Prefs.PauseSeconds)
            State = .Listening
            StatusText = "Ich höre zu – einfach ein englisches Wort sprechen"
            LastActivity = Date()
            UIApplication.shared.isIdleTimerDisabled = true
            WatchIdleTime()
        } catch {
            State = .Idle
            StatusText = "Tippen, um das Zuhören zu starten"
            ErrorMessage = error.localizedDescription
        }
    }

    func Stop(_ Reason: String) async {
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

    private func HandleUtterance(_ Text: String, Alternatives: [String]) {
        PartialText = ""
        LastActivity = Date()
        guard let Word = WordCleaner.Clean(Text) else { return }
        var Others: [String] = []
        for Alternative in Alternatives {
            guard let Cleaned = WordCleaner.Clean(Alternative), Cleaned.lowercased() != Word.lowercased(),
                  !Others.contains(where: { $0.lowercased() == Cleaned.lowercased() }) else { continue }
            Others.append(Cleaned)
        }
        LookUp(Word, Alternatives: Array(Others.prefix(3)))
    }

    /// Alternative gewählt: ersetzt das falsch verstandene Wort im Verlauf.
    func UseAlternative(_ Word: String, For Entry: LookupEntry) {
        let Others = [Entry.English] + Entry.Alternatives.filter { $0 != Word }
        Entries.removeAll { $0.Id == Entry.Id }
        LookUp(Word, Alternatives: Others)
    }

    private func LookUp(_ Word: String, Alternatives: [String]) {
        // Schon nachgeschlagen: vorhandenen Eintrag nach oben holen, ohne ihn neu aufzubauen
        if let Index = Entries.firstIndex(where: { $0.English.lowercased() == Word.lowercased() }) {
            var Known = Entries[Index]
            if !Known.German.isEmpty, Known.German != "–" {
                Known.LookupDate = Date()
                if Index > 0 { Entries.remove(at: Index); Entries.insert(Known, at: 0) } else { Entries[0] = Known }
                CurrentId = Known.Id
                HistoryStore.Save(Entries)
                if Prefs.SpeakAloud, State == .Listening { Voice.Speak(Known.German, Language: "de-DE") }
                return
            }
            Entries.remove(at: Index)
        }
        let Entry = LookupEntry(English: Word, Alternatives: Alternatives)
        Entries.insert(Entry, at: 0)
        if Entries.count > HistoryStore.MaxEntries { Entries.removeLast(Entries.count - HistoryStore.MaxEntries) }
        CurrentId = Entry.Id
        Task { await Fill(Entry.Id, Word: Word) }
    }

    private func Fill(_ Id: UUID, Word: String) async {
        do {
            let German = try await Service.Translate(Word)
            Update(Id) { $0.German = German }
            if Prefs.SpeakAloud, State == .Listening { Voice.Speak(German, Language: "de-DE") }
        } catch {
            Update(Id) { $0.German = "–" }
            StatusText = "Übersetzung nicht möglich: \(error.localizedDescription)"
        }

        guard Prefs.ShowMeanings, Word.split(separator: " ").count <= MeaningFinder.MaxWords else { return }
        MeaningsLoadingId = Id
        let Meanings = await MeaningFinder.Find(Word)
        if MeaningsLoadingId == Id { MeaningsLoadingId = nil }
        Update(Id) { $0.Meanings = Meanings }
    }

    private func Update(_ Id: UUID, _ Change: (inout LookupEntry) -> Void) {
        guard let Index = Entries.firstIndex(where: { $0.Id == Id }) else { return }
        Change(&Entries[Index])
        HistoryStore.Save(Entries)
    }

    // MARK: Vorlesen und Verlauf

    func Speak(_ Text: String, Language: String) {
        if State == .Idle {
            let Session = AVAudioSession.sharedInstance()
            try? Session.setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
            try? Session.setActive(true)
        }
        Voice.Speak(Text, Language: Language)
    }

    func Delete(_ Entry: LookupEntry) {
        Entries.removeAll { $0.Id == Entry.Id }
        HistoryStore.Save(Entries)
    }

    func DeleteAll() {
        Entries = []
        CurrentId = nil
        HistoryStore.Save(Entries)
    }
}
