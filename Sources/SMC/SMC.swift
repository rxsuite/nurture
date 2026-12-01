import Foundation
import IOKit

/// What the app may ask the admin helper to do. Nothing else crosses over.
@objc public protocol FanControl {
  /// 0 hands the fans back to macOS. Anything else is clamped to each fan's own minimum and maximum.
  func set(rpm: Double, reply: @escaping @Sendable (String?) -> Void)
}
public let fanService = "com.ollie.yappi.fan"

/// The Mac's System Management Controller. Reading works for anyone; writing needs root.
public final class SMC {
  private var connection: io_connect_t = 0

  public init?() {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
    guard service != 0 else { return nil }
    defer { IOObjectRelease(service) }
    guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
  }
  deinit { IOServiceClose(connection) }

  // The 80-byte request the controller expects: key 0, size 28, type 32, result 40, command 42, data 48.
  private func call(_ input: [UInt8]) -> [UInt8]? {
    var input = input, output = [UInt8](repeating: 0, count: 80), size = 80
    let ok = IOConnectCallStructMethod(connection, 2, &input, 80, &output, &size)
    return ok == KERN_SUCCESS && output[40] == 0 ? output : nil
  }
  private func request(_ key: String, command: UInt8, size: UInt32 = 0) -> [UInt8] {
    var b = [UInt8](repeating: 0, count: 80)
    let code = key.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    withUnsafeBytes(of: code) { b.replaceSubrange(0..<4, with: $0) }
    withUnsafeBytes(of: size) { b.replaceSubrange(28..<32, with: $0) }
    b[42] = command
    return b
  }
  private func size(_ key: String) -> Int? {
    guard let info = call(request(key, command: 9)) else { return nil }
    let n = Int(info[28])
    return n > 0 && n <= 32 ? n : nil
  }
  private func read(_ key: String) -> [UInt8]? {
    guard let n = size(key), let out = call(request(key, command: 5, size: UInt32(n))) else { return nil }
    return Array(out[48..<48 + n])
  }
  private func write(_ key: String, _ bytes: [UInt8]) -> Bool {
    guard size(key) == bytes.count else { return false }
    var b = request(key, command: 6, size: UInt32(bytes.count))
    b.replaceSubrange(48..<48 + bytes.count, with: bytes)
    return call(b) != nil
  }
  private func float(_ key: String) -> Double? {
    guard let b = read(key), b.count == 4 else { return nil }
    let v = Double(b.withUnsafeBytes { $0.loadUnaligned(as: Float.self) })
    return v.isFinite && v >= 0 && v < 20000 ? v : nil
  }

  public struct Fan { public let speed, minimum, maximum: Double }

  public var fans: [Fan] {
    let count = Int(read("FNum")?.first ?? 0)
    return (0..<min(count, 8)).compactMap { i in
      guard let speed = float("F\(i)Ac"), let low = float("F\(i)Mn"), let high = float("F\(i)Mx"), low > 0, high > low else { return nil }
      return Fan(speed: speed, minimum: low, maximum: high)
    }
  }

  /// Root only. Returns false if any fan refused.
  public func force(rpm: Double) -> Bool {
    let all = fans
    return !all.isEmpty && all.enumerated().allSatisfy { i, fan in
      let target = Float(min(max(rpm, fan.minimum), fan.maximum))
      return write("F\(i)Md", [1]) && write("F\(i)Tg", withUnsafeBytes(of: target) { Array($0) })
    }
  }
  /// Root only. Hands every fan back to macOS.
  public func automatic() {
    for i in 0..<min(Int(read("FNum")?.first ?? 0), 8) { _ = write("F\(i)Md", [0]) }
  }
}
