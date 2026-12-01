import SwiftUI
import Combine
import ServiceManagement
import SMC

/// Manual fan control. Off until switched on. The speed is re-sent every 2 seconds; if that stops,
/// the helper gives the fans back to macOS.
@MainActor final class Fans: ObservableObject {
  static let shared = Fans()
  @AppStorage("fanEnabled") var enabled = false
  /// 0 means macOS decides.
  @AppStorage("fanSpeed") var speed = 0
  @AppStorage("fanRule") var ruleOn = false
  @AppStorage("fanRuleDegrees") var degrees = 38
  @AppStorage("fanRuleSpeed") var ruleSpeed = 4000
  @Published var readings: [SMC.Fan] = []
  @Published var problem: String?
  @Published private(set) var needsApproval = false

  private let smc = SMC()
  private var timer: Timer?
  private var connection: NSXPCConnection?
  private var ruleActive = false
  private var forcing = false
  private var service: SMAppService { .daemon(plistName: fanService + ".plist") }

  var range: ClosedRange<Double> {
    guard let low = readings.map(\.minimum).max(), let high = readings.map(\.maximum).min(), high > low else { return 1200...6000 }
    return low...high
  }

  func start() {
    guard timer == nil else { return }
    tick()
    let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }

  func turnOn() {
    problem = nil
    do { if service.status != .enabled { try service.register() } }
    catch { if service.status != .requiresApproval { problem = "The helper couldn't be installed: \(error.localizedDescription)"; return } }
    enabled = true
    if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    tick()
  }

  func turnOff() {
    send(0)
    enabled = false
    speed = 0
    ruleOn = false
    connection?.invalidate()
    connection = nil
    try? service.unregister()
    tick()
  }

  private func tick() {
    readings = smc?.fans ?? []
    needsApproval = enabled && service.status == .requiresApproval
    guard enabled, service.status == .enabled else { return }
    // Switches off 1.5° below the trigger, so the fans don't flap around it.
    if ruleOn, let t = Vitals.batteryCelsius() {
      if t >= Double(degrees) { ruleActive = true } else if t < Double(degrees) - 1.5 { ruleActive = false }
    } else { ruleActive = false }
    let target = ruleActive ? ruleSpeed : speed
    if target > 0 || forcing { send(target) }
  }

  private func send(_ rpm: Int) {
    guard service.status == .enabled else { return }
    if connection == nil {
      let c = NSXPCConnection(machServiceName: fanService, options: .privileged)
      c.remoteObjectInterface = NSXPCInterface(with: FanControl.self)
      c.invalidationHandler = { [weak self] in Task { @MainActor in self?.connection = nil } }
      c.resume()
      connection = c
    }
    let proxy = connection?.remoteObjectProxyWithErrorHandler { [weak self] _ in
      Task { @MainActor in self?.problem = "The fan helper isn't answering." }
    } as? FanControl
    forcing = rpm > 0
    proxy?.set(rpm: Double(rpm)) { [weak self] error in Task { @MainActor in self?.problem = error } }
  }

  /// Returns what to say back, or nil if the request isn't about the fans.
  func voice(_ request: String) -> String? {
    guard let command = FanCommand.parse(request) else { return nil }
    readings = smc?.fans ?? []
    let now = readings.map { "\(Int($0.speed))" }.joined(separator: " and ")
    if command == .status { return readings.isEmpty ? "I can't read any fans on this Mac." : "The fans are at \(now) RPM." }
    guard enabled, service.status == .enabled else { return "Fan control is off. Turn it on from the Fans page in Nurture first." }
    let clamp = { (v: Int) in Int(min(max(Double(v), self.range.lowerBound), self.range.upperBound)) }
    let reply: String
    switch command {
    case .automatic: speed = 0; ruleOn = false; reply = "The fans are back with macOS, and the temperature rule is off."
    case .speed(let v): speed = clamp(v); reply = "Setting the fans to \(speed) RPM."
    case .maximum: speed = Int(range.upperBound); reply = "Fans going to full speed, \(speed) RPM."
    case .rule(let d, let v):
      degrees = d; ruleSpeed = clamp(v); ruleOn = true
      reply = "When the battery reaches \(d) degrees, the fans will run at \(ruleSpeed) RPM."
    default: return "Say a speed, like: set the fans to 4000. Or: when the battery hits 38, run the fans at 4000."
    }
    tick()
    return reply
  }
}
