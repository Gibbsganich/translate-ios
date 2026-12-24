import Foundation

/// Ein nachgeschlagenes Wort oder ein übersetzter Satz.
struct LookupEntry: Identifiable, Codable, Equatable {
    var Id = UUID()
    var Mode: Direction
    var SourceText: String
    var TargetText = ""
    var Meanings: [String] = []
    /// Ähnlich klingende Erkennungen, z. B. „night“ zu „knight“
    var Alternatives: [String] = []
    var LookupDate = Date()

    var id: UUID { Id }
    var WordCount: Int { SourceText.split(separator: " ").count }

    /// Bis Version 1.0.4 hießen die Felder „English“ und „German“, es gab nur Englisch > Deutsch.
    private enum CodingKeys: String, CodingKey {
        case Id, Mode, SourceText = "English", TargetText = "German", Meanings, Alternatives, LookupDate
    }

    init(Mode: Direction, SourceText: String, Alternatives: [String]) {
        self.Mode = Mode
        self.SourceText = SourceText
        self.Alternatives = Alternatives
    }

    init(from Source: Decoder) throws {
        let Values = try Source.container(keyedBy: CodingKeys.self)
        Id = try Values.decode(UUID.self, forKey: .Id)
        Mode = try Values.decodeIfPresent(Direction.self, forKey: .Mode) ?? .EnglishToGerman
        SourceText = try Values.decode(String.self, forKey: .SourceText)
        TargetText = try Values.decodeIfPresent(String.self, forKey: .TargetText) ?? ""
        Meanings = try Values.decodeIfPresent([String].self, forKey: .Meanings) ?? []
        Alternatives = try Values.decodeIfPresent([String].self, forKey: .Alternatives) ?? []
        LookupDate = try Values.decodeIfPresent(Date.self, forKey: .LookupDate) ?? Date()
    }
}

/// Speichert den Verlauf beider Richtungen als JSON-Datei im Speicherbereich der App.
enum HistoryStore {
    static let MaxEntries = 4000
    private static var FileUrl: URL { URL.documentsDirectory.appending(path: "History.json") }

    static func Load() -> [LookupEntry] {
        guard let Content = try? Data(contentsOf: FileUrl) else { return [] }
        return (try? JSONDecoder().decode([LookupEntry].self, from: Content)) ?? []
    }

    static func Save(_ Entries: [LookupEntry]) {
        guard let Content = try? JSONEncoder().encode(Entries) else { return }
        try? Content.write(to: FileUrl, options: .atomic)
    }

    /// Vokabelliste als Text: eine Zeile je Eintrag, mit Tabulator getrennt (lässt sich in Excel einfügen).
    static func ExportText(_ Entries: [LookupEntry]) -> String {
        Entries.filter { !$0.TargetText.isEmpty }.map { Entry in
            ([Entry.SourceText, Entry.TargetText] + (Entry.Meanings.isEmpty ? [] : [Entry.Meanings.joined(separator: "; ")]))
                .joined(separator: "\t")
        }.joined(separator: "\n")
    }
}
