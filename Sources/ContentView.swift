import SwiftUI
import Translation
import UIKit

/// Hauptansicht: oben das aktuelle Wort, darunter der Verlauf, unten der Knopf zum Zuhören.
struct ContentView: View {
    @Environment(AppSettings.self) private var Prefs
    @Environment(LookupModel.self) private var Model

    @State private var ShowSettings = false
    @State private var ShowClearConfirm = false
    @State private var DictionaryTerm: DictionaryWord?
    @State private var DownloadConfig: TranslationSession.Configuration?

    var body: some View {
        @Bindable var Model = Model
        NavigationStack {
            VStack(spacing: 0) {
                HeardLine
                CurrentCard
                Divider()
                HistoryList
                Divider()
                ListenPanel
            }
            .navigationTitle("Translate DE")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    ShareLink(item: HistoryStore.ExportText(Model.Entries)) {
                        Label("Vokabelliste teilen", systemImage: "square.and.arrow.up")
                    }
                    .disabled(Model.Entries.isEmpty)
                    Button("Verlauf löschen", systemImage: "trash") { ShowClearConfirm = true }
                        .disabled(Model.Entries.isEmpty)
                    Button("Einstellungen", systemImage: "gearshape") { ShowSettings = true }
                }
            }
        }
        .sheet(isPresented: $ShowSettings) { SettingsView(Prefs: Prefs, IsListening: Model.State != .Idle) }
        .sheet(item: $DictionaryTerm) { Word in
            DictionaryView(Term: Word.Term).ignoresSafeArea()
        }
        .confirmationDialog("Den gesamten Verlauf löschen?", isPresented: $ShowClearConfirm, titleVisibility: .visible) {
            Button("Verlauf löschen", role: .destructive) { Model.DeleteAll() }
        }
        .alert("Hinweis", isPresented: Binding(get: { Model.ErrorMessage != nil }, set: { if !$0 { Model.ErrorMessage = nil } })) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(Model.ErrorMessage ?? "")
        }
        // Einmalig: iOS fragt, ob Englisch und Deutsch für die Übersetzung geladen werden dürfen
        .onChange(of: Model.NeedsLanguageDownload) { _, Needed in
            guard Needed else { return }
            Model.NeedsLanguageDownload = false
            if DownloadConfig == nil {
                DownloadConfig = TranslationSession.Configuration(source: Translator.Source, target: Translator.Target)
            } else {
                DownloadConfig?.invalidate()
            }
        }
        .translationTask(DownloadConfig) { Session in
            do {
                try await Session.prepareTranslation()
                Task { await Model.Start(AfterDownload: true) }
            } catch {
                Model.ErrorMessage = "Ohne die Übersetzungssprachen kann die App nicht übersetzen. Bitte den Download erlauben (\(error.localizedDescription))."
            }
        }
    }

    // MARK: Aktuelles Wort

    /// Feste Zeile für das gerade Gehörte. Das letzte Wort darunter bleibt dabei stehen, damit nichts flackert.
    private var HeardLine: some View {
        Text(Model.PartialText.isEmpty ? " " : "Gehört: \(Model.PartialText)")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.head)
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .accessibilityHidden(Model.PartialText.isEmpty)
    }

    private var CurrentCard: some View {
        ScrollView {
            VStack(spacing: 10) {
                if let Entry = Model.Current {
                    EntryDetail(Entry)
                } else {
                    ContentUnavailableView(
                        "Noch kein Wort", systemImage: "book",
                        description: Text("Unten auf den Knopf tippen und beim Lesen ein englisches Wort laut sprechen.")
                    )
                }
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .frame(maxHeight: .infinity)
        .scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder
    private func EntryDetail(_ Entry: LookupEntry) -> some View {
        SpokenText(Entry.English, Language: Prefs.RecognitionLocale, Font: .title3, Style: .secondary)

        if Entry.German.isEmpty {
            ProgressView().frame(height: 48)
        } else {
            SpokenText(Entry.German, Language: "de-DE",
                       Font: .system(size: Entry.German.count > 40 ? 24 : 40, weight: .bold), Style: .primary)
        }

        if !Entry.Meanings.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Bedeutungen (KI)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(Entry.Meanings, id: \.self) { Meaning in
                    Text(Meaning).font(.body)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
        } else if Model.MeaningsLoadingId == Entry.Id {
            Label("Bedeutungen werden ermittelt …", systemImage: "ellipsis")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }

        if !Entry.Alternatives.isEmpty {
            VStack(spacing: 6) {
                Text("Falsch verstanden? Gemeint war:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    ForEach(Entry.Alternatives, id: \.self) { Word in
                        Button(Word) { Model.UseAlternative(Word, For: Entry) }
                            .buttonStyle(.bordered)
                            .lineLimit(1)
                    }
                }
            }
        }

        Button("Im Wörterbuch nachschlagen", systemImage: "character.book.closed") {
            DictionaryTerm = DictionaryWord(Term: Entry.English)
        }
        .font(.subheadline)
        .padding(.top, 2)
    }

    /// Text, der beim Antippen vorgelesen wird.
    private func SpokenText(_ Text: String, Language: String, Font: Font, Style: HierarchicalShapeStyle) -> some View {
        Button {
            Model.Speak(Text, Language: Language)
        } label: {
            HStack(spacing: 10) {
                SwiftUI.Text(Text).font(Font).foregroundStyle(Style)
                Image(systemName: "speaker.wave.2").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Vorlesen")
    }

    // MARK: Verlauf

    private var HistoryList: some View {
        List {
            Section("Verlauf") {
                ForEach(Model.Entries) { Entry in
                    Button {
                        Model.CurrentId = Entry.Id
                    } label: {
                        HStack(alignment: .firstTextBaseline) {
                            Text(Entry.English).foregroundStyle(.secondary)
                            Spacer(minLength: 16)
                            Text(Entry.German).multilineTextAlignment(.trailing)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button("Löschen", role: .destructive) { Model.Delete(Entry) }
                    }
                }
            }
        }
        .listStyle(.plain)
        .frame(maxWidth: 700, maxHeight: .infinity)
    }

    // MARK: Zuhören

    private var ListenPanel: some View {
        @Bindable var Prefs = Prefs
        return VStack(spacing: 10) {
            Button(action: Model.Toggle) {
                ZStack {
                    Circle()
                        .fill(Model.State == .Listening ? Color.red : Color.accentColor)
                        .frame(width: 76, height: 76)
                        .shadow(color: .red.opacity(Model.State == .Listening ? 0.5 : 0), radius: 4 + Model.Level * 18)
                    if Model.State == .Preparing {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: Model.State == .Listening ? "stop.fill" : "mic.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(.white)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(Model.State == .Preparing)
            .accessibilityLabel(Model.State == .Listening ? "Zuhören beenden" : "Zuhören starten")

            Text(Model.StatusText)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)

            Toggle("Vorlesen", systemImage: "speaker.wave.2", isOn: $Prefs.SpeakAloud)
                .frame(maxWidth: 220)
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }
}

struct DictionaryWord: Identifiable {
    let Term: String
    var id: String { Term }
}

/// Das in iOS eingebaute Wörterbuch.
struct DictionaryView: UIViewControllerRepresentable {
    let Term: String

    func makeUIViewController(context: Context) -> UIReferenceLibraryViewController {
        UIReferenceLibraryViewController(term: Term)
    }

    func updateUIViewController(_ Controller: UIReferenceLibraryViewController, context: Context) { }
}
