import Foundation

/// Setzt aus den laufend eintreffenden Ergebnissen der Spracherkennung das gesprochene Wort zusammen.
/// Apple liefert erst vorläufige und dann endgültige Ergebnisse. Die endgültigen sind manchmal leer oder
/// verstümmelt („Turkey“ → „To“) oder treffen verspätet ein. Diese Klasse fängt das ab.
/// Bewusst ohne Apple-Frameworks, damit sie sich einzeln testen lässt (Tests/main.swift).
struct UtteranceAssembler {
    struct Utterance: Equatable {
        var Text: String
        var Alternatives: [String]
    }

    private struct Bucket {
        var Finals: [String] = []
        var FinalAlternatives: [String] = []
        var SawFinal = false
        var Volatile = ""
        /// Umfangreichste bisher angezeigte Vermutung
        var BestGuess = ""

        var FinalText: String { Finals.joined(separator: " ") }
        var LatestText: String { UtteranceAssembler.Join(FinalText, Volatile) }
        /// Bricht das Ergebnis nachträglich ein, bleibt die bisherige Vermutung stehen.
        var DisplayText: String { UtteranceAssembler.IsTruncated(LatestText, Comparison: BestGuess) ? BestGuess : LatestText }
    }

    /// Toleranz beim Vergleich von Zeitpunkten in der Aufnahme (Sekunden)
    private static let Tolerance = 0.3

    private var Current = Bucket()
    private var Next = Bucket()
    private var Boundary: Double?
    private var CommittedUntil = -1.0
    private var LastCommitted = ""

    var DisplayText: String { Current.DisplayText }
    var SawFinal: Bool { Current.SawFinal }

    /// Neues Ergebnis; Start und End sind Zeitpunkte in der Aufnahme.
    mutating func Add(_ RawText: String, Alternatives: [String], IsFinal: Bool, Start: Double, End: Double) {
        // Nachzügler zu einem schon übernommenen Wort
        if End <= CommittedUntil { return }
        var Text = RawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if Start < CommittedUntil - Self.Tolerance {
            let Remaining = Self.RemovePrefix(LastCommitted, From: Text)
            if Remaining.isEmpty { return }
            Text = Remaining
        }

        // Während ein Wort abgeschlossen wird, kann schon das nächste beginnen
        if let Boundary, Start >= Boundary - Self.Tolerance {
            Self.Apply(Text, Alternatives, IsFinal, To: &Next)
        } else {
            Self.Apply(Text, Alternatives, IsFinal, To: &Current)
        }
    }

    /// Sprechpause: Alles bis zu diesem Zeitpunkt gehört zum laufenden Wort.
    mutating func BeginFinish(At Time: Double) {
        Boundary = Time
    }

    /// Schließt das laufende Wort ab. nil, wenn nichts erkannt wurde.
    mutating func Commit() -> Utterance? {
        let FinishedBucket = Current
        let FinishTime = Boundary
        Boundary = nil

        let FinalText = FinishedBucket.FinalText
        let UseGuess = Self.IsTruncated(FinalText, Comparison: FinishedBucket.BestGuess)
        let Text = UseGuess ? FinishedBucket.BestGuess : FinalText
        guard !Text.isEmpty else {
            // Noch kein Ergebnis: Der Zeitraum bleibt offen, damit ein verspätetes Ergebnis nicht verloren geht
            if !Next.LatestText.isEmpty { Current = Next }
            Next = Bucket()
            return nil
        }
        Current = Next
        Next = Bucket()
        if let FinishTime { CommittedUntil = FinishTime }
        LastCommitted = Text

        var Alternatives = FinishedBucket.Finals.count == 1 ? FinishedBucket.FinalAlternatives : []
        if UseGuess, !FinalText.isEmpty { Alternatives.insert(FinalText, at: 0) }
        return Utterance(Text: Text, Alternatives: Alternatives)
    }

    // MARK: Hilfsfunktionen

    private static func Apply(_ Text: String, _ Alternatives: [String], _ IsFinal: Bool, To Target: inout Bucket) {
        if IsFinal {
            Target.SawFinal = true
            Target.Volatile = ""
            if !Text.isEmpty {
                Target.Finals.append(Text)
                Target.FinalAlternatives = Alternatives
            }
        } else {
            Target.Volatile = Text
            if LetterCount(Target.LatestText) >= LetterCount(Target.BestGuess) { Target.BestGuess = Target.LatestText }
        }
    }

    /// true, wenn Text gegenüber der Vermutung deutlich eingebrochen ist (leer oder unter 60 % der Buchstaben).
    static func IsTruncated(_ Text: String, Comparison: String) -> Bool {
        LetterCount(Comparison) > 0 && Double(LetterCount(Text)) < 0.6 * Double(LetterCount(Comparison))
    }

    private static func LetterCount(_ Text: String) -> Int { Text.filter { $0.isLetter || $0.isNumber }.count }

    private static func Join(_ First: String, _ Second: String) -> String {
        if First.isEmpty { return Second }
        return Second.isEmpty ? First : First + " " + Second
    }

    /// Entfernt ein schon übernommenes Wort am Anfang (ohne Rücksicht auf Großschreibung und Satzzeichen).
    private static func RemovePrefix(_ Prefix: String, From Text: String) -> String {
        func Normalize(_ Word: Substring) -> String { Word.lowercased().filter { $0.isLetter || $0.isNumber } }
        let PrefixWords = Prefix.split(separator: " ").map(Normalize)
        let Words = Text.split(separator: " ")
        guard !PrefixWords.isEmpty, Words.count >= PrefixWords.count,
              Words.prefix(PrefixWords.count).map(Normalize) == PrefixWords else { return Text }
        return Words.dropFirst(PrefixWords.count).joined(separator: " ")
    }
}
