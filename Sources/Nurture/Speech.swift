import AVFoundation
import Speech
import CoreAudio

/// On-device transcription with Apple's SpeechAnalyzer. Audio never leaves the Mac.
final class Transcription {
  private let analyzer: SpeechAnalyzer
  private let transcriber: SpeechTranscriber
  private let input: AsyncStream<AnalyzerInput>.Continuation
  private let format: AVAudioFormat
  private let collector: Task<String, Error>
  private var converter: AVAudioConverter?

  init(language: String, vocabulary: [String]) async throws {
    let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) ?? Locale(identifier: "en_US")
    let t = SpeechTranscriber(locale: locale, preset: .transcription)
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [t]) { try await request.downloadAndInstall() }
    guard let f = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [t]) else {
      throw NSError(domain: "Nurture", code: 1, userInfo: [NSLocalizedDescriptionKey: "No speech model for \(language)"])
    }
    format = f
    transcriber = t
    analyzer = SpeechAnalyzer(modules: [t])
    let context = AnalysisContext()
    context.contextualStrings[.general] = vocabulary
    try await analyzer.setContext(context)
    let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
    input = continuation
    collector = Task {
      var text = ""
      for try await r in t.results where r.isFinal { text += String(r.text.characters) }
      return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    try await analyzer.start(inputSequence: stream)
  }

  func feed(_ buffer: AVAudioPCMBuffer) {
    if converter == nil || converter?.inputFormat != buffer.format { converter = AVAudioConverter(from: buffer.format, to: format) }
    let capacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 32
    guard let converter, let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
    var used = false
    converter.convert(to: out, error: nil) { _, status in
      if used { status.pointee = .noDataNow; return nil }
      used = true; status.pointee = .haveData; return buffer
    }
    if out.frameLength > 0 { input.yield(AnalyzerInput(buffer: out)) }
  }

  func finish() async throws -> String {
    input.finish()
    try await analyzer.finalizeAndFinishThroughEndOfInput()
    return try await collector.value
  }
  func cancel() async { input.finish(); collector.cancel(); await analyzer.cancelAndFinishNow() }

  static func file(_ url: URL, language: String) async throws -> String {
    let audio = try AVAudioFile(forReading: url)
    let t = try await Transcription(language: language, vocabulary: [])
    while audio.framePosition < audio.length {
      let b = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 8192)!
      try audio.read(into: b)
      t.feed(b)
    }
    return try await t.finish()
  }
}

enum Audio {
  private static func property<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope, _ value: inout T) -> Bool {
    var a = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var size = UInt32(MemoryLayout<T>.size)
    return AudioObjectGetPropertyData(object, &a, 0, nil, &size, &value) == noErr
  }
  private static var output: AudioObjectID {
    var id = AudioObjectID(0)
    _ = property(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, &id)
    return id
  }
  static var muted: Bool {
    get { var v: UInt32 = 0; _ = property(output, kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput, &v); return v != 0 }
    set {
      var v: UInt32 = newValue ? 1 : 0
      var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
      AudioObjectSetPropertyData(output, &a, 0, nil, 4, &v)
    }
  }
  static var microphones: [AVCaptureDevice] {
    AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices
  }
  static func deviceID(uid: String) -> AudioDeviceID? {
    var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var cf = uid as CFString
    var id = AudioDeviceID(0)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    let status = withUnsafeMutablePointer(to: &cf) {
      AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, UInt32(MemoryLayout<CFString>.size), $0, &size, &id)
    }
    return status == noErr && id != 0 ? id : nil
  }
}
