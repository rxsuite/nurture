import AppKit

/// Things the assistant does on this Mac. Nothing here deletes, overwrites or sends.
enum Actions {
  /// Scripts get the spoken text as arguments, never pasted into the script.
  private static func script(_ source: String, _ arguments: [String], app: String) async throws {
    do { _ = try await MailApp.run(source, arguments) }
    catch { throw AppError("\(app) didn't answer. Allow Nurture to control \(app) in System Settings → Privacy & Security → Automation.") }
  }

  static func html(_ s: String) -> String {
    s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
  }

  /// One item per line, each with a box. Notes has no scriptable checklist, so the box is a character.
  static func noteBody(title: String, items: String, ticks: Bool) -> String {
    var lines = items.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    if ticks { lines = (lines.isEmpty ? [""] : lines).map { "☐ " + $0 } }
    return "<div><h1>\(html(title))</h1></div>" + lines.map { "<div>\(html($0))</div>" }.joined()
  }

  static func createNote(title: String, items: String, ticks: Bool) async throws -> String {
    let name = title.isEmpty ? "New note" : title
    try await script("""
      on run argv
        tell application "Notes"
          set n to make new note with properties {body:item 1 of argv}
          activate
          show n
        end tell
      end run
      """, [noteBody(title: name, items: items, ticks: ticks)], app: "Notes")
    return "Made a note called \(name)" + (ticks ? " with tick boxes." : ".")
  }

  static func addReminder(_ title: String) async throws -> String {
    guard !title.isEmpty else { return "Not added: I didn't catch what to remind you about." }
    try await script("""
      on run argv
        tell application "Reminders" to make new reminder with properties {name:item 1 of argv}
      end run
      """, [title], app: "Reminders")
    return "Added to Reminders: \(title). No alert time is set."
  }

  /// Only apps already installed in the usual folders.
  static func openApp(_ name: String) async -> String {
    let wanted = name.lowercased().trimmingCharacters(in: .whitespaces)
    let folders = ["/Applications", "/System/Applications", "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]
    let apps = folders.flatMap { folder in
      ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".app") }.map { folder + "/" + $0 }
    }
    func base(_ path: String) -> String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased() }
    guard !wanted.isEmpty, let path = apps.first(where: { base($0) == wanted }) ?? apps.first(where: { base($0).contains(wanted) }) else {
      return "I couldn't find an app called \(name)."
    }
    do { _ = try await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init()) }
    catch { return "I couldn't open \(name)." }
    return "Opened \(((path as NSString).lastPathComponent as NSString).deletingPathExtension)."
  }

  static func search(_ words: String) -> String {
    var url = URLComponents(string: "https://www.google.com/search")!
    url.queryItems = [URLQueryItem(name: "q", value: words)]
    guard !words.isEmpty, let link = url.url, NSWorkspace.shared.open(link) else { return "I couldn't search for that." }
    return "Searching for \(words)."
  }

  static func setVolume(_ level: Int) async throws -> String {
    let level = min(max(level, 0), 100)
    try await script("on run argv\nset volume output volume (item 1 of argv as integer)\nend run", ["\(level)"], app: "System Events")
    return "Volume set to \(level)."
  }

  /// The built-in display only. macOS has no public call for this, so it uses DisplayServices.
  static func setBrightness(_ request: String, level: Int) -> String {
    typealias Get = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    typealias Set = @convention(c) (UInt32, Float) -> Int32
    guard let lib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW),
          let g = dlsym(lib, "DisplayServicesGetBrightness"), let s = dlsym(lib, "DisplayServicesSetBrightness") else { return "I can't change brightness on this Mac." }
    var now: Float = 0.5
    _ = unsafeBitCast(g, to: Get.self)(CGMainDisplayID(), &now)
    let words = request.lowercased()
    let wanted: Float = words.contains(where: \.isNumber) ? Float(level) / 100
      : ["down", "dim", "lower", "darker"].contains(where: words.contains) ? now - 0.15
      : ["max", "full"].contains(where: words.contains) ? 1 : now + 0.15
    let value = min(max(wanted, 0.05), 1)
    guard unsafeBitCast(s, to: Set.self)(CGMainDisplayID(), value) == 0 else { return "I couldn't change this screen's brightness." }
    return "Brightness at \(Int((value * 100).rounded())) percent."
  }

  /// Whichever of Spotify or Music is already running.
  static func playPause() async throws -> String {
    let running = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
    guard let app = running.contains("com.spotify.client") ? "Spotify" : running.contains("com.apple.Music") ? "Music" : nil else {
      return "Open Spotify or Music first."
    }
    try await script("on run argv\ntell application \"\(app)\" to playpause\nend run", [], app: app)
    return "Done."
  }

  /// A new file on the Desktop; never overwrites.
  static func screenshot() async -> String {
    guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
      return "Allow Nurture under System Settings, Privacy and Security, Screen Recording, then ask again."
    }
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss.SSS"
    let file = NSHomeDirectory() + "/Desktop/Screenshot \(f.string(from: Date())).png"
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    p.arguments = ["-x", file]
    do { try p.run() } catch { return "I couldn't take a screenshot." }
    await Task.detached { p.waitUntilExit() }.value
    return FileManager.default.fileExists(atPath: file) ? "Screenshot saved to your Desktop." : "I couldn't take a screenshot."
  }
}
