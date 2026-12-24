import Foundation

// Prüft UtteranceAssembler mit den Abläufen, die beim Testen auf dem Gerät Fehler verursacht haben.
var Failures = 0
func Check(_ Name: String, _ Actual: String?, _ Expected: String?) {
    let Passed = Actual == Expected
    if !Passed { Failures += 1 }
    print("\(Passed ? "OK    " : "FEHLER") \(Name): \(Actual ?? "nil")\(Passed ? "" : " – erwartet \(Expected ?? "nil")")")
}

// Normalfall
var A = UtteranceAssembler()
A.Add("Week", Alternatives: [], IsFinal: false, Start: 0, End: 1)
A.Add("Weekend", Alternatives: [], IsFinal: false, Start: 0, End: 1.4)
A.BeginFinish(At: 2.2)
A.Add("Weekend.", Alternatives: ["Weekend.", "Weakened."], IsFinal: true, Start: 0, End: 2.2)
Check("Normalfall", A.Commit()?.Text, "Weekend.")

// 1. Flackern: Wiederholungen und leere Ergebnisse nach dem Übernehmen ändern nichts
A.Add("Weekend.", Alternatives: [], IsFinal: true, Start: 0, End: 2.2)
A.Add("Weekend", Alternatives: [], IsFinal: false, Start: 0, End: 5)
A.Add("", Alternatives: [], IsFinal: false, Start: 2.2, End: 6)
Check("Kein Flackern", A.DisplayText, "")
A.BeginFinish(At: 7)
Check("Nichts doppelt", A.Commit()?.Text, nil)
// Dasselbe Wort bewusst noch einmal
A.Add("Weekend", Alternatives: [], IsFinal: true, Start: 7.1, End: 8)
A.BeginFinish(At: 8.8)
Check("Bewusste Wiederholung", A.Commit()?.Text, "Weekend")

// 2. Endgültiges Ergebnis leer: Vermutung behalten
A = UtteranceAssembler()
A.Add("Harbour", Alternatives: [], IsFinal: false, Start: 0, End: 1)
A.Add("", Alternatives: [], IsFinal: false, Start: 0, End: 1.5)
Check("Anzeige bleibt", A.DisplayText, "Harbour")
A.BeginFinish(At: 2)
A.Add("", Alternatives: [], IsFinal: true, Start: 0, End: 2)
Check("Leeres Endergebnis", A.Commit()?.Text, "Harbour")

// 3. „Turkey“ wird zu „To“
A = UtteranceAssembler()
A.Add("Turkey", Alternatives: [], IsFinal: false, Start: 0, End: 1)
A.BeginFinish(At: 2)
A.Add("To", Alternatives: [], IsFinal: true, Start: 0, End: 2)
Check("Turkey-Anzeige", A.DisplayText, "Turkey")
let Turkey = A.Commit()
Check("Turkey", Turkey?.Text, "Turkey")
Check("To als Alternative", Turkey?.Alternatives.first, "To")

// Endgültiges Ergebnis darf bessere Schreibweise liefern
A = UtteranceAssembler()
A.Add("Night fall", Alternatives: [], IsFinal: false, Start: 0, End: 1)
A.Add("Nightfall", Alternatives: [], IsFinal: true, Start: 0, End: 2)
Check("Verbesserung übernehmen", A.Commit()?.Text, "Nightfall")

// Wortgruppe in zwei Teilen
A = UtteranceAssembler()
A.Add("River bank", Alternatives: [], IsFinal: false, Start: 0, End: 2)
A.Add("River", Alternatives: [], IsFinal: true, Start: 0, End: 1)
A.Add("bank", Alternatives: [], IsFinal: false, Start: 1, End: 2)
A.Add("bank", Alternatives: [], IsFinal: true, Start: 1, End: 2)
Check("Wortgruppe", A.Commit()?.Text, "River bank")

// Nächstes Wort beginnt, während das vorige abgeschlossen wird
A = UtteranceAssembler()
A.Add("Bank", Alternatives: [], IsFinal: false, Start: 0, End: 1)
A.BeginFinish(At: 2)
A.Add("Bank", Alternatives: [], IsFinal: true, Start: 0, End: 2)
A.Add("Light", Alternatives: [], IsFinal: false, Start: 2, End: 3)
Check("Erstes Wort", A.Commit()?.Text, "Bank")
Check("Zweites Wort sichtbar", A.DisplayText, "Light")
A.BeginFinish(At: 4)
Check("Zweites Wort", A.Commit()?.Text, "Light")

// Ergebnis kommt erst nach dem Abschluss
A = UtteranceAssembler()
A.BeginFinish(At: 2)
Check("Noch nichts da", A.Commit()?.Text, nil)
A.Add("Late", Alternatives: [], IsFinal: true, Start: 0, End: 2)
Check("Verspätetes Wort", A.Commit()?.Text, "Late")

// Ganzer Satz mit natürlichen Zwischenergebnissen
A = UtteranceAssembler()
A.Add("Man on the", Alternatives: [], IsFinal: false, Start: 0, End: 1)
A.Add("Man on the", Alternatives: [], IsFinal: true, Start: 0, End: 1.2)
A.Add("Moon", Alternatives: [], IsFinal: false, Start: 1.2, End: 2)
Check("Satz in der Anzeige", A.DisplayText, "Man on the Moon")
A.BeginFinish(At: 3)
A.Add("Moon", Alternatives: [], IsFinal: true, Start: 1.2, End: 3)
Check("Ganzer Satz", A.Commit()?.Text, "Man on the Moon")

// Sprechpausen: (Lautstärke in dB, Dauer in Sekunden) → Zeitpunkte erkannter Pausen
func Pauses(_ Parts: [(Double, Double)], Pause: Double = 1.0) -> String {
    var Detector = PauseDetector(PauseSeconds: Pause)
    var Time = 0.0
    var Found: [String] = []
    for (Decibel, Length) in Parts {
        for _ in 0..<Int((Length / 0.1).rounded()) {
            Time += 0.1
            if Detector.Feed(Decibel: Decibel, Duration: 0.1) { Found.append(String(format: "%.1f", Time)) }
        }
    }
    return Found.joined(separator: " ")
}
Check("Ein Wort", Pauses([(-65, 2), (-30, 0.5), (-65, 3)]), "3.5")
Check("Kurzes Zögern im Satz", Pauses([(-65, 2), (-30, 0.8), (-65, 0.7), (-30, 0.5), (-65, 3)]), "5.0")
Check("Leise Silben im Satz", Pauses([(-65, 2), (-35, 0.6), (-58, 1.2), (-35, 0.5), (-65, 3)]), "5.3")
Check("Langer Satz", Pauses([(-60, 2), (-30, 6), (-48, 0.8), (-30, 6), (-60, 2)]), "17.8")
Check("Zwei Wörter", Pauses([(-65, 2), (-30, 0.5), (-65, 3), (-30, 0.5), (-65, 3)]), "3.5 7.0")
Check("Stille", Pauses([(-65, 10)]), "")

print(Failures == 0 ? "Alle Tests bestanden" : "\(Failures) Fehler")
exit(Failures == 0 ? 0 : 1)
