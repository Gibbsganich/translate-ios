import SwiftUI

@main
struct TranslateApp: App {
    @State private var Prefs: AppSettings
    @State private var Model: LookupModel

    init() {
        let NewPrefs = AppSettings()
        _Prefs = State(initialValue: NewPrefs)
        _Model = State(initialValue: LookupModel(Prefs: NewPrefs))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(Prefs)
                .environment(Model)
        }
    }
}
