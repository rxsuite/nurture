import AppKit
import SwiftUI
import EventKit
import IOKit.ps

private let accent = Color(red: 0x92 / 255, green: 0xac / 255, blue: 0xe8 / 255)
private let ink = Color(red: 0xf0 / 255, green: 0xf0 / 255, blue: 0xf5 / 255)
private let muted = Color(red: 0xa0 / 255, green: 0xa0 / 255, blue: 0xa8 / 255)
private let card = Color(red: 0x23 / 255, green: 0x23 / 255, blue: 0x25 / 255)

/// The black shape hanging from the top of the screen. The window is always exactly the size of its content.
@MainActor final class Notch {
  static let shared = Notch()
  private let model = NotchModel()
  private var panel: NSPanel?
  private var size = CGSize.zero

  func install() {
    guard panel == nil else { return }
    let p = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    p.becomesKeyOnlyIfNeeded = true
    p.isOpaque = false
    p.backgroundColor = .clear
    p.hasShadow = false
    p.hidesOnDeactivate = false
    p.isReleasedWhenClosed = false
    p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
    p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
    p.appearance = NSAppearance(named: .darkAqua)
    let host = NotchHost(rootView: NotchView(model: model) { [weak self] s in self?.size = s; self?.place() })
    host.sizingOptions = []
    host.hover = { [weak model] inside in model?.hover(inside) }
    // SwiftUI tap gestures don't fire reliably in a panel that never takes focus, so catch the click here.
    host.click = { [weak model] point, size in
      guard let model, Pref.bool("notchEnabled", true),
            point.y <= max(model.notch.height, 30),
            !model.hovering || abs(point.x - size.width / 2) <= model.notch.width / 2 else { return false }
      // The RAM circle sits just right of the camera; clicking it opens the memory list.
      let ram = point.x - size.width / 2 - model.notch.width / 2 - 5
      let onRAM = !model.hovering && Pref.bool("notchVitals", true) && ram >= 0 && ram <= max(model.notch.height, 30) - 6
      model.pinned = false
      model.answer = nil
      model.toggleOpen()
      if onRAM { model.memory = true }
      return true
    }
    p.contentView = host
    panel = p
    model.panel = p
    NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.measure(); self?.place() }
    }
    measure()
    p.setFrame(NSRect(x: 0, y: 0, width: 1, height: 1), display: false)
    place()
    p.orderFrontRegardless()
    model.start()
    installShortcuts()
    AskLink.listen(asked: { [weak model] q in model?.asked(q) }, gone: { [weak model] id in model?.askGone(id) })
  }

  private var monitors: [Any] = []
  private var commandDown: Date?

  /// Tap Command on its own to open or close. Click anywhere else, or press Esc, to close.
  /// Command used in a shortcut or with a click doesn't count.
  func installShortcuts() {
    monitors.forEach(NSEvent.removeMonitor)
    monitors = []
    let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown]
    if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in
      MainActor.assumeIsolated { self?.shortcut(e, inNotch: false) }
    }) { monitors.append(g) }
    if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in
      MainActor.assumeIsolated { self?.shortcut(e, inNotch: e.window === self?.panel) }
      return e
    }) { monitors.append(l) }
  }

  private func shortcut(_ e: NSEvent, inNotch: Bool) {
    switch e.type {
    case .flagsChanged:
      let flags = e.modifierFlags.intersection([.command, .control, .option, .shift])
      if flags == .command, e.keyCode == 54 || e.keyCode == 55 { commandDown = Date() }
      else {
        if flags.isEmpty, let down = commandDown, Date().timeIntervalSince(down) < 0.4, Pref.bool("notchEnabled", true) {
          model.pinned = false
          model.answer = nil
          model.toggleOpen()
        }
        commandDown = nil
      }
    case .keyDown:
      commandDown = nil
      if e.keyCode == 53 { model.dismiss() }
    default:
      commandDown = nil
      if !inNotch, !model.pinned { model.dismiss() }
    }
  }

  /// While you're typing a reply, dictation goes into that box.
  func takeDictation(_ text: String) -> Bool {
    guard panel?.isKeyWindow == true, model.selected != nil else { return false }
    model.draft += (model.draft.isEmpty ? "" : " ") + text
    return true
  }

  func preview(_ moment: Moment) {
    install()
    model.show(moment)
  }

  func answer(question: String, answer: String, cards: [Apps.Card] = []) {
    install()
    model.replyCards = cards
    model.answer = (question, answer)
  }

  private var screen: NSScreen? { NSScreen.screens.first }

  private func measure() {
    guard let s = screen else { return }
    if s.safeAreaInsets.top > 0, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
      model.notch = CGSize(width: s.frame.width - l.width - r.width, height: s.safeAreaInsets.top)
      model.hardware = true
    } else {
      model.notch = CGSize(width: 180, height: 24)
      model.hardware = false
    }
  }

  private func place() {
    guard let panel, let s = screen else { return }
    // A 1pt report means "show nothing". The window stays ordered in so SwiftUI keeps updating, but is click-through.
    panel.ignoresMouseEvents = size.width <= 1
    let w = max(size.width, 1), h = max(size.height, 1)
    let frame = NSRect(x: (s.frame.midX - w / 2).rounded(), y: s.frame.maxY - h, width: w, height: h)
    if panel.frame != frame { panel.setFrame(frame, display: true) }
    if !panel.isVisible { panel.orderFrontRegardless() }
  }
}

private final class NotchPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
  // AppKit would otherwise push the window below the menu bar.
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// SwiftUI's onHover is unreliable in a background app, so track the mouse here.
private final class NotchHost<V: View>: NSHostingView<V> {
  var hover: (Bool) -> Void = { _ in }
  var click: (CGPoint, CGSize) -> Bool = { _, _ in false }
  override func mouseDown(with event: NSEvent) {
    var p = convert(event.locationInWindow, from: nil)
    if !isFlipped { p.y = bounds.height - p.y }
    if !click(p, bounds.size) { super.mouseDown(with: event) }
  }
  private var area: NSTrackingArea?
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let area { removeTrackingArea(area) }
    let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
    addTrackingArea(a)
    area = a
  }
  override func mouseEntered(with event: NSEvent) { super.mouseEntered(with: event); hover(true) }
  override func mouseExited(with event: NSEvent) { super.mouseExited(with: event); hover(false) }
}

private enum AgentState { case needsYou, working, done
  var colour: Color { self == .needsYou ? Color(red: 0.95, green: 0.38, blue: 0.34) : self == .working ? .white : Color(red: 0.38, green: 0.82, blue: 0.46) }
  var label: String { self == .needsYou ? "Needs you" : self == .working ? "Working" : "Done" }
}
private struct AgentAlert: Identifiable { let id = UUID(); let date = Date(); let title: String; let detail: String; var state = AgentState.done; var session = ""; var transcript = ""; var info: SessionInfo?; var fix = ""; var ask: AskLink.Pending?; var picked: [String: [String]] = [:]; var step = 0 }
private struct Track { let app: String; let title: String; let artist: String; var artURL: URL? = nil; var art: NSImage? = nil }
private struct Battery: Identifiable { let id: Int; let name: String; let percent: Int; let charging: Bool }
private struct Event: Identifiable { let id = UUID(); let title: String; let time: String }

@MainActor private final class NotchModel: ObservableObject {
  @Published var notch = CGSize(width: 180, height: 24)
  @Published var moment: Moment?
  private var watcher = MomentWatcher()
  func show(_ m: Moment) {
    moment = m
    DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { if self.moment?.id == m.id { self.moment = nil } }
  }
  @Published var hardware = false
  @Published var hovering = false
  @Published var answer: (question: String, answer: String)?
  @Published var replyCards: [Apps.Card] = []
  @Published var alerts: [AgentAlert] = []
  @Published var tab = 1
  @Published var memory = false
  @Published var selected: UUID? { didSet { if selected != oldValue { draft = ""; more = false; showPlan = false; reload() } } }
  @Published var draft = ""
  @Published var more = false
  @Published var showPlan = false

  /// The log may have moved on since the alert, so read it again when a card is opened.
  func reload() {
    guard let i = alerts.firstIndex(where: { $0.id == selected }), let info = SessionInfo.read(alerts[i].transcript) else { return }
    alerts[i].info = info
    readAt = Self.changed(alerts[i].transcript)
  }
  private var readAt: Date?
  private static func changed(_ path: String) -> Date? {
    (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
  }
  /// The open card follows the session as it works, but only re-reads the log when it has grown.
  private func follow() {
    guard hovering, let a = alerts.first(where: { $0.id == selected }), Self.changed(a.transcript) != readAt else { return }
    reload()
  }

  func step(_ by: Int) {
    guard let i = alerts.firstIndex(where: { $0.id == selected }), !alerts.isEmpty else { return }
    selected = alerts[(i + by + alerts.count) % alerts.count].id
  }

  /// Puts the words into Claude's message box. You press Return, so it can't go to the wrong chat unseen.
  func sendToClaude(_ text: String) {
    let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !words.isEmpty, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(words, forType: .string)
    Screenshots.shared.ignoreCurrent()
    draft = ""
    pinned = false
    close()
    NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, _ in
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
        guard AXIsProcessTrusted(), NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.anthropic.claudefordesktop" else { return }
        for down in [true, false] {
          let e = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: down)
          e?.flags = .maskCommand
          e?.post(tap: .cghidEventTap)
        }
      }
    }
  }
  @Published var pinned = false
  @Published var awake = false
  @Published var closing = false
  /// An agent that needs you opens the panel; if you never go to it, it tucks away after this time.
  private var holdUntil = Date.distantPast
  private var autoOpened = false
  @Published var cards: [Apps.Card] = []
  private var activity: NSObjectProtocol?
  @Published var track: Track?
  @Published var lyricsOpen = false
  @Published var arranging = false
  func playerPosition() -> Double? {
    guard let app = track?.app, let out = script(app, "return (player position) as integer") else { return nil }
    return Double(out)
  }
  @Published var batteries: [Battery] = []
  @Published var isMuted = false
  @Published var events: [Event] = []
  @Published var calendarStatus = EKEventStore.authorizationStatus(for: .event)
  weak var panel: NSPanel?
  private var clock: Timer?
  private var ticks = 0
  private var calendar = EKEventStore()

  func start() {
    let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
    RunLoop.main.add(t, forMode: .common)
    clock = t
  }

  private var mouseInside: Bool { panel.map { $0.isVisible && NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? false }

  /// Hovering neither opens nor closes it.
  func hover(_ inside: Bool) {}

  func dismiss() {
    Voice.shared.stop()
    pinned = false
    answer = nil
    close()
  }

  /// Shrinks back into the notch first, then lets the window resize.
  func close() {
    guard hovering, !closing else { return }
    withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { closing = true }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) {
      guard self.closing else { return }
      self.hovering = false
      self.closing = false
      self.arranging = false
    }
  }

  func toggleOpen() {
    autoOpened = false
    if hovering && !closing { return close() }
    closing = false
    hovering = true
    selected = nil
    memory = false
    tab = alerts.isEmpty ? 0 : 1
    if hovering { refresh() }
  }

  private func tick() {
    ticks += 1
    if let m = watcher.check(), Pref.bool("notchMoments", true) { show(m) }
    readAgents()
    if ticks % 2 == 0 { follow() }
    if ticks % 180 == 5 { checkDeploys() }
    // Keeps the brief ready, so asking for it is instant.
    if ticks % 240 == 3 { Task { _ = await Briefing.cards(maxAge: 200) } }
    if mouseInside { autoOpened = false }
    if autoOpened, hovering, !pinned, Date() > holdUntil { autoOpened = false; close() }
    if hovering, ticks % 2 == 0 { refresh() }
  }

  func toggleAwake() {
    if let activity { ProcessInfo.processInfo.endActivity(activity); self.activity = nil }
    else { activity = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled], reason: "Keep awake") }
    awake = activity != nil
  }
  func toggleDark() {
    NSAppleScript(source: "tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode")?.executeAndReturnError(nil)
  }
  func airDrop() { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app/Contents/Applications/AirDrop.app")) }

  private func push(_ a: AgentAlert) {
    // While a question is waiting, other notices for that session mustn't replace it.
    if a.ask == nil, a.state == .needsYou, alerts.contains(where: { $0.session == a.session && $0.ask != nil }) { return }
    if !a.session.isEmpty { alerts.removeAll { $0.session == a.session } }
    alerts.insert(a, at: 0)
    if alerts.count > 20 { alerts.removeLast(alerts.count - 20) }
    if a.state == .needsYou, Pref.bool("notchEnabled", true) {
      holdUntil = Date().addingTimeInterval(10)
      autoOpened = !hovering
      closing = false
      hovering = true
      tab = 1
      selected = nil
      memory = false
    }
  }

  // MARK: Agent files. Everything in them is untrusted text: size-capped, shown as plain text, never run.

  private func readAgents() {
    let fm = FileManager.default
    let dir = Store.dir.appendingPathComponent("agents")
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
    guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles) else { return }
    for url in files.prefix(20) {
      let v = try? url.resourceValues(forKeys: keys)
      var data: Foundation.Data?
      if v?.isRegularFile == true, (v?.fileSize ?? .max) <= 262_144 { data = try? Foundation.Data(contentsOf: url) }
      // If it can't be deleted, don't show it again and again.
      guard (try? fm.removeItem(at: url)) != nil, let data,
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
      let event = clean(json["hook_event_name"], 40)
      let folder = clean((json["cwd"] as? String).map { ($0 as NSString).lastPathComponent }, 60)
      let message = clean(json["message"], 300)
      let state: AgentState = event == "Stop" ? .done : event == "UserPromptSubmit" || event == "PostToolUse" ? .working : .needsYou
      let alert = AgentAlert(title: folder.isEmpty ? "Claude" : folder,
                      detail: !message.isEmpty ? message : state == .done ? "Claude has finished." : state == .working ? "Claude is working." : "Claude needs you.",
                      state: state, session: clean(json["session_id"], 80), transcript: json["transcript_path"] as? String ?? "",
                      info: (json["transcript_path"] as? String).flatMap(SessionInfo.read))
      push(alert)
    }
  }

  // MARK: Claude's questions

  func asked(_ q: AskLink.Pending) {
    guard Pref.bool("notchEnabled", true), Pref.bool("answerInNurture", true) else { return AskLink.reply(q.id, nil) }
    var alert = AgentAlert(title: clean(q.folder, 60), detail: clean(q.questions[0].text, 300), state: .needsYou,
                           session: q.session, transcript: q.transcript, info: SessionInfo.read(q.transcript))
    alert.ask = q
    push(alert)
    tab = 1
    memory = false
    selected = alert.id
    // Stays up while Claude is waiting on you.
    autoOpened = false
    NSSound(named: "Glass")?.play()
  }

  /// Claude stopped waiting (time ran out, or it was interrupted).
  func askGone(_ id: Int32) {
    guard let i = alerts.firstIndex(where: { $0.ask?.id == id }) else { return }
    alerts[i].ask = nil
  }

  func pick(_ option: String, in alertID: UUID) {
    guard let i = alerts.firstIndex(where: { $0.id == alertID }), let q = alerts[i].ask else { return }
    let question = q.questions[alerts[i].step]
    var chosen = alerts[i].picked[question.text] ?? []
    if !question.multi { chosen = [option] }
    else if let at = chosen.firstIndex(of: option) { chosen.remove(at: at) }
    else { chosen.append(option) }
    alerts[i].picked[question.text] = chosen
    if !question.multi { next(alertID) }
  }

  func next(_ alertID: UUID) {
    guard let i = alerts.firstIndex(where: { $0.id == alertID }), let q = alerts[i].ask else { return }
    if alerts[i].step + 1 < q.questions.count { alerts[i].step += 1; return }
    let answers = alerts[i].picked.mapValues { $0.joined(separator: ", ") }
    guard answers.count == q.questions.count, !answers.values.contains("") else { return }
    AskLink.reply(q.id, answers)
    alerts[i].ask = nil
    alerts.remove(at: i)
    selected = nil
    dismiss()
  }

  func handBack(_ alertID: UUID) {
    guard let i = alerts.firstIndex(where: { $0.id == alertID }), let q = alerts[i].ask else { return }
    AskLink.reply(q.id, nil)
    alerts[i].ask = nil
  }

  // MARK: Failed deploys come to you

  private var seenFailures: Set<String>?
  private func checkDeploys() {
    guard Apps.vercel else { return }
    Task {
      guard let all = try? await Apps.deployments() else { return }
      let failed = all.filter { $0["state"] as? String == "ERROR" }
      for d in failed {
        guard let id = d["uid"] as? String, let seen = seenFailures, !seen.contains(id) else { continue }
        let name = clean(d["name"], 60)
        var alert = AgentAlert(title: name, detail: "Vercel deploy failed.", state: .needsYou, session: "vercel-" + id)
        alert.fix = "The latest Vercel deploy of \(name) failed. Read the build log, find the cause and fix it."
        push(alert)
      }
      // The first look only notes what had already failed.
      seenFailures = (seenFailures ?? []).union(failed.compactMap { $0["uid"] as? String })
    }
  }

  private func clean(_ value: Any?, _ limit: Int) -> String {
    guard let s = value as? String else { return "" }
    // Drops control and invisible direction-changing characters.
    let scalars = s.unicodeScalars.prefix(limit).map { u -> Character in
      switch u.properties.generalCategory {
      case .control, .format, .lineSeparator, .paragraphSeparator: return " "
      default: return Character(u)
      }
    }
    return String(scalars).trimmingCharacters(in: .whitespaces)
  }

  // MARK: Home data

  func refresh() {
    isMuted = Audio.muted
    let shown = Board.list(UserDefaults.standard.string(forKey: "homeWidgets") ?? Board.standard)
    if shown.contains(.music) { readTrack() }
    if shown.contains(.battery) { readBatteries() }
    if shown.contains(.today) { readEvents() }
    if tab == 2 { loadCards() }
  }

  private var cardsAt = Date.distantPast
  /// At most once a minute, to stay well inside each service's limits.
  func loadCards() {
    guard Date().timeIntervalSince(cardsAt) > 60 else { return }
    cardsAt = Date()
    Task { cards = await Apps.cards() }
  }

  func toggleMute() { Audio.muted.toggle(); isMuted = Audio.muted }

  private static let players = [("Spotify", "com.spotify.client"), ("Music", "com.apple.Music")]

  /// `app` is always one of the two fixed names above; nothing else goes into the script.
  private func script(_ app: String, _ body: String) -> String? {
    guard let id = Self.players.first(where: { $0.0 == app })?.1,
          !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else { return nil }
    var error: NSDictionary?
    let out = NSAppleScript(source: "with timeout of 2 seconds\ntell application id \"\(id)\"\n\(body)\nend tell\nend timeout")?.executeAndReturnError(&error)
    return error == nil ? out?.stringValue ?? "" : nil
  }

  private func readTrack() {
    var found: Track?
    for (app, _) in Self.players {
      let link = app == "Spotify" ? "artwork url of current track" : "\"\""
      guard let out = script(app, """
        if player state is stopped then return ""
        return (player state as text) & linefeed & (name of current track) & linefeed & (artist of current track) & linefeed & (\(link))
        """) else { continue }
      let parts = out.components(separatedBy: "\n")
      guard parts.count >= 3 else { continue }
      var t = Track(app: app, title: parts[1], artist: parts[2])
      // Only pictures from Spotify's own image server.
      if parts.count > 3, let url = URL(string: parts[3]), url.scheme == "https", url.host?.hasSuffix(".scdn.co") == true { t.artURL = url }
      if parts[0] == "playing" { found = t; break }
      if found == nil { found = t }
    }
    if var t = found {
      if let old = track, old.title == t.title, old.artist == t.artist { t.art = old.art }
      else if t.app == "Music" { t.art = musicArt() }
      found = t
    }
    track = found
  }

  private func musicArt() -> NSImage? {
    var error: NSDictionary?
    let out = NSAppleScript(source: "tell application id \"com.apple.Music\" to get raw data of artwork 1 of current track")?.executeAndReturnError(&error)
    return error == nil ? out.flatMap { NSImage(data: $0.data) } : nil
  }

  func control(_ command: String) {
    guard let app = track?.app else { return }
    _ = script(app, command)
    readTrack()
  }

  private func readBatteries() {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { batteries = []; return }
    batteries = list.enumerated().compactMap { i, source in
      guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
            let now = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { return nil }
      let name = d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType ? "Mac" : d[kIOPSNameKey] as? String ?? "Battery"
      return Battery(id: i, name: name, percent: now * 100 / max, charging: d[kIOPSIsChargingKey] as? Bool ?? false)
    }
  }

  func askCalendar() {
    // Without this Info.plist entry macOS refuses the request.
    guard Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") != nil else { return }
    if calendarStatus != .notDetermined {
      if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") { NSWorkspace.shared.open(u) }
      return
    }
    Task {
      _ = try? await EKEventStore().requestFullAccessToEvents()
      calendar = EKEventStore()
      readEvents()
    }
  }

  private func readEvents() {
    calendarStatus = EKEventStore.authorizationStatus(for: .event)
    guard calendarStatus == .fullAccess else { events = []; return }
    let from = Date()
    guard let end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: from)) else { return }
    events = calendar.events(matching: calendar.predicateForEvents(withStart: from, end: end, calendars: nil))
      .sorted { $0.startDate < $1.startDate }
      .map { Event(title: $0.title ?? "Event", time: $0.isAllDay ? "All day" : $0.startDate.formatted(date: .omitted, time: .shortened)) }
  }
}

private struct NotchView: View {
  @ObservedObject var model: NotchModel
  @ObservedObject private var dictation = Dictation.shared
  let resize: (CGSize) -> Void
  @AppStorage("notchEnabled") private var enabled = true
  @AppStorage("notchVitals") private var showVitals = true
  @AppStorage("homeWidgets") private var widgets = Board.standard

  var body: some View {
    content
      .fixedSize()
      .foregroundStyle(ink)
      .tint(accent)
      .onGeometryChange(for: CGSize.self, of: \.size) { size in
        // Resize on the next turn, never in the middle of a layout pass.
        DispatchQueue.main.async { resize(size) }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      .ignoresSafeArea()
  }

  private var topHeight: CGFloat { max(model.notch.height, 30) }
  /// Agent rings and vitals share one size, with 3pt of black above and below.
  private var circleSize: CGFloat { topHeight - 6 }

  @ViewBuilder private var content: some View {
    if dictation.phase != .idle && model.selected == nil {
      closed(width: model.notch.width + 90) { live }
    } else if let a = model.answer {
      opened { glass { VStack(alignment: .leading, spacing: 10) { answerView(a.question, a.answer) }.padding(8).background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 20)) } }
    } else if enabled && model.hovering {
      opened {
        if model.memory { glass { MemoryPanel() } }
        else if let a = model.alerts.first(where: { $0.id == model.selected }) { glass { detail(a) } }
        else if model.tab == 0 { glass { homeGrid } }
        else if model.tab == 2 { glass { appGrid } }
        else { glass { agentList } }
        tabs
      }
    } else if enabled, let m = model.moment {
      MomentView(moment: m, camera: CGSize(width: model.notch.width, height: model.notch.height)).id(m.id)
    } else if enabled {
      // Idle: a thin glow under the camera, plus a ring per agent state. Click to open.
      if model.alerts.isEmpty && !showVitals {
        VStack(spacing: 0) {
          // Solid, so it receives clicks; it sits over the camera housing.
          NotchShape().fill(model.hardware ? Color.black : .black.opacity(0.05)).frame(width: model.notch.width, height: topHeight)
          glow(34).padding(.bottom, 4)
        }
      } else {
        VStack(spacing: 0) {
          // Agents on the left, this Mac's vitals on the right. Both wings are the same width, so the camera stays centred.
          HStack(spacing: 0) {
            HStack(spacing: 6) {
              ForEach([AgentState.needsYou, .working, .done], id: \.self) { ring($0) }
              Spacer(minLength: 0)
            }
            .padding(.leading, NotchShape.ear + 5)
            .frame(width: wingWidth)
            Color.clear.frame(width: model.notch.width)
            HStack(spacing: 0) {
              if showVitals { VitalsRow(size: circleSize) }
              Spacer(minLength: 0)
            }
            .padding(.leading, 5)
            .frame(width: wingWidth)
          }
          .frame(height: topHeight)
          .background(NotchShape().fill(.black))
          glow(34).padding(.vertical, 2)
        }
      }
    } else {
      Color.clear.frame(width: 1, height: 1)
    }
  }

  @ViewBuilder private func ring(_ state: AgentState) -> some View {
    let count = model.alerts.filter { $0.state == state }.count
    if count > 0 {
      Text("\(count)").font(.system(size: 11, weight: .bold))
        .frame(width: circleSize, height: circleSize)
        .background { if state == .working { SpinningRing() } else { Circle().stroke(state.colour, lineWidth: 2) } }
        .shadow(color: state == .needsYou ? state.colour : .clear, radius: 5)
        .accessibilityLabel("\(count) \(state.label)")
    }
  }

  private var ringsWidth: CGFloat {
    let n = CGFloat(Set(model.alerts.map(\.state)).count)
    return NotchShape.ear + 5 + n * circleSize + max(n - 1, 0) * 6 + 5
  }

  private var wingWidth: CGFloat {
    max(model.alerts.isEmpty ? 0 : ringsWidth, showVitals ? 5 + VitalsRow.width(circleSize) + 5 + NotchShape.ear : 0)
  }

  private func glow(_ width: CGFloat) -> some View {
    Capsule().fill(accent).frame(width: width, height: 3).shadow(color: accent, radius: 5)
  }

  private func closed(width: CGFloat, @ViewBuilder _ inner: () -> some View) -> some View {
    VStack(spacing: 0) {
      Color.clear.frame(height: topHeight)
      inner().padding(.horizontal, 16)
    }
    .frame(width: width - 2 * NotchShape.ear)
    .padding(.horizontal, NotchShape.ear)
    .background(NotchShape().fill(.black))
  }

  /// Icons level with the camera, then the frosted panels hanging below.
  private func opened(@ViewBuilder _ inner: () -> some View) -> some View {
    Unfold(closing: model.closing) { VStack(spacing: 8) {
      HStack(spacing: 14) {
        ForEach([AgentState.needsYou, .working, .done], id: \.self) { ring($0) }
        icon("house.fill", "Home") { model.memory = false; model.selected = nil; model.tab = 0 }
        icon("memorychip", "Memory") { model.selected = nil; model.memory = true }
        Spacer()
        icon(model.pinned ? "lock.fill" : "lock.open.fill", "Keep open") { model.pinned.toggle() }
      }
      .font(.system(size: 12))
      .padding(.horizontal, 22)
      .frame(width: 440, height: topHeight)
      .background(NotchShape().fill(.black))
      inner()
    } }
  }

  private func glass(@ViewBuilder _ inner: () -> some View) -> some View {
    inner()
      .padding(12)
      .frame(width: 470)
      .glassEffect(.regular.tint(.black.opacity(0.45)), in: RoundedRectangle(cornerRadius: 28))
  }

  private var tabs: some View {
    HStack(spacing: 4) {
      tab("Home", "house.fill", 0)
      tab("Agents", "sparkles", 1)
      tab("Apps", "square.grid.2x2.fill", 2)
    }
    .padding(4).background(.black, in: Capsule())
  }

  private func tab(_ name: String, _ symbol: String, _ index: Int) -> some View {
    Button { model.memory = false; model.tab = index; model.selected = nil; if index == 2 { model.loadCards() } } label: {
      Label(name, systemImage: symbol).font(.system(size: 11, weight: .semibold))
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(model.tab == index ? Color.white.opacity(0.18) : .clear, in: Capsule())
    }
    .buttonStyle(.plain)
  }

  // MARK: Agents

  @ViewBuilder private var agentList: some View {
    if model.alerts.isEmpty {
      Text("No agents yet").font(.system(size: 12)).foregroundStyle(muted).frame(maxWidth: .infinity).padding(8)
    } else {
      ScrollView { VStack(spacing: 8) { ForEach(model.alerts) { row($0) } } }
        .frame(height: min(260, CGFloat(model.alerts.count) * 58 - 8))
    }
  }

  private func status(_ a: AgentAlert) -> (String, Color) {
    a.state == .done && a.info?.forYou == true ? ("For you", accent) : (a.state.label, a.state.colour)
  }

  private var claudeMark: some View {
    Image(systemName: "asterisk").font(.system(size: 14, weight: .black)).foregroundStyle(Color(red: 0.85, green: 0.47, blue: 0.34))
  }

  private func name(_ a: AgentAlert) -> String { a.info.flatMap { $0.title.isEmpty ? nil : $0.title } ?? a.title }

  private func row(_ a: AgentAlert) -> some View {
    // Rows stay the same size on hover; clicking opens the card.
    return Button { model.selected = a.id } label: {
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 10) {
          Image(systemName: a.state == .done ? "checkmark.circle.fill" : a.state == .working ? "circle.dotted" : "exclamationmark.circle.fill")
            .font(.system(size: 18)).foregroundStyle(a.state == .needsYou ? a.state.colour : accent)
          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
              Text(verbatim: name(a)).font(.system(size: 12, weight: .semibold)).lineLimit(1)
              if let t = a.info?.tokens, t > 0 { Text(verbatim: "\(t / 1000)k").font(.system(size: 10)).foregroundStyle(muted) }
            }
            Text(verbatim: a.state == .done ? a.info?.headline ?? a.detail : a.detail).font(.system(size: 11)).foregroundStyle(muted).lineLimit(1)
          }
          Spacer()
          Text(status(a).0).font(.system(size: 11, weight: .semibold)).foregroundStyle(status(a).1)
        }
      }
      .padding(.horizontal, 12).padding(.vertical, 9).frame(minHeight: 50)
      .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  @ViewBuilder private func preview(_ path: String) -> some View {
    if path.hasPrefix("/"), ["png", "jpg", "jpeg"].contains((path as NSString).pathExtension.lowercased()), let image = NSImage(contentsOfFile: path) {
      Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 90).clipShape(RoundedRectangle(cornerRadius: 6))
    }
  }

  private func pill(_ text: String, white: Bool = false, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(verbatim: text).font(.system(size: 11, weight: .semibold)).lineLimit(1)
        .padding(.horizontal, 13).padding(.vertical, 7)
        .foregroundStyle(white ? Color.black : ink)
        .background(white ? Color.white : .white.opacity(0.16), in: Capsule())
    }
    .buttonStyle(.plain)
  }

  private func detail(_ a: AgentAlert) -> some View {
    let info = a.info ?? SessionInfo()
    let index = model.alerts.firstIndex { $0.id == a.id } ?? 0
    return VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        icon("chevron.left", "Back") { model.selected = nil }
        claudeMark
        Text(status(a).0).font(.system(size: 11, weight: .semibold)).foregroundStyle(status(a).1)
          .padding(.horizontal, 9).padding(.vertical, 4).background(status(a).1.opacity(0.2), in: Capsule())
        Text(verbatim: name(a)).font(.system(size: 12, weight: .bold)).lineLimit(1)
        Spacer()
        if model.alerts.count > 1 {
          icon("chevron.left", "Previous agent") { model.step(-1) }
          Text(verbatim: "\(index + 1) of \(model.alerts.count)").font(.system(size: 11, weight: .semibold)).fixedSize()
          icon("chevron.right", "Next agent") { model.step(1) }
        }
        icon(model.pinned ? "lock.fill" : "lock.open.fill", "Keep open") { model.pinned.toggle() }
        icon("xmark", "Dismiss") { model.handBack(a.id); model.selected = nil; model.alerts.removeAll { $0.id == a.id } }.foregroundStyle(AgentState.needsYou.colour)
      }
      if a.ask == nil {
        Text(verbatim: a.state == .done && !info.headline.isEmpty ? info.headline : a.detail)
          .font(.system(size: 16, weight: .bold)).lineLimit(4).fixedSize(horizontal: false, vertical: true)
      }
      if a.ask == nil, !info.detail.isEmpty {
        HStack(alignment: .top) {
          if model.more {
            ScrollView { Text(verbatim: info.detail).font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 130)
          } else {
            Text(verbatim: info.detail).font(.system(size: 12)).lineLimit(1)
            Spacer(minLength: 4)
          }
          pill(model.more ? "less" : "more") { model.more.toggle() }
        }
      }
      if let q = a.ask { questionView(a, q) }
      if !a.fix.isEmpty { pill("Fix with Claude", white: true) { model.sendToClaude(a.fix) } }
      if !info.recap.isEmpty { Text(verbatim: info.recap).font(.system(size: 12)).foregroundStyle(ink.opacity(0.8)).lineLimit(2) }
      preview(info.look)
      if !info.next.isEmpty {
        HStack(spacing: 6) { ForEach(Array(info.next.prefix(2).enumerated()), id: \.offset) { _, n in pill(n) { model.sendToClaude(n) } } }
      }
      if !info.plan.isEmpty {
        VStack(alignment: .leading, spacing: 5) {
          Button { model.showPlan.toggle() } label: {
            HStack {
              Text(verbatim: "Plan · \(info.planDone) of \(info.plan.count)").font(.system(size: 11, weight: .bold))
              Image(systemName: model.showPlan ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold))
              Spacer()
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          if model.showPlan {
            ForEach(Array(info.plan.prefix(12).enumerated()), id: \.offset) { _, item in
              Label { Text(verbatim: item.text).lineLimit(1) } icon: {
                Image(systemName: item.status == "completed" ? "checkmark.circle.fill" : item.status == "in_progress" ? "circle.dotted" : "circle")
              }
              .font(.system(size: 11))
            }
          }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
      }
      if a.ask == nil { pill("Done", white: true) { model.selected = nil; model.alerts.removeAll { $0.id == a.id } } }
      replyBox
      HStack {
        Text(verbatim: info.model).foregroundStyle(muted)
        Spacer()
        if info.tokens > 0 { Text(verbatim: "\(info.tokens / 1000)k context").foregroundStyle(muted) }
        Button { openClaude() } label: { Label("Open in Claude", systemImage: "arrow.up.forward.square") }.buttonStyle(.plain)
        Button("Later") { model.selected = nil }.buttonStyle(.plain).foregroundStyle(muted)
      }
      .font(.system(size: 11, weight: .semibold))
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder private func questionView(_ a: AgentAlert, _ q: AskLink.Pending) -> some View {
    let question = q.questions[a.step]
    if q.questions.count > 1 { Text(verbatim: "Question \(a.step + 1) of \(q.questions.count)").font(.system(size: 11)).foregroundStyle(muted) }
    Text(verbatim: question.text).font(.system(size: 15, weight: .bold)).lineLimit(8).fixedSize(horizontal: false, vertical: true)
    ForEach(Array(question.options.enumerated()), id: \.offset) { _, option in
      let on = a.picked[question.text]?.contains(option) == true
      Button { model.pick(option, in: a.id) } label: {
        HStack {
          Text(verbatim: option).font(.system(size: 12, weight: .semibold)).lineLimit(2)
          Spacer()
          if on { Image(systemName: "checkmark") }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(.white.opacity(on ? 0.3 : 0.14), in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    }
    HStack(spacing: 6) {
      if question.multi { pill(a.step + 1 < q.questions.count ? "Next" : "Send answer", white: true) { model.next(a.id) } }
      pill("Answer in Claude") { model.handBack(a.id); openClaude() }
    }
  }

  private var replyBox: some View {
    HStack(spacing: 8) {
      icon("plus", "Add a file") {
        let picker = NSOpenPanel()
        NSApp.activate()
        if picker.runModal() == .OK, let url = picker.url { model.draft += (model.draft.isEmpty ? "" : " ") + url.path }
      }
      TextField("Describe a task… or hold Control to say it", text: $model.draft)
        .textFieldStyle(.plain).font(.system(size: 12))
        .onSubmit { model.sendToClaude(model.draft) }
      icon("mic.fill", "Dictate") {
        if case .listening = dictation.phase { dictation.stop() }
        else { dictation.reply = { model.draft += (model.draft.isEmpty ? "" : " ") + $0 }; dictation.start(ask: false) }
      }
      Button { model.sendToClaude(model.draft) } label: {
        Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold)).frame(width: 26, height: 26)
          .background(.white.opacity(model.draft.isEmpty ? 0.14 : 0.35), in: RoundedRectangle(cornerRadius: 9))
      }
      .buttonStyle(.plain).accessibilityLabel("Put in Claude")
    }
    .padding(.horizontal, 10).padding(.vertical, 7)
    .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
    .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.2)))
  }

  private func openClaude() {
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") {
      NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }
  }

  /// A tile in the service's own colour, with its mark and a status dot.
  private static let pages: [String: String] = [
    "Vercel": "https://vercel.com/dashboard", "Supabase": "https://supabase.com/dashboard", "Cloudflare": "https://dash.cloudflare.com",
    "Stripe": "https://dashboard.stripe.com", "GitHub": "https://github.com", "Hacker News": "https://news.ycombinator.com",
  ]

  /// Opens the service's own website in Safari. Mail and Calendar open their apps.
  private static func openPage(_ name: String) {
    if let address = pages[name], let url = URL(string: address) {
      if let safari = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") {
        NSWorkspace.shared.open([url], withApplicationAt: safari, configuration: NSWorkspace.OpenConfiguration())
      } else { NSWorkspace.shared.open(url) }
    } else if name == "Mail" || name == "Calendar" {
      NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/\(name).app"))
    }
  }

  private func appTile(_ c: Apps.Card) -> some View {
    let look = Self.looks[c.name] ?? ("sparkles", accent)
    let first = c.detail.split(separator: "\n").first.map(String.init) ?? ""
    let bad = first.hasPrefix("Failed") || first.contains("refused") || first.contains("didn't")
    return VStack(alignment: .leading, spacing: 7) {
      HStack(spacing: 8) {
        Image(systemName: look.0).font(.system(size: 13, weight: .bold))
          .foregroundStyle(c.name == "Vercel" || c.name == "GitHub" ? Color.white : .black)
          .frame(width: 28, height: 28)
          .background(c.name == "Vercel" ? Color.black : c.name == "GitHub" ? Color(red: 0.43, green: 0.32, blue: 0.78) : look.1,
                      in: RoundedRectangle(cornerRadius: 8))
          .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.25)))
        Text(c.name).font(.system(size: 12, weight: .bold))
        Spacer()
        Circle().fill(bad ? AgentState.needsYou.colour : AgentState.done.colour).frame(width: 7, height: 7)
          .shadow(color: bad ? AgentState.needsYou.colour : .clear, radius: 4)
      }
      Text(verbatim: c.detail).font(.system(size: 11)).foregroundStyle(bad ? AgentState.needsYou.colour : ink.opacity(0.75)).lineLimit(3)
      Spacer(minLength: 0)
    }
    .padding(10)
    .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
    .background {
      let tint = c.name == "Vercel" ? Color.white : c.name == "GitHub" ? Color(red: 0.55, green: 0.42, blue: 0.95) : look.1
      RoundedRectangle(cornerRadius: 16).fill(.black.opacity(0.6))
      RoundedRectangle(cornerRadius: 16).fill(LinearGradient(colors: [tint.opacity(c.name == "Vercel" ? 0.14 : 0.3), .clear], startPoint: .topLeading, endPoint: .bottomTrailing))
      RoundedRectangle(cornerRadius: 16).stroke(tint.opacity(0.35))
    }
  }

  private var appGrid: some View {
    Group {
      if model.cards.isEmpty {
        Text("Connect apps on Nurture's Apps page").font(.system(size: 12)).foregroundStyle(muted).frame(maxWidth: .infinity).padding(8)
      } else {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
          ForEach(model.cards) { card in
            // A button, because taps don't register reliably in a window that never takes focus.
            Button { Self.openPage(card.name) } label: { appTile(card) }
              .buttonStyle(.plain).accessibilityLabel("Open \(card.name)")
          }
        }
      }
    }
  }

  // MARK: Home

  private var homeGrid: some View {
    VStack(spacing: 8) {
      if model.lyricsOpen, Board.list(widgets).contains(.music), let t = model.track {
        LyricsPanel(title: t.title, artist: t.artist, position: { model.playerPosition() }) { model.lyricsOpen = false }
      }
      WidgetBoard(saved: $widgets, editing: $model.arranging) { widget in
        switch widget {
        case .music: music
        case .battery: battery
        case .controls: controls
        case .today: today
        case .vitals: vitalsTile
        case .fans: fansTile
        }
      }
    }
    .font(.system(size: 11))
  }

  private var vitalsTile: some View {
    tile { VitalsRow(size: 40) }.frame(width: 104)
  }

  private var fansTile: some View {
    tile {
      VStack(spacing: 3) {
        Image(systemName: "fanblades").font(.system(size: 18))
        Text(verbatim: Fans.shared.readings.isEmpty ? "No fans" : Fans.shared.readings.map { "\(Int($0.speed))" }.joined(separator: " · "))
          .font(.system(size: 12, weight: .bold).monospacedDigit())
        Text("Fans, RPM").foregroundStyle(muted)
      }
    }
    .frame(width: 104)
  }

  private func tile(@ViewBuilder _ inner: () -> some View) -> some View {
    inner().padding(8)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
      .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.14)))
  }

  private var music: some View {
    tile {
      HStack(spacing: 10) {
        record
        VStack(alignment: .leading, spacing: 2) {
          // A button, because taps don't register reliably in a window that never takes focus.
          Button { model.lyricsOpen.toggle() } label: {
            VStack(alignment: .leading, spacing: 2) {
              Text(verbatim: model.track?.title ?? "Nothing playing").font(.system(size: 12, weight: .bold)).lineLimit(1)
              if let t = model.track { Text(verbatim: t.artist).font(.system(size: 11)).foregroundStyle(muted).lineLimit(1) }
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain).disabled(model.track == nil).help("Show lyrics")
          if model.track != nil {
            HStack(spacing: 4) {
              icon("backward.fill", "Previous") { model.control("previous track") }
              icon("playpause.fill", "Play or pause") { model.control("playpause") }
              icon("forward.fill", "Next") { model.control("next track") }
            }
            .padding(.top, 3)
          }
        }
        Spacer(minLength: 0)
      }
    }
    .frame(minWidth: 180)
  }

  /// A record with the song's cover as its label.
  private var record: some View {
    ZStack {
      Circle().fill(.black)
      Circle().stroke(.white.opacity(0.12)).padding(4)
      Group {
        if let art = model.track?.art {
          Image(nsImage: art).resizable().scaledToFill()
        } else if let url = model.track?.artURL {
          AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.gray.opacity(0.4) }
        } else {
          LinearGradient(colors: [.purple, .orange], startPoint: .top, endPoint: .bottom)
        }
      }
      .frame(width: 44, height: 44)
      .clipShape(Circle())
      Circle().fill(.black).frame(width: 6, height: 6)
    }
    .frame(width: 66, height: 66)
  }

  private var battery: some View {
    tile {
      VStack(spacing: 4) {
        HStack(spacing: 8) {
          ForEach(model.batteries.prefix(2)) { b in
            ZStack {
              Circle().stroke(.white.opacity(0.15), lineWidth: 3)
              Circle().trim(from: 0, to: CGFloat(b.percent) / 100).stroke(.white, lineWidth: 3).rotationEffect(.degrees(-90))
              Image(systemName: b.name == "Mac" ? "laptopcomputer" : "headphones")
            }
            .frame(width: 34, height: 34)
          }
        }
        Text(verbatim: model.batteries.first.map { "\($0.percent)%" } ?? "None").font(.system(size: 13, weight: .bold))
        Text("Battery").foregroundStyle(muted)
      }
    }
    .frame(width: 104)
  }

  private var controls: some View {
    tile {
      Grid(horizontalSpacing: 8, verticalSpacing: 4) {
        GridRow {
          control("cup.and.saucer.fill", "Awake", model.awake) { model.toggleAwake() }
          control("dot.radiowaves.up.forward", "AirDrop", false) { model.airDrop() }
        }
        GridRow {
          control("speaker.slash.fill", "Mute", model.isMuted) { model.toggleMute() }
          control("circle.lefthalf.filled", "Dark", false) { model.toggleDark() }
        }
      }
    }
    .frame(width: 106)
  }

  private func control(_ symbol: String, _ name: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 2) {
        Image(systemName: symbol).frame(width: 26, height: 26)
          .foregroundStyle(on ? Color.black : ink)
          .background(on ? Color.white : .black.opacity(0.5), in: Circle())
        Text(name).font(.system(size: 9, weight: .semibold))
      }
      .frame(width: 40)
    }
    .buttonStyle(.plain)
  }

  private var today: some View {
    tile {
      VStack(alignment: .leading, spacing: 4) {
        HStack {
          Text("Today").font(.system(size: 12, weight: .bold))
          Spacer()
          icon("plus.circle.fill", "Open Calendar") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app")) }
        }
        if model.calendarStatus != .fullAccess {
          Button("Show today's events") { model.askCalendar() }
        } else if model.events.isEmpty {
          Text("Nothing yet").foregroundStyle(muted)
        } else {
          ForEach(model.events.prefix(2)) { e in
            HStack { Text(verbatim: e.time).foregroundStyle(accent); Text(verbatim: e.title).lineLimit(1) }
          }
        }
        Spacer(minLength: 0)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  /// Listening is a glowing bar that grows with your voice.
  @ViewBuilder private var live: some View {
    Group {
      switch dictation.phase {
      case .listening(let ask):
        VStack(spacing: 5) {
          if ask { Text("Ask").font(.system(size: 11, weight: .semibold)).foregroundStyle(accent) }
          Capsule().fill(accent)
            .frame(width: 50 + 150 * CGFloat(dictation.level), height: 3)
            .shadow(color: accent, radius: 6).shadow(color: accent, radius: 12)
            .animation(.easeOut(duration: 0.12), value: dictation.level)
        }
      case .working:
        Shimmer()
      case .message(let s):
        Text(verbatim: s).font(.system(size: 12, weight: .semibold)).lineLimit(2).multilineTextAlignment(.center)
      case .idle:
        EmptyView()
      }
    }
    .frame(maxWidth: .infinity)
    .padding(.top, 3).padding(.bottom, 10)
  }

  private static let looks: [String: (String, Color)] = [
    "Vercel": ("triangle.fill", .white), "Supabase": ("bolt.fill", .green), "Cloudflare": ("cloud.fill", .orange),
    "Stripe": ("creditcard.fill", .indigo), "GitHub": ("arrow.triangle.branch", .white), "Hacker News": ("newspaper.fill", .orange),
    "Mail": ("envelope.fill", .blue), "Calendar": ("calendar", .red),
  ]

  /// One tidy block per app: icon, name, then its lines. Trouble is marked in red.
  private func appBlock(_ card: Apps.Card) -> some View {
    let look = Self.looks[card.name] ?? ("sparkles", accent)
    let lines = card.detail.split(separator: "\n").map(String.init)
    let bad = lines.first.map { $0.hasPrefix("Failed") || $0.contains("refused") || $0.contains("didn't") } ?? false
    return HStack(alignment: .top, spacing: 10) {
      Image(systemName: look.0).font(.system(size: 13, weight: .semibold)).foregroundStyle(look.1)
        .frame(width: 30, height: 30).background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
      VStack(alignment: .leading, spacing: 3) {
        HStack {
          Text(card.name).font(.system(size: 12, weight: .bold))
          Spacer()
          Circle().fill(bad ? AgentState.needsYou.colour : AgentState.done.colour).frame(width: 7, height: 7)
        }
        ForEach(Array(lines.prefix(4).enumerated()), id: \.offset) { _, line in
          Text(verbatim: line).font(.system(size: 11)).foregroundStyle(bad ? AgentState.needsYou.colour : muted)
            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
      }
    }
    .padding(10)
    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
  }

  @ViewBuilder private func answerView(_ question: String, _ answer: String) -> some View {
    HStack(spacing: 8) {
      Image(systemName: "waveform").foregroundStyle(accent)
      Text(verbatim: question).font(.system(size: 13, weight: .bold)).lineLimit(2)
      Spacer()
    }
    if !model.replyCards.isEmpty {
      if !answer.isEmpty {
        Text(verbatim: answer).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
      }
      if model.replyCards.count > 4 {
        ScrollView { VStack(spacing: 6) { ForEach(model.replyCards) { appBlock($0) } } }.frame(height: 330)
      } else {
        VStack(spacing: 6) { ForEach(model.replyCards) { appBlock($0) } }
      }
    } else if answer.count > 420 {
      ScrollView { Text(verbatim: answer).font(.system(size: 14)).frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 200)
    } else {
      Text(verbatim: answer).font(.system(size: 14)).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
    }
    HStack(spacing: 6) {
      Spacer()
      pill("Stop talking") { Voice.shared.stop() }
      pill("Copy") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(model.replyCards.isEmpty ? answer : model.replyCards.map { "\($0.name): \($0.detail)" }.joined(separator: "\n"), forType: .string)
        Screenshots.shared.ignoreCurrent()
      }
      pill("Close", white: true) { Voice.shared.stop(); model.answer = nil }
    }
  }

  private func icon(_ name: String, _ label: String, _ action: @escaping () -> Void) -> some View {
    Button(action: action) { Image(systemName: name).frame(width: 22, height: 20).contentShape(Rectangle()) }
      .buttonStyle(.plain)
      .accessibilityLabel(label)
  }
}

/// Black shape that flares into the top edge of the screen and rounds off underneath.
struct NotchShape: Shape {
  static let ear: CGFloat = 8
  func path(in r: CGRect) -> Path {
    let e = Self.ear, c = min(18, r.height - e)
    var p = Path()
    p.move(to: CGPoint(x: r.minX, y: r.minY))
    p.addQuadCurve(to: CGPoint(x: r.minX + e, y: r.minY + min(e, r.height / 2)), control: CGPoint(x: r.minX + e, y: r.minY))
    p.addLine(to: CGPoint(x: r.minX + e, y: r.maxY - max(c, 0)))
    p.addQuadCurve(to: CGPoint(x: r.minX + e + max(c, 0), y: r.maxY), control: CGPoint(x: r.minX + e, y: r.maxY))
    p.addLine(to: CGPoint(x: r.maxX - e - max(c, 0), y: r.maxY))
    p.addQuadCurve(to: CGPoint(x: r.maxX - e, y: r.maxY - max(c, 0)), control: CGPoint(x: r.maxX - e, y: r.maxY))
    p.addLine(to: CGPoint(x: r.maxX - e, y: r.minY + min(e, r.height / 2)))
    p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - e, y: r.minY))
    p.closeSubpath()
    return p
  }
}

/// Grows out of the notch when it appears and folds back into it when closing.
private struct Unfold<Content: View>: View {
  let closing: Bool
  @ViewBuilder let content: Content
  @State private var shown = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var body: some View {
    let open = shown && !closing
    content
      .scaleEffect(open || reduceMotion ? 1 : 0.4, anchor: .top)
      .blur(radius: open || reduceMotion ? 0 : 8)
      .opacity(open ? 1 : 0)
      .onAppear { withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { shown = true } }
  }
}

/// A whole white circle with a bright head that goes round.
private struct SpinningRing: View {
  var body: some View {
    TimelineView(.animation) { context in
      Circle()
        .stroke(AngularGradient(colors: [.white.opacity(0.25), .white], center: .center), lineWidth: 2)
        .rotationEffect(.degrees(context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) * 360))
    }
  }
}

/// Position comes straight from the clock, so it always swings evenly around the centre of the notch.
private struct Shimmer: View {
  var body: some View {
    TimelineView(.animation) { context in
      Capsule().fill(accent).frame(width: 60, height: 3).shadow(color: accent, radius: 6)
        .offset(x: 40 * sin(context.date.timeIntervalSinceReferenceDate * 4.5))
        .frame(maxWidth: .infinity)
    }
    .frame(height: 5)
  }
}

/// Claude Code hooks that drop each alert into Nurture's folder.
enum Agents {
  private static let events = ["Notification", "Stop", "UserPromptSubmit", "PreToolUse", "PostToolUse"]
  /// The tool events are only wanted for Claude's questions.
  private static let matchers = ["PreToolUse": "AskUserQuestion", "PostToolUse": "AskUserQuestion"]
  private static let marker = "Library/Application Support/Yappi/agents"
  /// Written under a hidden name, then renamed, so a half-written file is never read. Prints nothing, always exits 0.
  private static let command = #"{ umask 077; d="$HOME/Library/Application Support/Yappi/agents"; mkdir -p "$d" && f=$(mktemp "$d/.new.XXXXXXXX") && cat > "$f" && mv "$f" "$d/event.${f##*.}"; } >/dev/null 2>&1; exit 0"#

  private static var file: URL {
    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json").resolvingSymlinksInPath()
  }

  private struct Invalid: LocalizedError {
    var errorDescription: String? { "~/.claude/settings.json isn't in the expected JSON format, so Nurture left it alone." }
  }

  /// nil when there is no file; throws when it exists but can't be understood.
  private static func read() throws -> [String: Any]? {
    guard FileManager.default.fileExists(atPath: file.path) else { return nil }
    guard let root = try JSONSerialization.jsonObject(with: Foundation.Data(contentsOf: file)) as? [String: Any] else { throw Invalid() }
    if let hooks = root["hooks"] {
      guard let hooks = hooks as? [String: Any], events.allSatisfy({ hooks[$0] == nil || hooks[$0] is [Any] }) else { throw Invalid() }
    }
    return root
  }

  private static var askCommand: String {
    let app = (Bundle.main.executablePath ?? "").replacingOccurrences(of: "'", with: "'\\''")
    return "'\(app)' \(AskLink.flag)"
  }

  private static func isOurs(_ hook: Any) -> Bool {
    let c = (hook as? [String: Any])?["command"] as? String ?? ""
    return c.contains(marker) || ((c.contains("Yappi.app/") || c.contains("Nurture.app/")) && c.contains(AskLink.flag))
  }

  /// Removes only Nurture's commands, dropping a group or key only if that left it empty.
  private static func stripped(_ root: [String: Any]) -> [String: Any] {
    guard var hooks = root["hooks"] as? [String: Any] else { return root }
    var removed = false
    for (event, value) in hooks {
      guard let groups = value as? [Any] else { continue }
      var touched = false
      let kept: [Any] = groups.compactMap { item in
        guard var group = item as? [String: Any], let list = group["hooks"] as? [Any], list.contains(where: isOurs) else { return item }
        touched = true
        let rest = list.filter { !isOurs($0) }
        if rest.isEmpty { return nil }
        group["hooks"] = rest
        return group
      }
      guard touched else { continue }
      removed = true
      hooks[event] = kept.isEmpty ? nil : kept
    }
    guard removed else { return root }
    var out = root
    out["hooks"] = hooks.isEmpty ? nil : hooks
    return out
  }

  private static func has(_ root: [String: Any], _ event: String) -> Bool {
    let groups = (root["hooks"] as? [String: Any])?[event] as? [Any] ?? []
    return groups.contains { (($0 as? [String: Any])?["hooks"] as? [Any])?.contains(where: isOurs) == true }
  }

  private static func write(_ root: [String: Any]) throws {
    let fm = FileManager.default
    let mode = (try? fm.attributesOfItem(atPath: file.path))?[.posixPermissions] ?? 0o600
    try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]).write(to: file, options: .atomic)
    try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
  }

  static var claudeConnected: Bool {
    guard let root = try? read() else { return false }
    // An older connection without the question link counts as not connected.
    let linked = ((root["hooks"] as? [String: Any])?["PreToolUse"] as? [[String: Any]] ?? []).contains {
      ($0["hooks"] as? [[String: Any]] ?? []).contains { $0["command"] as? String == askCommand }
    }
    return linked && events.allSatisfy { has(root, $0) }
  }

  static func connect() throws {
    let fm = FileManager.default
    let old = try read()
    // Keep the backup from before Nurture: don't replace it when reconnecting.
    if let old {
      let backup = file.deletingLastPathComponent().appendingPathComponent("settings.json.yappi.backup")
      if !events.contains(where: { has(old, $0) }) || !fm.fileExists(atPath: backup.path) {
        if fm.fileExists(atPath: backup.path) { try fm.removeItem(at: backup) }
        try fm.copyItem(at: file, to: backup)
      }
    }
    var root = stripped(old ?? [:])
    var hooks = root["hooks"] as? [String: Any] ?? [:]
    for event in events {
      // Questions go straight to the running app, so you can answer there; everything else drops a note.
      let hook: [String: Any] = event == "PreToolUse"
        ? ["type": "command", "command": askCommand, "timeout": AskLink.wait + 15]
        : ["type": "command", "command": command]
      var group: [String: Any] = ["hooks": [hook]]
      if let matcher = matchers[event] { group["matcher"] = matcher }
      hooks[event] = (hooks[event] as? [Any] ?? []) + [group]
    }
    root["hooks"] = hooks
    try write(root)
  }

  static func disconnect() throws {
    guard let old = try read(), events.contains(where: { has(old, $0) }) else { return }
    try write(stripped(old))
  }
}
