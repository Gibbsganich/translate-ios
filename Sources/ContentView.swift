import SwiftUI
import Translation
import UIKit

/// Hauptansicht: oben das aktuelle Wort, darunter der Verlauf, unten Tastatur, Knopf zum Zuhören und Lautsprecher.
struct ContentView: View {
    @Environment(AppSettings.self) private var Prefs
    @Environment(LookupModel.self) private var Model

    @State private var ShowSettings = false
    @State private var ShowClearConfirm = false
    @State private var DictionaryTerm: DictionaryWord?
    @State private var ShowInput = false
    @State private var InputText = ""
    @FocusState private var InputFocused: Bool
    @State private var DownloadConfig: TranslationSession.Configuration?

    var body: some View {
        @Bindable var Model = Model
        NavigationStack {
            VStack(spacing: 0) {
                HeardLine
                CurrentCard
                Divider()
                // Beim Tippen braucht die Tastatur den Platz
                if !ShowInput {
                    HistoryList
                    Divider()
                }
                ListenPanel
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(Model.Mode.Title, action: Model.SwitchDirection)
                        .font(.headline)
                        .fixedSize()
                        .disabled(Model.State == .Preparing)
                        .accessibilityHint("Übersetzungsrichtung umkehren")
                }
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
        .confirmationDialog("Verlauf \(Model.Mode.Title) löschen?", isPresented: $ShowClearConfirm, titleVisibility: .visible) {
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
            let NewConfig = TranslationSession.Configuration(source: Model.Mode.Source, target: Model.Mode.Target)
            if DownloadConfig == NewConfig {
                DownloadConfig?.invalidate()
            } else {
                DownloadConfig = NewConfig
            }
        }
        .translationTask(DownloadConfig) { Session in
            do {
                try await Session.prepareTranslation()
                Model.DownloadFinished()
            } catch {
                Model.DownloadFailed(error.localizedDescription)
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
                        "Noch nichts übersetzt", systemImage: "book",
                        description: Text("Auf das Mikrofon tippen und \(Model.Mode.SourceAdverb) sprechen – ein Wort oder einen ganzen Satz. Oder über die Tastatur eingeben.")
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
        SpokenText(Entry, Target: false, Font: .title3, Style: .secondary)

        if Entry.TargetText.isEmpty {
            ProgressView().frame(height: 48)
        } else {
            SpokenText(Entry, Target: true,
                       Font: .system(size: Entry.TargetText.count > 40 ? 24 : 40, weight: .bold), Style: .primary)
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

        if Entry.WordCount <= WordCleaner.MaxPhraseWords {
            Button("Im Wörterbuch nachschlagen", systemImage: "character.book.closed") {
                DictionaryTerm = DictionaryWord(Term: Entry.SourceText)
            }
            .font(.subheadline)
            .padding(.top, 2)
        }
    }

    /// Text, der beim Antippen vorgelesen wird.
    private func SpokenText(_ Entry: LookupEntry, Target: Bool, Font: Font, Style: HierarchicalShapeStyle) -> some View {
        Button {
            Model.Speak(Entry, Target: Target)
        } label: {
            HStack(spacing: 10) {
                Text(Target ? Entry.TargetText : Entry.SourceText).font(Font).foregroundStyle(Style)
                Image(systemName: "speaker.wave.2").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Vorlesen")
    }

    // MARK: Verlauf

    private var HistoryList: some View {
        List {
            Section("Verlauf \(Model.Mode.Title)") {
                ForEach(Model.Entries) { Entry in
                    Button {
                        Model.Select(Entry)
                    } label: {
                        HStack(alignment: .firstTextBaseline) {
                            Text(Entry.SourceText).foregroundStyle(.secondary)
                            Spacer(minLength: 16)
                            Text(Entry.TargetText).multilineTextAlignment(.trailing)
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

    // MARK: Unterer Bereich

    private var ListenPanel: some View {
        VStack(spacing: 6) {
            if ShowInput { InputField }
            HStack(spacing: 36) {
                PanelButton(Symbol: ShowInput ? "keyboard.chevron.compact.down" : "keyboard",
                            Label: ShowInput ? "Eingabe schließen" : "Text eingeben", IsActive: ShowInput) {
                    ShowInput.toggle()
                    InputFocused = ShowInput
                    if !ShowInput { InputText = "" }
                }
                ListenButton
                PanelButton(Symbol: Prefs.SpeakAloud ? "speaker.wave.2.fill" : "speaker.slash.fill",
                            Label: Prefs.SpeakAloud ? "Vorlesen ausschalten" : "Vorlesen einschalten",
                            IsActive: Prefs.SpeakAloud, Action: Model.ToggleSpeakAloud)
            }
            Text(Model.StatusText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private var ListenButton: some View {
        Button(action: Model.Toggle) {
            ZStack {
                Circle()
                    .fill(Model.State == .Listening ? Color.red : Color.accentColor)
                    .frame(width: 62, height: 62)
                    .shadow(color: .red.opacity(Model.State == .Listening ? 0.5 : 0), radius: 3 + Model.Level * 14)
                if Model.State == .Preparing {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: Model.State == .Listening ? "stop.fill" : "mic.fill")
                        .font(.system(size: 25))
                        .foregroundStyle(.white)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(Model.State == .Preparing)
        .accessibilityLabel(Model.State == .Listening ? "Zuhören beenden" : "Zuhören starten")
    }

    private func PanelButton(Symbol: String, Label: String, IsActive: Bool, Action: @escaping () -> Void) -> some View {
        Button(action: Action) {
            Image(systemName: Symbol)
                .font(.title2)
                .foregroundStyle(IsActive ? Color.accentColor : Color.secondary)
                .frame(width: 52, height: 52)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Label)
    }

    /// Eingabe über die Tastatur; nach dem Absenden bleibt das Feld für das nächste Wort offen.
    private var InputField: some View {
        HStack(spacing: 8) {
            TextField("\(Model.Mode.SourceAdverb.capitalized)es Wort oder Satz", text: $InputText)
                .textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($InputFocused)
                .onSubmit(SubmitInput)
            Button("Übersetzen", systemImage: "arrow.up.circle.fill", action: SubmitInput)
                .labelStyle(.iconOnly)
                .font(.title2)
                .disabled(InputText.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .frame(maxWidth: 600)
    }

    private func SubmitInput() {
        let Text = InputText
        InputText = ""
        InputFocused = true
        Task { await Model.LookUpTyped(Text) }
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
