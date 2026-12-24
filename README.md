# Translate DE – Lesehilfe Englisch–Deutsch für iPhone und iPad

Beim Lesen englischer Literatur ein Wort laut sprechen – die App zeigt die deutsche Bedeutung an und liest sie auf
Wunsch vor. Nach dem Start ist keine weitere Bedienung nötig. Alles läuft **auf dem Gerät**.

## Bedienung

1. Auf den Mikrofonknopf tippen. Beim ersten Mal fragt iOS nach dem Mikrofon und lädt die Sprachmodelle (WLAN empfohlen).
2. Ein englisches Wort oder eine kurze Wortgruppe sprechen, z. B. „weekend“. Nach einer kurzen Pause erscheint „Wochenende“.
3. Weiterlesen und beim nächsten Wort einfach wieder sprechen. Noch einmal tippen beendet das Zuhören.

- **Richtung:** oben links antippen wechselt zwischen „Englisch > Deutsch“ und „Deutsch > Englisch“. Jede Richtung hat
  ihren eigenen Verlauf.
- **Sätze:** Alles bis zur nächsten Sprechpause wird zusammen übersetzt. Länge der Pause: Einstellungen.
- **Tippen statt sprechen:** Tastatursymbol links neben dem Mikrofonknopf.
- **Vorlesen:** Lautsprechersymbol rechts neben dem Knopf (durchgestrichen = stumm). Während des Vorlesens hört die App kurz weg.
- **Bedeutungen (KI):** bis zu vier Bedeutungen mit Hinweis zum Zusammenhang; benötigt Apple Intelligence. Kann Fehler enthalten.
- **Falsch verstanden?** Ähnlich klingende Wörter (z. B. „night“/„knight“) lassen sich antippen, wenn die Erkennung welche liefert.
- **Im Wörterbuch nachschlagen:** öffnet das Wörterbuch von iOS. Englisch–Deutsch dort einmalig laden:
  iOS-Einstellungen → Allgemein → Wörterbuch.
- **Verlauf:** alle Wörter als Vokabelliste; antippen zeigt sie wieder groß, wischen löscht, Teilen exportiert als Text.
- **Automatisch beenden:** nach 15 Minuten Stille (einstellbar), um den Akku zu schonen.

## Technik

| Aufgabe | Technik von Apple | Datei |
|---|---|---|
| Zuhören und Erkennen | SpeechAnalyzer / SpeechTranscriber (iOS 26) | `Sources/SpeechListener.swift` |
| Wort zusammensetzen (mit Tests in `Tests/`) | – | `Sources/UtteranceAssembler.swift` |
| Sprechpausen erkennen (mit Tests) | – | `Sources/PauseDetector.swift` |
| Übersetzen | Translation | `Sources/Translator.swift` |
| Weitere Bedeutungen | Foundation Models (Apple Intelligence) | `Sources/Translator.swift` |
| Vorlesen | AVSpeechSynthesizer | `Sources/Speaker.swift` |
| Ablaufsteuerung | – | `Sources/LookupModel.swift` |

`project.yml` ist die Projektbeschreibung für XcodeGen; das Xcode-Projekt wird beim Bauen erzeugt.

## App bauen

Bei jeder Änderung auf `main` baut GitHub Actions die App (Workflow „App bauen“). Die unsignierte `Translate.ipa` liegt
im jeweiligen Lauf unter **Artifacts** und kann mit Sideloadly installiert werden.

## Verteilung über TestFlight

Der Workflow **„TestFlight hochladen“** wird von Hand gestartet (Actions → TestFlight hochladen → Run workflow).

Einmalig vorbereiten:

1. developer.apple.com → Identifiers: App-ID `com.gibbsganich.translate` anlegen.
2. App Store Connect: neue App mit dieser Bundle-ID anlegen. Der Name muss im App Store einmalig sein.
   Dasselbe gilt für den Namen auf dem Home-Bildschirm („Translate DE“, `CFBundleDisplayName` und `CFBundleName` in `project.yml`).
3. Secrets in diesem Repository (Settings → Secrets and variables → Actions), dieselben Werte wie bei den anderen Apps:
   `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`.

Datenschutzerklärung: [DATENSCHUTZ.md](DATENSCHUTZ.md)

## Versionen

| Version | Änderungen |
|---|---|
| 1.1.0 | Beide Richtungen mit eigenem Verlauf; ganze Sätze bis zur Sprechpause; Eingabe über die Tastatur; Lautsprecher-Symbol statt Schalter |
| 1.0.4 | Kein Flackern mehr; erkannte Wörter gehen nicht mehr verloren oder werden verkürzt („Turkey“ → „To“) |
| 1.0.3 | Name „Translate DE“ wie in App Store Connect |
| 1.0.2 | Neuer Name, weil „Translate“ bei Apple vergeben ist |
| 1.0.1 | Wortgruppen werden zuverlässiger zusammengehalten |
| 1.0.0 | Erste Fassung: fortlaufendes Zuhören, Übersetzung, Bedeutungen, Vorlesen, Wörterbuch, Verlauf |
