import Foundation
import FoundationModels
import NaturalLanguage
import Translation
import UIKit

/// Übersetzung zwischen Englisch und Deutsch mit Apples Übersetzungsfunktion, ausschließlich auf dem Gerät.
@MainActor
final class Translator {
    private var Sessions: [Direction: TranslationSession] = [:]
    private var LastTask: Task<Void, Never>?

    static func LanguagesInstalled(_ Mode: Direction) async throws -> Bool {
        switch await LanguageAvailability().status(from: Mode.Source, to: Mode.Target) {
        case .installed: return true
        case .supported: return false
        default: throw AppError.Message("Die Übersetzung \(Mode.Title) wird auf diesem Gerät nicht unterstützt.")
        }
    }

    /// Übersetzungen laufen nacheinander über eine Sitzung je Richtung.
    func Translate(_ Text: String, Mode: Direction) async throws -> String {
        let Previous = LastTask
        let Work = Task { () throws -> String in
            await Previous?.value
            let Current = Sessions[Mode] ?? TranslationSession(installedSource: Mode.Source, target: Mode.Target)
            Sessions[Mode] = Current
            do {
                return try await Current.translate(Text).targetText
            } catch {
                Sessions[Mode] = nil   // beim nächsten Wort mit neuer Sitzung versuchen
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

    static func Find(_ Word: String, Mode: Direction) async -> [String] {
        guard UnavailableReason == nil else { return [] }
        // Literatur enthält auch drastische Wörter – für reine Textumwandlung die großzügigere Prüfung verwenden
        let Model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        let Session = LanguageModelSession(model: Model, instructions: Mode == .EnglishToGerman ? """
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
            """ : """
            Du bist ein deutsch-englisches Wörterbuch.
            Du erhältst ein deutsches Wort oder eine kurze Wortgruppe.
            Nenne die gebräuchlichen englischen Übersetzungen, die häufigste zuerst, höchstens vier.
            Schreibe jede Übersetzung in eine eigene Zeile: englisches Wort, dahinter in Klammern
            ein kurzer deutscher Hinweis zum Zusammenhang.
            Gibt es nur eine Übersetzung, gib nur eine Zeile aus. Erfinde nichts. Keine weiteren Texte.
            Beispiel für „Schloss“:
            castle (Gebäude)
            palace (prächtiger Wohnsitz)
            lock (an einer Tür)
            """)
        let Options = GenerationOptions(sampling: .greedy, maximumResponseTokens: 160)
        guard let Answer = try? await Session.respond(to: "Wort: \(Word)", options: Options).content else { return [] }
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
    /// Bis zu dieser Länge gilt der Text als Wort bzw. Wortgruppe, darüber als Satz
    static let MaxPhraseWords = 4
    private static let FillerWords: [Direction: Set<String>] = [
        .EnglishToGerman: ["um", "uh", "hmm", "mm", "mhm", "uh-huh", "er", "ah"],
        .GermanToEnglish: ["äh", "ähm", "öh", "hm", "hmm", "mm", "mhm", "ah"]
    ]
    private static let Checker = UITextChecker()

    /// „Weekend.“ → „weekend“; „London.“ → „London“; Füllwörter → nil; Sätze bleiben unverändert
    static func Clean(_ Text: String, Mode: Direction) -> String? {
        var Result = Text.trimmingCharacters(in: .whitespacesAndNewlines)
        if Result.split(separator: " ").count <= MaxPhraseWords {
            // Ein Fragezeichen spricht für einen kurzen Satz („Where are you?“)
            if !Result.hasSuffix("?") {
                Result = Result.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!…\"“”„"))
                Result = LowercaseFirstWord(Result, Mode: Mode)
            }
        }
        guard Result.contains(where: { $0.isLetter }) else { return nil }
        return FillerWords[Mode, default: []].contains(Result.lowercased()) ? nil : Result
    }

    /// Die Erkennung schreibt den Satzanfang groß. Klein schreiben, wenn es das Wort auch klein gibt.
    private static func LowercaseFirstWord(_ Text: String, Mode: Direction) -> String {
        guard let First = Text.split(separator: " ").first.map(String.init),
              First.dropFirst() == First.dropFirst().lowercased(), First != "I", !First.hasPrefix("I'"), !First.hasPrefix("I’") else { return Text }
        if Mode == .GermanToEnglish, IsGermanNoun(First, In: Text) { return Text }
        let Lower = First.lowercased()
        let Range = Checker.rangeOfMisspelledWord(
            in: Lower, range: NSRange(location: 0, length: Lower.utf16.count), startingAt: 0, wrap: false,
            language: Mode == .EnglishToGerman ? "en_US" : "de_DE"
        )
        return Range.location == NSNotFound ? Lower + Text.dropFirst(First.count) : Text
    }

    /// „Weg“ (way) und „weg“ (away) unterscheiden: Substantive bleiben groß.
    private static func IsGermanNoun(_ Word: String, In Text: String) -> Bool {
        let Tagger = NLTagger(tagSchemes: [.lexicalClass])
        Tagger.string = Text
        Tagger.setLanguage(.german, range: Text.startIndex..<Text.endIndex)
        return Tagger.tag(at: Text.startIndex, unit: .word, scheme: .lexicalClass).0 == .noun
    }
}
