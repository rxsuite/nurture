import AVFoundation

/// Nurture's spoken replies, using the Mac's own voices (free, on device).
@MainActor final class Voice {
  static let shared = Voice()
  private let synth = AVSpeechSynthesizer()

  /// The best-sounding installed voice for your language.
  private var voice: AVSpeechSynthesisVoice? {
    let language = Pref.language
    return AVSpeechSynthesisVoice.speechVoices()
      .filter { $0.language == language && !$0.voiceTraits.contains(.isNoveltyVoice) }
      .max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: language)
  }

  func say(_ text: String) {
    stop()
    guard Pref.bool("speakAnswers", true) else { return }
    // Links and email addresses are noise when read aloud.
    let clean = text.replacingOccurrences(of: #"https?://\S+|\[[^\]]*\]\([^)]*\)|\S+@\S+('s)?"#, with: "", options: .regularExpression)
      .replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "\n", with: ". ")
    let utterance = AVSpeechUtterance(string: String(clean.prefix(600)))
    utterance.voice = voice
    synth.speak(utterance)
  }

  func stop() { synth.stopSpeaking(at: .immediate) }
}
