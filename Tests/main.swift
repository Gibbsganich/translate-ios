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

print(Failures == 0 ? "Alle Tests bestanden" : "\(Failures) Fehler")
exit(Failures == 0 ? 0 : 1)
