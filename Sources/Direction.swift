import Foundation

/// Übersetzungsrichtung. Jede Richtung hat ihren eigenen Verlauf.
enum Direction: String, Codable, CaseIterable {
    case EnglishToGerman = "en-de"
    case GermanToEnglish = "de-en"

    var Title: String { self == .EnglishToGerman ? "Englisch > Deutsch" : "Deutsch > Englisch" }
    var Reversed: Direction { self == .EnglishToGerman ? .GermanToEnglish : .EnglishToGerman }

    var Source: Locale.Language { Locale.Language(identifier: self == .EnglishToGerman ? "en" : "de") }
    var Target: Locale.Language { Locale.Language(identifier: self == .EnglishToGerman ? "de" : "en") }

    /// „einfach englisch sprechen“
    var SourceAdverb: String { self == .EnglishToGerman ? "englisch" : "deutsch" }
}
