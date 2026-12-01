import AppKit

/// Screenshots taken shortly before or during a dictation are pasted along with the words.
@MainActor final class Screenshots {
  static let shared = Screenshots()
  private let window: TimeInterval = 120
  private var used = Date()          // nothing older than this is attached again
  private var change = NSPasteboard.general.changeCount
  private var copied: (date: Date, image: NSImage)?
  private var timer: Timer?

  /// Watches for screenshots sent straight to the clipboard (image only, no text or file).
  func start() {
    timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.poll() }
    }
  }

  private func poll() {
    let board = NSPasteboard.general
    guard board.changeCount != change else { return }
    change = board.changeCount
    let types = board.types ?? []
    guard Pref.bool("attachScreenshots", true), types.allSatisfy({ $0 == .png || $0 == .tiff }),
          !types.isEmpty, let image = NSImage(pasteboard: board) else { return }
    copied = (Date(), image)
  }

  /// Call after writing to the clipboard ourselves, so it isn't mistaken for a new screenshot.
  func ignoreCurrent() { change = NSPasteboard.general.changeCount }

  private var folder: URL {
    let custom = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location")
    return custom.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
      ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
  }

  /// New screenshots, oldest first. Each one is only returned once.
  func take() -> [NSImage] {
    guard Pref.bool("attachScreenshots", true) else { return [] }
    poll()
    let since = max(used, Date().addingTimeInterval(-window))
    let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey], options: .skipsHiddenFiles)) ?? []
    var found: [(Date, NSImage)] = files.compactMap { url in
      let name = url.lastPathComponent
      guard name.hasPrefix("Screenshot") || name.hasPrefix("Screen Shot"), ["png", "jpg", "heic"].contains(url.pathExtension.lowercased()),
            let date = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate, date > since,
            let image = NSImage(contentsOf: url) else { return nil }
      return (date, image)
    }
    if let copied, copied.date > since { found.append((copied.date, copied.image)) }
    used = Date()
    copied = nil
    return found.sorted { $0.0 < $1.0 }.suffix(4).map(\.1)
  }
}
