import AppKit
import AVFoundation
import ApplicationServices

enum Phase: Equatable { case idle, listening(ask: Bool), working, message(String) }

/// Hold Control to talk, tap for hands-free, double-tap to paste again, Control+Option to ask.
@MainActor final class Dictation: ObservableObject {
  static let shared = Dictation()
  @Published var phase = Phase.idle
  @Published var level: Float = 0
  /// Set by the notch's mic button: the next dictation goes there.
  var reply: ((String) -> Void)?
  private var engine: AVAudioEngine?
  private var session: Task<Transcription, Error>?
  private var started = Date()
  private var target: NSRunningApplication?
  private var selection = ""
  private var asking = false, handsFree = false, wasMuted = false, swallowRelease = false
  private var downAt: Date?
  private var pendingTap: DispatchWorkItem?
  private var monitors: [Any] = []

  func installHotkey() {
    monitors.forEach(NSEvent.removeMonitor)
    monitors = []
    let handle: (NSEvent) -> Void = { [weak self] e in MainActor.assumeIsolated { self?.handle(e) } }
    if let g = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: handle) { monitors.append(g) }
    if let l = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: { handle($0); return $0 }) { monitors.append(l) }
  }

  private func handle(_ e: NSEvent) {
    if e.type == .keyDown {
      // Control used as part of a shortcut (e.g. Control+C): not dictation.
      if downAt != nil { downAt = nil; if !handsFree { cancel() } }
      if e.keyCode == 53 { handsFree = false; cancel() }
      return
    }
    let flags = e.modifierFlags.intersection([.control, .option, .command, .shift])
    let control = flags.contains(.control)
    if control, downAt == nil, (e.keyCode == 59 || e.keyCode == 62) {
      guard flags.isDisjoint(with: [.command, .shift]) else { return }
      downAt = Date()
      if handsFree { handsFree = false; swallowRelease = true; stop() }
      else if pendingTap != nil { pendingTap?.cancel(); pendingTap = nil; swallowRelease = true; cancel(); pasteLast() }
      else { start(ask: flags.contains(.option)) }
    } else if control, downAt != nil {
      if flags.contains(.option) { asking = true; if case .listening = phase { phase = .listening(ask: true) } }
      if !flags.isDisjoint(with: [.command, .shift]) { downAt = nil; cancel() }
    } else if !control, let down = downAt {
      downAt = nil
      if swallowRelease { swallowRelease = false; return }
      if Date().timeIntervalSince(down) < 0.3 {
        // A tap: wait briefly for a second one before going hands-free.
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.pendingTap = nil; self?.handsFree = true } }
        pendingTap = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
      } else { stop() }
    }
  }

  func start(ask: Bool) {
    guard engine == nil, phase != .working else { return }
    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
      AVCaptureDevice.requestAccess(for: .audio) { _ in }
      return show("Allow the microphone first")
    }
    asking = ask
    Voice.shared.stop()
    target = NSWorkspace.shared.frontmostApplication
    selection = selectedText()
    let engine = AVAudioEngine()
    if !Pref.mic.isEmpty, var id = Audio.deviceID(uid: Pref.mic), let unit = engine.inputNode.audioUnit {
      AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioDeviceID>.size))
    }
    let format = engine.inputNode.outputFormat(forBus: 0)
    guard format.sampleRate > 0 else { return show("No microphone") }
    // Audio is queued while the speech model starts, so the first words aren't lost.
    let (stream, sink) = AsyncStream<AVAudioPCMBuffer>.makeStream()
    var vocabulary = Store.shared.vocabulary
    // Names on screen help dictation; an ask doesn't need them, and reading them delays the first word.
    if Pref.bool("screenNames", true), !ask { vocabulary += windowNames() }
    let words = vocabulary
    let session = Task.detached { () -> Transcription in
      let t = try await Transcription(language: Pref.language, vocabulary: words)
      for await buffer in stream { t.feed(buffer) }
      return t
    }
    engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
      guard let copy = buffer.copy() as? AVAudioPCMBuffer else { return }
      sink.yield(copy)
      if let samples = buffer.floatChannelData?[0] {
        let n = Int(buffer.frameLength)
        let rms = (0..<n).reduce(Float(0)) { $0 + samples[$1] * samples[$1] } / Float(max(n, 1))
        Task { @MainActor in self?.level = min(1, rms.squareRoot() * 12) }
      }
    }
    do { try engine.start() } catch { sink.finish(); return show("Microphone didn't start") }
    self.engine = engine
    self.session = session
    finishInput = { sink.finish() }
    started = Date()
    phase = .listening(ask: ask)
    if ask { Assistant.prepare(memory: Store.shared.data.memory) }
    if !ask {
      let bundle = target?.bundleIdentifier ?? "", category = Category.of(bundle: bundle)
      Brain.prepare(level: isCode(bundle: bundle) ? .light : Store.shared.level(category), category: category, memory: Store.shared.data.memory)
    }
    wasMuted = Audio.muted
    if Pref.bool("muteWhileDictating", true) { Audio.muted = true }
  }
  private var finishInput: () -> Void = {}

  private func stopAudio() {
    engine?.inputNode.removeTap(onBus: 0)
    engine?.stop()
    engine = nil
    finishInput()
    if Pref.bool("muteWhileDictating", true) { Audio.muted = wasMuted }
    level = 0
  }

  func cancel() {
    reply = nil
    guard engine != nil else { return }
    stopAudio()
    let s = session; session = nil
    Task { await (try? s?.value)?.cancel() }
    phase = .idle
  }

  func stop() {
    guard engine != nil, let session else { return }
    let seconds = Date().timeIntervalSince(started)
    stopAudio()
    self.session = nil
    phase = .working
    let ask = asking, app = target, selected = selection
    Task {
      do {
        let raw = try await session.value.finish()
        guard !raw.isEmpty else { return show("Didn't catch that") }
        let memory = Store.shared.data.memory
        if ask, !selected.isEmpty {
          guard let new = await Brain.rewrite(selected, as: raw) else { return show("Couldn't rewrite that") }
          return paste(new)
        }
        if ask {
          var streamed = false, shownAt = Date.distantPast
          let reply = await Assistant.run(raw, memory: memory) { text in
            streamed = true
            // The notch grows with the text, so it is redrawn a few times a second, not on every word.
            if Date().timeIntervalSince(shownAt) > 0.15 { shownAt = Date(); Notch.shared.answer(question: raw, answer: text) }
            Voice.shared.feed(text)
          }
          Notch.shared.answer(question: raw, answer: reply.text, cards: reply.cards)
          // Un-muting has happened by now, so the reply can be heard.
          if streamed { Voice.shared.feed(reply.text, final: true) } else { Voice.shared.say(reply.spoken) }
          phase = .idle
          return
        }
        if let reply { self.reply = nil; reply(raw); phase = .idle; return }
        if Notch.shared.takeDictation(raw) { phase = .idle; return }
        let category = Category.of(bundle: app?.bundleIdentifier ?? "")
        let level = isCode(bundle: app?.bundleIdentifier ?? "") ? .light : Store.shared.level(category)
        let bundle = app?.bundleIdentifier ?? ""
        var written = await Brain.polish(raw, level: level, category: category, memory: memory)
        if Pref.bool("agentPrompts", false), bundle == "com.anthropic.claudefordesktop" || isCode(bundle: bundle),
           let shaped = await Brain.agentPrompt(written) { written = shaped }
        let text = Store.shared.corrected(written)
        Store.shared.add(Entry(text: text, app: app?.localizedName ?? "Unknown", seconds: seconds))
        paste(text, images: Screenshots.shared.take())
      } catch { show(error.localizedDescription) }
    }
  }

  func pasteLast() { if let t = Store.shared.data.history.first?.text { paste(t) } }

  private func paste(_ text: String, images: [NSImage] = []) {
    let board = NSPasteboard.general
    let old = board.string(forType: .string)
    board.clearContents()
    board.setString(text, forType: .string)
    Screenshots.shared.ignoreCurrent()
    guard AXIsProcessTrusted() else { return show("Copied. Allow Accessibility to auto-paste") }
    phase = .idle
    Task {
      // Pictures first, then the words, with a pause so the app can take each one.
      for image in images {
        board.clearContents()
        board.writeObjects([image])
        Screenshots.shared.ignoreCurrent()
        pressPaste()
        try? await Task.sleep(for: .milliseconds(450))
      }
      if !images.isEmpty {
        board.clearContents()
        board.setString(text, forType: .string)
        Screenshots.shared.ignoreCurrent()
      }
      pressPaste()
      try? await Task.sleep(for: .milliseconds(600))
      if let old, board.string(forType: .string) == text {
        board.clearContents()
        board.setString(old, forType: .string)
        Screenshots.shared.ignoreCurrent()
      }
    }
  }

  private func pressPaste() {
    for down in [true, false] {
      let e = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: down)
      e?.flags = .maskCommand
      e?.post(tap: .cghidEventTap)
    }
  }

  func show(_ s: String) {
    phase = .message(s)
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { if case .message = self.phase { self.phase = .idle } }
  }

  /// The text highlighted in the app you're in, if it shares it.
  private func selectedText() -> String {
    guard AXIsProcessTrusted(), let pid = target?.processIdentifier else { return "" }
    var focused: CFTypeRef?, value: CFTypeRef?
    AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXFocusedUIElementAttribute as CFString, &focused)
    guard let focused else { return "" }
    AXUIElementCopyAttributeValue(focused as! AXUIElement, kAXSelectedTextAttribute as CFString, &value)
    return value as? String ?? ""
  }

  /// Capitalised words from the front window's title, to help spell names.
  private func windowNames() -> [String] {
    guard AXIsProcessTrusted(), let pid = target?.processIdentifier else { return [] }
    var window: CFTypeRef?, title: CFTypeRef?
    AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXFocusedWindowAttribute as CFString, &window)
    guard let window else { return [] }
    AXUIElementCopyAttributeValue(window as! AXUIElement, kAXTitleAttribute as CFString, &title)
    return (title as? String)?.split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.first?.isUppercase == true } ?? []
  }
}
