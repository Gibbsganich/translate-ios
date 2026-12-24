import SwiftUI

struct SettingsView: View {
    @Bindable var Prefs: AppSettings
    let IsListening: Bool
    @Environment(\.dismiss) private var Dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Englische Aussprache", selection: $Prefs.RecognitionLocale) {
                        Text("Amerikanisch").tag("en-US")
                        Text("Britisch").tag("en-GB")
                    }
                    Picker("Sprechpause", selection: $Prefs.PauseSeconds) {
                        Text("Kurz").tag(0.7)
                        Text("Normal").tag(1.0)
                        Text("Lang").tag(1.6)
                    }
                    Picker("Automatisch beenden", selection: $Prefs.AutoStopMinutes) {
                        Text("nach 5 Minuten Stille").tag(5)
                        Text("nach 15 Minuten Stille").tag(15)
                        Text("nach 30 Minuten Stille").tag(30)
                        Text("nie").tag(0)
                    }
                } header: {
                    Text("Zuhören")
                } footer: {
                    Text("Alles bis zur nächsten Sprechpause wird zusammen übersetzt. „Lang“ hilft, wenn Sätze getrennt werden; „Kurz“ zeigt einzelne Wörter schneller an."
                         + (IsListening ? " Aussprache und Sprechpause gelten ab dem nächsten Start des Zuhörens." : ""))
                }

                Section {
                    Toggle("Übersetzung vorlesen", isOn: $Prefs.SpeakAloud)
                    Toggle("Weitere Bedeutungen anzeigen", isOn: $Prefs.ShowMeanings)
                } header: {
                    Text("Ausgabe")
                } footer: {
                    Text(MeaningFinder.UnavailableReason
                         ?? "Die Bedeutungen ermittelt das KI-Modell des Geräts. Sie können Fehler enthalten; im Zweifel hilft das Wörterbuch.")
                }

                Section {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
                } footer: {
                    Text("Erkennung und Übersetzung laufen vollständig auf dem Gerät. Tonaufnahmen werden nicht gespeichert.\n© 2026 Bernd Schieferdecker")
                }
            }
            .navigationTitle("Einstellungen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { Dismiss() } }
            }
        }
    }
}
