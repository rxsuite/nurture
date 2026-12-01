import AppKit
import SwiftUI

/// An app you can quit, with the memory used by it and the helpers inside its bundle.
struct MemoryUser: Identifiable {
  let app: NSRunningApplication
  let name: String
  let bytes: UInt64
  var id: pid_t { app.processIdentifier }

  /// Never offered: quitting these breaks the desktop, or is Nurture itself.
  private static let protected: Set<String> = ["com.apple.finder", "com.apple.dock", "com.apple.systemuiserver", "com.apple.loginwindow", "com.apple.WindowManager"]

  /// Biggest first. Counts what Activity Monitor calls "Memory"; processes macOS keeps outside the app
  /// (such as Safari's web pages) aren't included.
  @MainActor static func top(_ limit: Int = 6) -> [MemoryUser] {
    var pids = [pid_t](repeating: 0, count: 8192)
    let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
    var processes: [(path: String, bytes: UInt64)] = []
    var buffer = [CChar](repeating: 0, count: 4096)
    for pid in pids.prefix(max(count, 0)) where pid > 0 {
      guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { continue }
      var usage = rusage_info_v4()
      let ok = withUnsafeMutablePointer(to: &usage) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
      }
      if ok == 0 { processes.append((String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self), usage.ri_phys_footprint)) }
    }
    let apps = NSWorkspace.shared.runningApplications.filter {
      $0.activationPolicy != .prohibited && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
        && !protected.contains($0.bundleIdentifier ?? "") && $0.bundleURL?.pathExtension == "app"
        // Apple's own background agents come back on their own.
        && !($0.activationPolicy == .accessory && $0.bundleURL!.path.hasPrefix("/System/"))
    }
    let roots = Set(apps.map { $0.bundleURL!.path })
    return apps.compactMap { app -> MemoryUser? in
      let root = app.bundleURL!.path
      // A helper that is itself listed inside another app counts once, under the outer app.
      guard !roots.contains(where: { $0 != root && root.hasPrefix($0 + "/") }) else { return nil }
      let bytes = processes.reduce(0) { $1.path.hasPrefix(root + "/") ? $0 + $1.bytes : $0 }
      return MemoryUser(app: app, name: app.localizedName ?? "App", bytes: bytes)
    }
    .sorted { $0.bytes > $1.bytes }
    .prefix(limit).map { $0 }
  }

  var size: String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory) }
}

/// The notch's memory panel: who is using the most, with Quit and Force quit.
struct MemoryPanel: View {
  @State private var users: [MemoryUser] = []
  /// Force quit takes a second click, because unsaved work is lost.
  @State private var confirming: pid_t?

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text("Using the most memory").font(.system(size: 12, weight: .bold))
      ForEach(users) { row($0) }
      Text(confirming == nil ? "Quit lets the app save first." : "Force quit loses unsaved work. Click again to confirm.")
        .font(.system(size: 10)).foregroundStyle(confirming == nil ? Color.secondary : .red)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    // Rows hold still while you're confirming, so the second click can't land on another app.
    // A task lives as long as the panel. A timer stored in the view restarts on every redraw and may never fire.
    .task {
      while !Task.isCancelled {
        // An app that has quit goes at once, even while you're confirming another.
        users.removeAll { $0.app.isTerminated }
        if confirming == nil { users = MemoryUser.top() }
        try? await Task.sleep(for: .seconds(1))
      }
    }
  }

  private func row(_ u: MemoryUser) -> some View {
    HStack(spacing: 8) {
      if let icon = u.app.icon { Image(nsImage: icon).resizable().frame(width: 22, height: 22) }
      Text(verbatim: u.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
      Spacer()
      Text(verbatim: u.size).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
      button("Quit", .white.opacity(0.16)) { confirming = nil; u.app.terminate() }
      button(confirming == u.id ? "Confirm" : "Force quit", confirming == u.id ? .red : .red.opacity(0.35)) {
        if confirming == u.id { u.app.forceTerminate(); confirming = nil } else { confirming = u.id }
      }
    }
    .padding(.horizontal, 10).padding(.vertical, 6)
    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
  }

  private func button(_ title: String, _ colour: Color, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title).font(.system(size: 11, weight: .semibold))
        .frame(minWidth: title == "Quit" ? 28 : 62).padding(.horizontal, 8).padding(.vertical, 5)
        .background(colour, in: Capsule()).contentShape(Capsule())
    }
    .buttonStyle(.plain)
  }
}
