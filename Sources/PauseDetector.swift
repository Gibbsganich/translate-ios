import Foundation

/// Erkennt am Lautstärkeverlauf, wann eine Äußerung (Wort oder ganzer Satz) zu Ende ist.
/// Ohne Apple-Frameworks, damit sie sich einzeln testen lässt (Tests/main.swift).
struct PauseDetector {
    var PauseSeconds = 1.0
    /// true vom ersten Laut bis zum Ende der Sprechpause
    private(set) var IsSpeaking = false

    private var NoiseFloor: Double?
    private var SpeechDuration = 0.0
    private var SilenceDuration = 0.0

    init(PauseSeconds: Double = 1.0) { self.PauseSeconds = PauseSeconds }

    /// Laufende Äußerung verwerfen (z. B. während des Vorlesens); das Grundrauschen bleibt bekannt.
    mutating func Reset() {
        IsSpeaking = false
        SpeechDuration = 0
        SilenceDuration = 0
    }

    /// Nächstes Stück Ton; true, wenn damit eine Äußerung beendet ist.
    mutating func Feed(Decibel: Double, Duration: Double) -> Bool {
        let Floor = NoiseFloor ?? min(Decibel, -45)
        // Zum Beginn muss es deutlich lauter sein als das Grundrauschen. Danach genügt weniger,
        // damit leise Silben mitten im Satz nicht als Pause zählen.
        let Threshold = IsSpeaking ? max(Floor + 5, -62) : max(Floor + 10, -55)
        let IsLoud = Decibel > Threshold

        // Grundrauschen mitführen: schnell nach unten, langsam nach oben, beim Sprechen fast gar nicht
        let Rate = Decibel < Floor ? 1.5 : (IsLoud ? 0.01 : 0.1)
        NoiseFloor = Floor + (Decibel - Floor) * min(1, Rate * Duration)

        if IsLoud {
            IsSpeaking = true
            SpeechDuration += Duration
            SilenceDuration = 0
            return false
        }
        SilenceDuration += Duration
        guard IsSpeaking, SilenceDuration + 0.001 >= PauseSeconds else { return false }
        let WasSpeech = SpeechDuration >= 0.1
        Reset()
        return WasSpeech
    }
}
