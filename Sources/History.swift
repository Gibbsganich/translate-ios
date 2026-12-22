import Foundation

/// Ein nachgeschlagenes Wort (oder eine Wortgruppe).
struct LookupEntry: Identifiable, Codable, Equatable {
    var Id = UUID()
    var English: String
    var German: String = ""
    var Meanings: [String] = []
    /// Ähnlich klingende Erkennungen, z. B. „night“ zu „knight“
    var Alternatives: [String] = []
    var LookupDate = Date()

    var id: UUID { Id }
}

/// Speichert den Verlauf als JSON-Datei im Speicherbereich der App.
enum HistoryStore {
    static let MaxEntries = 2000
    private static var FileUrl: URL { URL.documentsDirectory.appending(path: "History.json") }

    static func Load() -> [LookupEntry] {
        guard let Data = try? Data(contentsOf: FileUrl) else { return [] }
        return (try? JSONDecoder().decode([LookupEntry].self, from: Data)) ?? []
    }

    static func Save(_ Entries: [LookupEntry]) {
        guard let Data = try? JSONEncoder().encode(Entries) else { return }
        try? Data.write(to: FileUrl, options: .atomic)
    }

    /// Vokabelliste als Text: eine Zeile je Wort, mit Tabulator getrennt (lässt sich in Excel einfügen).
    static func ExportText(_ Entries: [LookupEntry]) -> String {
        Entries.filter { !$0.German.isEmpty }.map { Entry in
            ([Entry.English, Entry.German] + (Entry.Meanings.isEmpty ? [] : [Entry.Meanings.joined(separator: "; ")]))
                .joined(separator: "\t")
        }.joined(separator: "\n")
    }
}
