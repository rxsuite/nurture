import AVFoundation

/// Nurture's spoken replies, using the Mac's own voices (free, on device).
@MainActor final class Voice {
  static let shared = Voice()
  private let synth = AVSpeechSynthesizer()

  /// The best-sounding installed voice for your language.
  private var chosen: (language: String, voice: AVSpeechSynthesisVoice?)?
  private var voice: AVSpeechSynthesisVoice? {
    let language = Pref.language
    if let chosen, chosen.language == language { return chosen.voice }
    let found = AVSpeechSynthesisVoice.speechVoices()
      .filter { $0.language == language && !$0.voiceTraits.contains(.isNoveltyVoice) }
      .max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: language)
    chosen = (language, found)
    return found
  }
  private var spoken = 0

  /// Picks the voice and starts the speech engine ahead of time, silently, so the first reply isn't delayed.
  func warm() {
    let utterance = AVSpeechUtterance(string: " ")
    utterance.voice = voice
    utterance.volume = 0
    synth.speak(utterance)
  }

  private func clean(_ text: String) -> String {
    // Links and email addresses are noise when read aloud.
    text.replacingOccurrences(of: #"https?://\S+|\[[^\]]*\]\([^)]*\)|\S+@\S+('s)?"#, with: "", options: .regularExpression)
      .replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "\n", with: ". ")
  }

  /// For an answer that is still being written: speaks each sentence as soon as it is complete.
  func feed(_ text: String, final: Bool = false) {
    guard Pref.bool("speakAnswers", true) else { return }
    let all = String(clean(text).prefix(600))
    guard all.count > spoken else { return }
    let tail = String(all.dropFirst(spoken))
    let cut: String
    if final { cut = tail }
    else if let end = tail.range(of: #"[.!?]\s"#, options: [.regularExpression, .backwards]) { cut = String(tail[..<end.upperBound]) }
    else { return }
    spoken += cut.count
    guard !cut.trimmingCharacters(in: .whitespaces).isEmpty else { return }
    let utterance = AVSpeechUtterance(string: cut)
    utterance.voice = voice
    synth.speak(utterance)
  }

  func say(_ text: String) {
    stop()
    guard Pref.bool("speakAnswers", true) else { return }
    let utterance = AVSpeechUtterance(string: String(clean(text).prefix(600)))
    utterance.voice = voice
    synth.speak(utterance)
  }

  func stop() { spoken = 0; synth.stopSpeaking(at: .immediate) }
}
