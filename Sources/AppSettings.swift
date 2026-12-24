import Foundation
import Observation

struct AppError: LocalizedError {
    let Text: String
    static func Message(_ Text: String) -> AppError { AppError(Text: Text) }
    var errorDescription: String? { Text }
}

/// Einstellungen der App, gespeichert in UserDefaults.
@MainActor
@Observable
final class AppSettings {
    /// Übersetzungsrichtung
    var Mode: Direction { didSet { Store.set(Mode.rawValue, forKey: "Direction") } }
    /// Übersetzung nach dem Erkennen automatisch vorlesen
    var SpeakAloud: Bool { didSet { Store.set(SpeakAloud, forKey: "SpeakAloud") } }
    /// Weitere Bedeutungen mit dem Sprachmodell des Geräts ermitteln
    var ShowMeanings: Bool { didSet { Store.set(ShowMeanings, forKey: "ShowMeanings") } }
    /// Englische Aussprache für Erkennung und Vorlesen: en-US oder en-GB
    var RecognitionLocale: String { didSet { Store.set(RecognitionLocale, forKey: "RecognitionLocale") } }
    /// Sprechpause in Sekunden, nach der ein Wort oder Satz als beendet gilt
    var PauseSeconds: Double { didSet { Store.set(PauseSeconds, forKey: "SentencePause") } }
    /// Zuhören nach so vielen Minuten ohne erkanntes Wort beenden (0 = nie)
    var AutoStopMinutes: Int { didSet { Store.set(AutoStopMinutes, forKey: "AutoStopMinutes") } }

    @ObservationIgnored private let Store = UserDefaults.standard

    init() {
        let Defaults = UserDefaults.standard
        Mode = Direction(rawValue: Defaults.string(forKey: "Direction") ?? "") ?? .EnglishToGerman
        SpeakAloud = Defaults.object(forKey: "SpeakAloud") as? Bool ?? false
        ShowMeanings = Defaults.object(forKey: "ShowMeanings") as? Bool ?? true
        RecognitionLocale = Defaults.string(forKey: "RecognitionLocale") ?? "en-US"
        PauseSeconds = Defaults.object(forKey: "SentencePause") as? Double ?? 1.0
        AutoStopMinutes = Defaults.object(forKey: "AutoStopMinutes") as? Int ?? 15
    }
}
