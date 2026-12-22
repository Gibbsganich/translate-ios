import Foundation
import FoundationModels
import Translation
import UIKit

/// Übersetzung Englisch → Deutsch mit Apples Übersetzungsfunktion, ausschließlich auf dem Gerät.
@MainActor
final class Translator {
    static let Source = Locale.Language(identifier: "en")
    static let Target = Locale.Language(identifier: "de")

    private var Session: TranslationSession?
    private var LastTask: Task<Void, Never>?

    static func LanguagesInstalled() async throws -> Bool {
        switch await LanguageAvailability().status(from: Source, to: Target) {
        case .installed: return true
        case .supported: return false
        default: throw AppError.Message("Die Übersetzung Englisch → Deutsch wird auf diesem Gerät nicht unterstützt.")
        }
    }

    /// Übersetzungen laufen nacheinander über dieselbe Sitzung.
    func Translate(_ Text: String) async throws -> String {
        let Previous = LastTask
        let Work = Task { () throws -> String in
            await Previous?.value
            let Current = Session ?? TranslationSession(installedSource: Self.Source, target: Self.Target)
            Session = Current
            do {
                return try await Current.translate(Text).targetText
            } catch {
                Session = nil   // beim nächsten Wort mit neuer Sitzung versuchen
                throw error
            }
        }
        LastTask = Task { _ = try? await Work.value }
        return try await Work.value
    }
}

/// Weitere Bedeutungen eines Wortes mit dem Sprachmodell von Apple Intelligence (auf dem Gerät).
enum MeaningFinder {
    static let MaxWords = 3

    /// nil = verfügbar, sonst Erklärung für die Einstellungen
    static var UnavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available: return nil
        case .unavailable(.appleIntelligenceNotEnabled):
            return "Dafür muss Apple Intelligence in den iOS-Einstellungen eingeschaltet sein."
        case .unavailable(.modelNotReady):
            return "Das Sprachmodell von Apple Intelligence wird noch geladen."
        case .unavailable:
            return "Dieses Gerät unterstützt Apple Intelligence nicht."
        }
    }

    static func Find(_ English: String) async -> [String] {
        guard UnavailableReason == nil else { return [] }
        // Literatur enthält auch drastische Wörter – für reine Textumwandlung die großzügigere Prüfung verwenden
        let Model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        let Session = LanguageModelSession(model: Model, instructions: """
            Du bist ein englisch-deutsches Wörterbuch für Leser englischer Literatur.
            Du erhältst ein englisches Wort oder eine kurze Wortgruppe.
            Nenne die gebräuchlichen deutschen Bedeutungen, die häufigste zuerst, höchstens vier.
            Schreibe jede Bedeutung in eine eigene Zeile: deutsche Übersetzung, dahinter in Klammern
            ein kurzer deutscher Hinweis zum Zusammenhang.
            Hat das Wort nur eine Bedeutung, gib nur eine Zeile aus. Erfinde nichts. Keine weiteren Texte.
            Beispiel für „bank“:
            Bank (Geldinstitut)
            Ufer (Fluss)
            Böschung (Gelände)
            """)
        let Options = GenerationOptions(sampling: .greedy, maximumResponseTokens: 160)
        guard let Answer = try? await Session.respond(to: "Wort: \(English)", options: Options).content else { return [] }
        return Parse(Answer)
    }

    static func Parse(_ Answer: String) -> [String] {
        var Lines: [String] = []
        for RawLine in Answer.components(separatedBy: .newlines) {
            // Aufzählungszeichen oder Nummern am Zeilenanfang entfernen
            let Line = RawLine
                .replacingOccurrences(of: #"^\s*([-–•*]|\d+[.)])\s*"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            guard !Line.isEmpty, Line.count <= 80, !Line.hasSuffix(":"), !Lines.contains(Line) else { continue }
            Lines.append(Line)
        }
        return Array(Lines.prefix(4))
    }
}

/// Bereitet den erkannten Text zum Nachschlagen auf.
@MainActor
enum WordCleaner {
    private static let FillerWords: Set<String> = ["um", "uh", "hmm", "mm", "mhm", "uh-huh", "er", "ah"]
    private static let Checker = UITextChecker()

    /// „Weekend.“ → „weekend“; „London.“ → „London“; Füllwörter → nil
    static func Clean(_ Text: String) -> String? {
        var Result = Text.trimmingCharacters(in: .whitespacesAndNewlines)
        let WordCount = Result.split(separator: " ").count
        if WordCount <= 4 {
            Result = Result.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?…\"“”"))
            Result = LowercaseFirstWord(Result)
        }
        guard Result.contains(where: { $0.isLetter }) else { return nil }
        return FillerWords.contains(Result.lowercased()) ? nil : Result
    }

    /// Die Erkennung schreibt den Satzanfang groß. Klein schreiben, wenn es das Wort auch klein gibt.
    private static func LowercaseFirstWord(_ Text: String) -> String {
        guard let First = Text.split(separator: " ").first.map(String.init),
              First.dropFirst() == First.dropFirst().lowercased(), First != "I", !First.hasPrefix("I'"), !First.hasPrefix("I’") else { return Text }
        let Lower = First.lowercased()
        let Range = Checker.rangeOfMisspelledWord(
            in: Lower, range: NSRange(location: 0, length: Lower.utf16.count), startingAt: 0, wrap: false, language: "en_US"
        )
        return Range.location == NSNotFound ? Lower + Text.dropFirst(First.count) : Text
    }
}
