import AVFoundation

/// Liest Text mit der in iOS eingebauten Sprachausgabe vor.
@MainActor
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    /// true, sobald gesprochen wird; false kurz nach dem Ende
    var OnSpeakingChanged: ((Bool) -> Void)?

    private let Synthesizer = AVSpeechSynthesizer()
    private var EndTask: Task<Void, Never>?

    override init() {
        super.init()
        Synthesizer.delegate = self
    }

    func Speak(_ Text: String, Language: String) {
        guard !Text.isEmpty else { return }
        EndTask?.cancel()
        OnSpeakingChanged?(true)
        let Utterance = AVSpeechUtterance(string: Text)
        Utterance.voice = Self.BestVoice(Language)
        Synthesizer.speak(Utterance)
    }

    func Stop() {
        Synthesizer.stopSpeaking(at: .immediate)
    }

    /// Beste auf dem Gerät installierte Stimme (Premium vor Erweitert vor Standard).
    private static func BestVoice(_ Language: String) -> AVSpeechSynthesisVoice? {
        let Better = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language == Language && $0.quality != .default }
            .max { $0.quality.rawValue < $1.quality.rawValue }
        return Better ?? AVSpeechSynthesisVoice(language: Language)
    }

    private func SpeechEnded() {
        EndTask?.cancel()
        EndTask = Task {
            try? await Task.sleep(for: .milliseconds(300))   // Nachhall abwarten
            guard !Task.isCancelled, !Synthesizer.isSpeaking else { return }
            OnSpeakingChanged?(false)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in SpeechEnded() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in SpeechEnded() }
    }
}
