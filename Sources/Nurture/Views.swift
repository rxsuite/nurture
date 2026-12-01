import SwiftUI
import AppKit
import AVFoundation
import ApplicationServices
import ServiceManagement
import Combine

private enum Theme {
  static func pair(_ dark: Int, _ light: Int) -> Color {
    Color(nsColor: NSColor(name: nil) { appearance in
      let v = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
      return NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    })
  }
  static let page = pair(0x1c1c1e, 0xf4f4f7)
  static let sidebar = pair(0x050608, 0xe8e8ee)
  static let card = pair(0x232325, 0xffffff)
  static let ink = pair(0xf0f0f5, 0x1c1c1e)
  static let muted = pair(0xa0a0a8, 0x5f5f68)
  static let accent = pair(0x92ace8, 0x4561ad)
  static let hero = LinearGradient(colors: [pair(0x060a14, 0x060a14), pair(0x1b2c52, 0x1b2c52)], startPoint: .topLeading, endPoint: .bottomTrailing)
}

private enum Pane: String, CaseIterable, Identifiable {
  case dashboard = "Dashboard", polish = "Polish", memory = "Memory", agents = "Agents", notch = "Notch", fans = "Fans", apps = "Apps", ask = "Ask", settings = "Settings"
  var id: String { rawValue }
  var icon: String {
    switch self {
    case .dashboard: "square.grid.2x2"
    case .polish: "wand.and.stars"
    case .memory: "brain"
    case .agents: "terminal"
    case .notch: "rectangle.topthird.inset.filled"
    case .fans: "fanblades"
    case .apps: "app.connected.to.app.below.fill"
    case .ask: "questionmark.bubble"
    case .settings: "gearshape"
    }
  }
}

struct RootView: View {
  @State private var pane = Pane.dashboard
  @AppStorage("light") private var light = false

  var body: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 4) {
        Text("Nurture").font(.system(size: 20, weight: .heavy)).padding(.horizontal, 12).padding(.bottom, 14)
        ForEach(Pane.allCases.filter { $0 != .settings }) { item($0) }
        Spacer()
        item(.settings)
      }
      .padding(.horizontal, 12).padding(.top, 44).padding(.bottom, 14)
      .frame(width: 200)
      .background(Theme.sidebar)
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          switch pane {
          case .dashboard: DashboardPane()
          case .polish: PolishPane()
          case .memory: MemoryPane()
          case .agents: AgentsPane()
          case .notch: NotchPane()
          case .fans: FansPane()
          case .apps: AppsPane()
          case .ask: AskPane()
          case .settings: SettingsPane()
          }
        }
        .frame(maxWidth: 900, alignment: .leading)
        .padding(36)
        .frame(maxWidth: .infinity)
      }
      .id(pane)
      .background(Theme.page)
    }
    .ignoresSafeArea()
    .frame(minWidth: 900, minHeight: 600)
    .foregroundStyle(Theme.ink)
    .tint(Theme.accent)
    .toggleStyle(.switch)
    .buttonStyle(Pill())
    .preferredColorScheme(light ? .light : .dark)
  }

  private func item(_ p: Pane) -> some View {
    Button { pane = p } label: {
      Label(p.rawValue, systemImage: p.icon)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .foregroundStyle(pane == p ? Theme.accent : Theme.muted)
        .background(pane == p ? Theme.accent.opacity(0.15) : .clear, in: Capsule())
        .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(pane == p ? .isSelected : [])
  }
}

private struct Pill: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 12, weight: .semibold))
      .padding(.horizontal, 14).padding(.vertical, 7)
      .foregroundStyle(Theme.accent)
      .background(Theme.accent.opacity(configuration.isPressed ? 0.3 : 0.16), in: Capsule())
      .contentShape(Capsule())
  }
}

private struct Title: View {
  let plain: String, accent: String
  var body: some View {
    Text("\(Text(plain)) \(Text(accent).foregroundStyle(Theme.accent))").font(.system(size: 40, weight: .heavy))
  }
}

private struct Card<Content: View>: View {
  @ViewBuilder var content: Content
  var body: some View {
    VStack(alignment: .leading, spacing: 10) { content }
      .padding(18)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
  }
}

private func note(_ s: String) -> some View {
  Text(s).font(.callout).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
}

private func openPrivacy(_ anchor: String) {
  if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") { NSWorkspace.shared.open(url) }
}

// MARK: Fans

private struct FansPane: View {
  @ObservedObject private var fans = Fans.shared
  @State private var confirm = false
  @State private var battery = Vitals.batteryCelsius()
  private let tick = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

  var body: some View {
    Title(plain: "The", accent: "fans")
    note("Set the fan speed yourself, or have it rise when the battery gets warm. Voice works too: hold Control and Option and say “set the fans to 4000” or “fans back to auto”.")
    Card {
      Text(fans.readings.isEmpty ? "No fans found on this Mac." : fans.readings.enumerated().map { "Fan \($0.offset + 1): \(Int($0.element.speed)) RPM" }.joined(separator: "    "))
        .font(.system(size: 15, weight: .semibold).monospacedDigit())
      if let battery { note("Battery \(Int(battery.rounded()))°C") }
    }
    .onReceive(tick) { _ in battery = Vitals.batteryCelsius() }
    Card {
      Toggle("Control the fans", isOn: Binding(get: { fans.enabled }, set: { on in if on { confirm = true } else { fans.turnOff() } }))
        .disabled(fans.readings.isEmpty)
      note("Off by default. Needs a helper with admin rights, which you approve in System Settings.")
      if fans.needsApproval { note("Waiting for you to allow Nurture under System Settings → General → Login Items & Extensions.") }
      if let problem = fans.problem { Text(problem).font(.callout).foregroundStyle(.red) }
    }
    .confirmationDialog("Turn on manual fan control?", isPresented: $confirm) {
      Button("Turn on") { fans.turnOn() }
    } message: {
      Text("A low speed under heavy load can make your Mac run hot and wear it out. It uses undocumented hardware controls. Use at your own risk.")
    }
    if fans.enabled {
      Card {
        Toggle("Set the speed myself", isOn: Binding(get: { fans.speed > 0 }, set: { fans.speed = $0 ? Int(fans.range.lowerBound) : 0 }))
        if fans.speed > 0 {
          Slider(value: Binding(get: { Double(fans.speed) }, set: { fans.speed = Int($0) }), in: fans.range)
          note("\(fans.speed) RPM")
        }
      }
      Card {
        Toggle("When the battery gets warm", isOn: $fans.ruleOn)
        Stepper("At \(fans.degrees)°C", value: $fans.degrees, in: 25...55)
        Stepper("Run the fans at \(fans.ruleSpeed) RPM", value: $fans.ruleSpeed, in: Int(fans.range.lowerBound)...Int(fans.range.upperBound), step: 100)
      }
      note("Speeds stay within the fans' own limits. macOS takes the fans back if the Mac runs hot, or if Nurture quits or stops responding.")
    }
  }
}

// MARK: Dashboard

private struct DashboardPane: View {
  @ObservedObject private var store = Store.shared
  @State private var search = ""
  @State private var confirmClear = false
  @State private var micOK = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
  @State private var axOK = AXIsProcessTrusted()
  private let tick = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

  private var days: [(day: Date, words: Int)] {
    let cal = Calendar.current, today = cal.startOfDay(for: Date())
    let byDay = Dictionary(grouping: store.data.history) { cal.startOfDay(for: $0.date) }
    return (0..<7).reversed().map { back in
      let d = cal.date(byAdding: .day, value: -back, to: today)!
      return (d, byDay[d]?.reduce(0) { $0 + $1.words } ?? 0)
    }
  }

  var body: some View {
    let history = store.data.history
    let total = history.reduce(0) { $0 + $1.words }
    let seconds = history.reduce(0.0) { $0 + $1.seconds }
    let week = days
    let shown = search.isEmpty ? history : history.filter {
      $0.text.localizedCaseInsensitiveContains(search) || $0.app.localizedCaseInsensitiveContains(search)
    }
    let first = NSFullUserName().split(separator: " ").first.map(String.init) ?? "there"

    Title(plain: "Hello,", accent: first)

    if !micOK {
      banner("Nurture needs the microphone to hear you.", button: "Allow microphone") {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
          AVCaptureDevice.requestAccess(for: .audio) { _ in }
        } else { openPrivacy("Privacy_Microphone") }
      }
    }
    if !axOK {
      banner("Accessibility lets Nurture hear the Control key everywhere and paste for you.", button: "Allow Accessibility") {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        openPrivacy("Privacy_Accessibility")
      }
    }

    VStack(alignment: .leading, spacing: 6) {
      Text("Hold Control and talk.").font(.system(size: 22, weight: .bold))
      Text("Let go and the words land where your cursor is.").opacity(0.75)
    }
    .foregroundStyle(.white)
    .padding(22)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Theme.hero, in: RoundedRectangle(cornerRadius: 14))
    .onReceive(tick) { _ in
      micOK = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
      axOK = AXIsProcessTrusted()
    }

    HStack(spacing: 12) {
      stat("Words in history", total)
      stat("Words, last 7 days", week.reduce(0) { $0 + $1.words })
      stat("Dictations", history.count)
      stat("Words a minute", seconds > 0 ? Int(Double(total) / seconds * 60) : 0)
    }

    Card {
      Text("Last 7 days").font(.headline)
      let top = max(week.map(\.words).max() ?? 0, 1)
      HStack(alignment: .bottom, spacing: 14) {
        ForEach(week, id: \.day) { d in
          VStack(spacing: 6) {
            Text("\(d.words)").font(.caption).foregroundStyle(Theme.muted)
            RoundedRectangle(cornerRadius: 5).fill(Theme.accent).frame(height: max(3, 90 * CGFloat(d.words) / CGFloat(top)))
            Text(d.day, format: .dateTime.weekday(.abbreviated)).font(.caption).foregroundStyle(Theme.muted)
          }
          .frame(maxWidth: .infinity)
          .accessibilityElement(children: .combine)
        }
      }
      .frame(height: 140, alignment: .bottom)
    }

    HStack {
      Text("Recent").font(.title2.bold())
      Spacer()
      TextField("Search history", text: $search).textFieldStyle(.roundedBorder).frame(width: 240)
      Button("Clear all") { confirmClear = true }
        .disabled(history.isEmpty)
        .confirmationDialog("Delete all history?", isPresented: $confirmClear) {
          Button("Delete all", role: .destructive) { store.data.history = [] }
        } message: { Text("This can't be undone.") }
    }
    if shown.isEmpty { note(history.isEmpty ? "Nothing dictated yet." : "No matches.") }
    LazyVStack(spacing: 10) {
      ForEach(shown) { e in
        Card {
          Text(e.text).textSelection(.enabled).lineLimit(6)
          HStack {
            note("\(e.app) · \(e.words) words · \(e.date.formatted(date: .abbreviated, time: .shortened))")
            Spacer()
            Button("Copy") {
              NSPasteboard.general.clearContents()
              NSPasteboard.general.setString(e.text, forType: .string)
            }
            Button("Delete") { store.data.history.removeAll { $0.id == e.id } }
          }
        }
      }
    }
  }

  private func stat(_ label: String, _ value: Int) -> some View {
    Card {
      Text(value, format: .number).font(.system(size: 28, weight: .heavy))
      note(label)
    }
  }

  private func banner(_ text: String, button: String, action: @escaping () -> Void) -> some View {
    Card {
      HStack {
        Label(text, systemImage: "exclamationmark.triangle")
        Spacer()
        Button(button, action: action)
      }
    }
  }
}

// MARK: Polish and Memory

private struct PolishPane: View {
  @ObservedObject private var store = Store.shared
  @AppStorage("agentPrompts") private var agentPrompts = false

  var body: some View {
    Title(plain: "How much", accent: "polish")
    Card {
      Toggle("Shape prompts for coding agents", isOn: $agentPrompts)
      note("In Claude, terminals and code editors, longer dictations become a clear instruction. Check it before you send it.")
    }
    note("Light removes filler sounds. Balanced also fixes punctuation and self-corrections. Strict rewrites into tidy prose. Balanced and Strict need Apple Intelligence; without it you get Light.")
    ForEach(Category.allCases, id: \.self) { c in
      Card {
        Text(c.rawValue).font(.headline)
        Picker(c.rawValue, selection: Binding(get: { store.level(c) }, set: { store.data.levels[c.rawValue] = $0 })) {
          ForEach(Level.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 340)
      }
    }
  }
}

private struct MemoryPane: View {
  @ObservedObject private var store = Store.shared

  var body: some View {
    Title(plain: "What Nurture", accent: "remembers")
    note("Stored on this Mac. Only Apple's on-device model reads it.")
    field("About you", "Used when answering your questions.", $store.data.memory.about)
    field("People", "Names to spell correctly, separated by commas or new lines.", $store.data.memory.people)
    field("Words", "Jargon, brands and unusual spellings. To fix a mishearing, write heard = written, for example super base = Supabase.", $store.data.memory.words)
    field("Links", "Addresses you may ask about.", $store.data.memory.links)
    field("Writing rules", "How you like text written. Applies to Balanced and Strict.", $store.data.memory.rules)
  }

  private func field(_ title: String, _ hint: String, _ text: Binding<String>) -> some View {
    Card {
      Text(title).font(.headline)
      note(hint)
      TextEditor(text: text)
        .font(.body).scrollContentBackground(.hidden)
        .padding(8).frame(height: 80)
        .background(Theme.page, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel(title)
    }
  }
}

// MARK: Agents, Notch, Ask

private struct AgentsPane: View {
  @State private var connected = Agents.claudeConnected
  @State private var confirm = false
  @State private var error: String?

  var body: some View {
    Title(plain: "Your", accent: "agents")
    Card {
      Text("Claude Code").font(.headline)
      note(connected ? "Connected." : "Not connected. Connecting adds hooks to ~/.claude/settings.json, after backing the file up.")
      Button(connected ? "Disconnect" : "Connect") { confirm = true }
        .confirmationDialog(connected ? "Disconnect Claude Code?" : "Connect Claude Code?", isPresented: $confirm) {
          Button(connected ? "Disconnect" : "Connect") { toggle() }
        } message: {
          Text(connected ? "Nurture's hooks will be removed from ~/.claude/settings.json."
                         : "Nurture will back up ~/.claude/settings.json, then add its hooks to it.")
        }
      if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
    }
    .onAppear { connected = Agents.claudeConnected }
  }

  private func toggle() {
    do {
      if connected { try Agents.disconnect() } else { try Agents.connect() }
      error = nil
    } catch let e { error = e.localizedDescription }
    connected = Agents.claudeConnected
  }
}

private struct NotchPane: View {
  @AppStorage("notchEnabled") private var enabled = true
  @AppStorage("notchNowPlaying") private var nowPlaying = true
  @AppStorage("notchBatteries") private var batteries = true
  @AppStorage("notchControls") private var controls = true
  @AppStorage("notchToday") private var today = true
  @AppStorage("notchMoments") private var moments = true
  @AppStorage("notchVitals") private var vitals = true
  @AppStorage("lyrics") private var lyrics = false
  @AppStorage("answerInNurture") private var answerHere = true

  var body: some View {
    Title(plain: "The", accent: "notch")
    note("A black shape at the top centre of the screen that opens when you click it or tap Command. Click elsewhere or press Esc to close it.")
    Card { Toggle("Show the notch", isOn: $enabled) }
    Card {
      Toggle("Charging animations", isOn: $moments)
      HStack {
        Button("Preview charging") { Notch.shared.preview(Moment(kind: .charging, percent: MomentWatcher.power()?.percent ?? 80)) }
      }
    }
    Card {
      Toggle("Answer Claude's questions in Nurture", isOn: $answerHere)
      note("Claude waits up to 2 minutes for your click here before showing its own question. “Answer in Claude” hands it back at once. Needs Connect on the Agents page.")
    }
    Card {
      Toggle("Memory and battery temperature beside the camera", isOn: $vitals)
      Toggle("Now playing", isOn: $nowPlaying)
      Toggle("Lyrics (sends the song title and artist to lrclib.net)", isOn: $lyrics)
      Toggle("Batteries", isOn: $batteries)
      Toggle("Controls", isOn: $controls)
      Toggle("Today", isOn: $today)
    }
    .disabled(!enabled)
  }
}

private struct AppsPane: View {
  @State private var accounts: [String] = []
  @AppStorage("hnWord") private var hnWord = ""
  @State private var status = ""
  @State private var busy = false
  @State private var refresh = 0

  var body: some View {
    Title(plain: "Your", accent: "apps")
    note("Sign in through your browser. No tokens to copy.")
    if !status.isEmpty { note(status) }
    Group {
      linkCard("Vercel", connected: Apps.vercel, note: "Nurture can list deployments and redeploy.",
               connect: { try await VercelCLI.login() }, disconnect: { UserDefaults.standard.removeObject(forKey: "vercelConnected") })
      linkCard("Supabase", connected: Apps.supabase, note: "Read only: your organisations and projects.",
               connect: { try await Supabase.connect() }, disconnect: { Supabase.disconnect() })
      linkCard("Cloudflare", connected: Cloudflare.connected, note: "Lists your Workers and Pages sites.",
               connect: { try await Cloudflare.login() }, disconnect: { UserDefaults.standard.removeObject(forKey: "cloudflareConnected") })
      if Tool.path("stripe") == nil {
        Card {
          Text("Stripe").font(.headline)
          note("Install Stripe's own tool first. Run this in Terminal, then reopen this page:")
          Text("npm i -g @stripe/cli").font(.system(.body, design: .monospaced)).textSelection(.enabled)
        }
      } else {
        linkCard("Stripe", connected: Stripe.connected, note: "Read only: balance and recent payments. Nurture never moves money.",
                 connect: { try await Stripe.login { code in Task { @MainActor in status = "Check this pairing code matches in your browser: \(code)" } } },
                 disconnect: { UserDefaults.standard.removeObject(forKey: "stripeConnected") })
      }
      Card {
        Text("Proton Mail").font(.headline)
        note("Proton only works with other apps through Proton Mail Bridge, which needs a paid Proton plan. Install Bridge, sign in there, add the account to Apple Mail, then press Connect Mail below.")
        Button("Get Proton Mail Bridge") { NSWorkspace.shared.open(URL(string: "https://proton.me/mail/bridge")!) }
      }
      linkCard("GitHub", connected: GitHub.connected, note: "Read only: your pull requests, through the gh tool you're signed in to.",
               connect: { try await GitHub.connect() }, disconnect: { UserDefaults.standard.removeObject(forKey: "githubConnected") })
      Card {
        Text("Hacker News").font(.headline)
        note("Stories mentioning this word show in the notch. Only the word is sent. Leave empty to switch off.")
        TextField("Word to watch", text: $hnWord).textFieldStyle(.roundedBorder).frame(maxWidth: 280)
      }
      mailCard("Gmail", sign: "Google")
      mailCard("Outlook", sign: "Microsoft Exchange or Outlook.com")
      Card {
        Text("Mail").font(.headline)
        if Apps.mail {
          note(accounts.isEmpty ? "Connected." : "Connected: \(accounts.joined(separator: ", "))")
          Button("Disconnect") { UserDefaults.standard.removeObject(forKey: "mailConnected"); accounts = []; refresh += 1 }
        } else {
          note("After adding an account above, press this and allow Nurture to control Mail.")
          Button("Connect Mail") {
            Task {
              do {
                accounts = try await MailApp.accounts()
                if accounts.isEmpty { status = "Mail has no accounts yet. Add one first." }
                else { UserDefaults.standard.set(true, forKey: "mailConnected"); status = "Mail connected." }
              } catch { status = error.localizedDescription }
              refresh += 1
            }
          }
        }
        note("Calendars from the same accounts work too; Nurture asks for Calendar access the first time.")
      }
    }
    .id(refresh)
  }

  private func mailCard(_ name: String, sign: String) -> some View {
    Card {
      Text(name).font(.headline)
      note("Add the account in System Settings → Internet Accounts → Add Account → \(sign), and switch Mail and Calendars on.")
      Button("Sign in to \(name)") {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension")!)
      }
    }
  }

  private func linkCard(_ name: String, connected: Bool, note words: String,
                        connect: @escaping () async throws -> Void, disconnect: @escaping () -> Void) -> some View {
    Card {
      Text(name).font(.headline)
      note(words)
      if connected {
        Text("Connected")
        Button("Disconnect") { disconnect(); refresh += 1 }
      } else {
        Button("Sign in with \(name)") {
          busy = true
          status = "Finish signing in to \(name) in your browser."
          Task {
            do { try await connect(); status = "\(name) connected." } catch { status = error.localizedDescription }
            busy = false
            refresh += 1
          }
        }
        .disabled(busy)
      }
    }
  }
}

private struct AskPane: View {
  @AppStorage("speakAnswers") private var speak = true

  var body: some View {
    Title(plain: "Just", accent: "ask")
    Card {
      Toggle("Read answers aloud", isOn: $speak)
      note("Uses your Mac's own voices. For a more natural one, download a Premium voice in System Settings → Accessibility → Read & Speak → System voice.")
      Button("Hear it") { Voice.shared.say("Hello, I'm Nurture. This is how I sound.") }
    }
    Card {
      Text("Rewrite by voice").font(.headline)
      note("Select some text, hold Control + Option and say the change, such as “make this shorter”. With text selected, Ask always rewrites it.")
    }
    Card {
      Text("Hold Control + Option, say what you want, then let go.").font(.headline)
      note("Free: Apple's on-device model understands you. Connected apps are reached directly from this Mac.")
    }
    Card {
      Text("Try").font(.headline)
      note("“Any unread email?” · “Email Sam that I'm running late” · “What's on today?” · “Add lunch tomorrow at one” · “Did any deploy fail?” · “Redeploy my blog” · “How are my Supabase projects?”")
      note("Also: “Morning brief” · “How are my pull requests?” · “How much did I make today?”")
      note("It acts without asking and shows what it did. Email only goes to an address you say or save under Memory → People.")
    }
  }
}

// MARK: Settings

private struct SettingsPane: View {
  @AppStorage("mic") private var mic = ""
  @AppStorage("language") private var language = "en-GB"
  @AppStorage("muteWhileDictating") private var mute = true
  @AppStorage("screenNames") private var screenNames = true
  @AppStorage("attachScreenshots") private var attach = true
  @AppStorage("light") private var light = false
  @State private var atLogin = SMAppService.mainApp.status == .enabled
  @State private var loginError: String?
  private let microphones = Audio.microphones

  var body: some View {
    Title(plain: "Your", accent: "settings")
    Card {
      Text("Keys").font(.headline)
      key("Hold Control", "Talk")
      key("Tap Control", "Hands-free; tap again to finish")
      key("Double-tap Control", "Paste the last dictation again")
      key("Control + Option", "Ask a question")
      key("Esc", "Cancel")
    }
    Card {
      Picker("Microphone", selection: $mic) {
        Text("System default").tag("")
        ForEach(microphones, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
        if !mic.isEmpty && !microphones.contains(where: { $0.uniqueID == mic }) { Text("Saved microphone (not connected)").tag(mic) }
      }
      Picker("Language", selection: $language) {
        ForEach(["en-GB", "en-US", "es-ES", "fr-FR", "de-DE", "pt-BR", "it-IT"], id: \.self) {
          Text(Locale.current.localizedString(forIdentifier: $0) ?? $0).tag($0)
        }
      }
      Toggle("Mute the speakers while dictating", isOn: $mute)
      Toggle("Paste screenshots from the last 2 minutes with your dictation", isOn: $attach)
      Toggle("Use names from the front window's title to help spelling", isOn: $screenNames)
    }
    Card {
      Toggle("Launch at login", isOn: Binding(get: { atLogin }, set: setLogin))
      if let loginError { Text(loginError).foregroundStyle(.red) }
      Picker("Look", selection: $light) {
        Text("Dark").tag(false)
        Text("Light").tag(true)
      }
      .pickerStyle(.segmented).frame(maxWidth: 260)
    }
  }

  private func key(_ keys: String, _ does: String) -> some View {
    HStack {
      Text(keys).fontWeight(.semibold).frame(width: 160, alignment: .leading)
      Text(does).foregroundStyle(Theme.muted)
    }
  }

  private func setLogin(_ on: Bool) {
    do {
      if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
      loginError = nil
    } catch { loginError = error.localizedDescription }
    atLogin = SMAppService.mainApp.status == .enabled
    if on && SMAppService.mainApp.status == .requiresApproval {
      loginError = "Approve Nurture in System Settings, under Login Items."
      SMAppService.openSystemSettingsLoginItems()
    }
  }
}
