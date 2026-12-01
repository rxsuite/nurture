// The admin helper. It only sets fan speeds, only for the Nurture app signed by the same team,
// and hands the fans back to macOS if the app goes quiet, disconnects, or the Mac runs hot.
import Foundation
import Security
import SMC

final class Helper: NSObject, NSXPCListenerDelegate, FanControl, @unchecked Sendable {
  private let queue = DispatchQueue(label: "fan")
  private let smc = SMC()
  private var forced = false
  private var heard = Date.distantPast
  private var timer: DispatchSourceTimer?

  func start() {
    queue.sync { smc?.automatic() }
    let t = DispatchSource.makeTimerSource(queue: queue)
    t.schedule(deadline: .now() + 2, repeating: 2)
    t.setEventHandler { [self] in
      if forced, Date().timeIntervalSince(heard) > 10 || hot { release() }
    }
    t.resume()
    timer = t
  }
  private var hot: Bool { [.serious, .critical].contains(ProcessInfo.processInfo.thermalState) }
  private func release() { smc?.automatic(); forced = false }
  func releaseNow() { queue.sync { release() } }

  func set(rpm: Double, reply: @escaping @Sendable (String?) -> Void) {
    queue.async { [self] in
      guard rpm.isFinite, rpm > 0 else { release(); return reply(nil) }
      guard !hot else { release(); return reply("The Mac is running hot, so macOS has the fans.") }
      heard = Date()
      forced = true
      if smc?.force(rpm: rpm) == true { return reply(nil) }
      release()
      reply("The fans didn't accept that.")
    }
  }

  private static var team: String? {
    var code: SecCode?, still: SecStaticCode?, info: CFDictionary?
    guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
          SecCodeCopyStaticCode(code, [], &still) == errSecSuccess, let still,
          SecCodeCopySigningInformation(still, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
    else { return nil }
    return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
  }

  func listener(_ listener: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
    guard let team = Self.team, team.allSatisfy({ $0.isLetter || $0.isNumber }) else { return false }
    c.setCodeSigningRequirement("identifier \"com.ollie.yappi\" and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\"")
    c.exportedInterface = NSXPCInterface(with: FanControl.self)
    c.exportedObject = self
    c.invalidationHandler = { [weak self] in self?.releaseNow() }
    c.resume()
    return true
  }
}

let helper = Helper()
helper.start()
let signals = [SIGTERM, SIGINT].map { number in
  signal(number, SIG_IGN)
  let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
  source.setEventHandler { helper.releaseNow(); exit(0) }
  source.resume()
  return source
}
let listener = NSXPCListener(machServiceName: fanService)
listener.delegate = helper
listener.resume()
dispatchMain()
