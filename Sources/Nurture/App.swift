import SwiftUI
import AppKit
import ApplicationServices

@main enum Launcher {
  static func main() {
    let args = CommandLine.arguments
    // Run by Claude Code before it asks you something; see AskLink.
    if args.contains(AskLink.flag) { AskLink.helper(); exit(0) }
    guard let i = args.firstIndex(of: "--transcribe") else { return NurtureApp.main() }
    guard args.count > i + 1 else {
      FileHandle.standardError.write(Foundation.Data("usage: Nurture --transcribe <file>\n".utf8))
      exit(2)
    }
    let url = URL(fileURLWithPath: args[i + 1])
    Task.detached {
      do {
        print(try await Transcription.file(url, language: Pref.language))
        exit(0)
      } catch {
        FileHandle.standardError.write(Foundation.Data("\(error.localizedDescription)\n".utf8))
        exit(1)
      }
    }
    dispatchMain()
  }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
  private var timer: Timer?
  private var trusted = false

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.regular)
    Notch.shared.install()
    Fans.shared.start()
    Voice.shared.warm()
    Screenshots.shared.start()
    Dictation.shared.installHotkey()
    trusted = AXIsProcessTrusted()
    timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.checkTrust() }
    }
  }

  private func checkTrust() {
    let now = AXIsProcessTrusted()
    if now && !trusted {
      Dictation.shared.installHotkey()
      Notch.shared.installShortcuts()
    }
    trusted = now
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

struct NurtureApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

  var body: some Scene {
    Window("Nurture", id: "main") { RootView() }
      .windowStyle(.hiddenTitleBar)
      .defaultSize(width: 1280, height: 820)
    MenuBarExtra("Nurture", systemImage: "waveform") { MenuItems() }
  }
}

private struct MenuItems: View {
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    Button("Open Nurture") {
      openWindow(id: "main")
      NSApp.activate()
    }
    Button("Paste last dictation") { Dictation.shared.pasteLast() }
    Divider()
    Button("Quit Nurture") { NSApp.terminate(nil) }
  }
}
