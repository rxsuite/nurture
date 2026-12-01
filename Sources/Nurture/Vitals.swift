import SwiftUI
import Combine

/// This Mac's memory use and battery temperature, for the notch.
@MainActor final class Vitals: ObservableObject {
  static let shared = Vitals()
  @Published var ram: Double?
  @Published var battery: Double?

  func read() {
    ram = Self.memory()
    battery = Self.batteryCelsius()
  }

  /// The warmest of the battery gauge's own sensors. macOS 27 no longer publishes this officially, so it comes
  /// from an undocumented sensor service; if an update removes it, the circle shows a dash.
  static func batteryCelsius() -> Double? { Sensors.battery() }

  /// Counted the way Activity Monitor does: app memory, wired and compressed.
  private static func memory() -> Double? {
    var s = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutableBytes(of: &s) {
      host_statistics64(mach_host_self(), HOST_VM_INFO64, $0.baseAddress!.assumingMemoryBound(to: integer_t.self), &count)
    }
    guard result == KERN_SUCCESS else { return nil }
    let pages = Double(s.internal_page_count) - Double(s.purgeable_count) + Double(s.wire_count) + Double(s.compressor_page_count)
    return pages * Double(getpagesize()) / Double(ProcessInfo.processInfo.physicalMemory) * 100
  }
}

private enum Sensors {
  private typealias Create = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
  private typealias Match = @convention(c) (AnyObject, CFDictionary) -> Int32
  private typealias Services = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
  private typealias Event = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
  private typealias Value = @convention(c) (AnyObject, Int32) -> Double
  private typealias Name = @convention(c) (AnyObject, CFString) -> Unmanaged<AnyObject>?

  private static func symbol<T>(_ name: String, _: T.Type) -> T? {
    dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: T.self) }
  }

  private static var client: AnyObject?
  private static let gauges: [AnyObject] = {
    guard let create = symbol("IOHIDEventSystemClientCreate", Create.self),
          let match = symbol("IOHIDEventSystemClientSetMatching", Match.self),
          let copy = symbol("IOHIDEventSystemClientCopyServices", Services.self),
          let name = symbol("IOHIDServiceClientCopyProperty", Name.self),
          let made = create(kCFAllocatorDefault)?.takeRetainedValue() else { return [] }
    client = made
    _ = match(made, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
    let all = copy(made)?.takeRetainedValue() as [AnyObject]? ?? []
    return all.filter { (name($0, "Product" as CFString)?.takeRetainedValue() as? String)?.contains("gas gauge battery") == true }
  }()

  static func battery() -> Double? {
    guard let event = symbol("IOHIDServiceClientCopyEvent", Event.self),
          let value = symbol("IOHIDEventGetFloatValue", Value.self) else { return nil }
    return gauges.compactMap { s in event(s, 15, 0, 0).map { value($0.takeRetainedValue(), 15 << 16) } }
      .filter { $0 > 0 && $0 < 100 }.max()
  }
}

/// Two circles for the notch. Red for memory from 80%, and for the battery from 40°C.
struct VitalsRow: View {
  let size: CGFloat
  static func width(_ size: CGFloat) -> CGFloat { 2 * size + 5 }
  @ObservedObject private var vitals = Vitals.shared
  private let tick = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

  var body: some View {
    HStack(spacing: 5) {
      circle("RAM", vitals.ram, "%", full: 100, red: 80, spoken: "percent of memory used")
      circle("BATT", vitals.battery, "°", full: 60, red: 40, spoken: "degrees Celsius")
    }
    .onAppear { vitals.read() }
    .onReceive(tick) { _ in vitals.read() }
  }

  private func circle(_ name: String, _ value: Double?, _ unit: String, full: Double, red: Double, spoken: String) -> some View {
    let amount = min(max((value ?? 0) / full, 0), 1)
    let colour: Color = (value ?? 0) >= red ? .red : .green
    let text = value.map { "\(Int($0.rounded()))\(unit)" } ?? "–"
    return ZStack {
      Circle().stroke(.white.opacity(0.18), lineWidth: 2.5)
      Circle().trim(from: 0, to: amount).stroke(colour, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
      VStack(spacing: -1) {
        Text(text).font(.system(size: size * 0.31, weight: .bold).monospacedDigit())
        Text(name).font(.system(size: size * 0.19, weight: .semibold)).foregroundStyle(.white.opacity(0.65))
      }
    }
    .padding(1.25)
    .frame(width: size, height: size)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(name == "BATT" ? "Battery temperature" : "Memory"): \(value.map { "\(Int($0.rounded())) \(spoken)" } ?? "not available")")
  }
}
