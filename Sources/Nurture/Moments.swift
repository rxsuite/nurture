import SwiftUI
import IOKit.ps

/// Short notch animations: power plugged in, battery low.
struct Moment: Equatable {
  enum Kind: Equatable { case charging, low }
  let id = UUID()
  let kind: Kind
  var percent = 0
}

/// Checked once a second. Only changes are reported, so launching with the charger in shows nothing.
struct MomentWatcher {
  private var plugged: Bool?

  mutating func check() -> Moment? {
    var result: Moment?
    if let power = Self.power() {
      if plugged == false, power.plugged { result = Moment(kind: .charging, percent: power.percent) }
      if plugged != nil, !power.plugged, power.percent <= 20, !warned { warned = true; result = Moment(kind: .low, percent: power.percent) }
      if power.plugged || power.percent > 20 { warned = false }
      plugged = power.plugged
    }
    return result
  }
  private var warned = false

  static func power() -> (plugged: Bool, percent: Int)? {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
    for source in list {
      guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
            d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
            let now = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
      return (d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue, now * 100 / max)
    }
    return nil
  }

}

/// The notch widens, the picture lands on the left of the camera and the value on the right.
struct MomentView: View {
  let moment: Moment
  let camera: CGSize
  @State private var shown = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var tint: Color { moment.kind == .low ? .red : .green }

  var body: some View {
    let on = shown || reduceMotion
    // The layout size never animates: resizing the window every frame crashes AppKit.
    let wing: CGFloat = 92
    VStack(spacing: 0) {
      HStack(spacing: 0) {
        HStack(spacing: 6) {
          Image(systemName: moment.kind == .low ? "exclamationmark.triangle.fill" : "bolt.fill").font(.system(size: 13)).foregroundStyle(tint)
          Text(moment.kind == .low ? "Low" : "Charging").font(.system(size: 11, weight: .semibold))
        }
        .frame(width: wing)
        Color.clear.frame(width: camera.width)
        HStack(spacing: 6) {
          Text("\(moment.percent)%").font(.system(size: 12, weight: .bold).monospacedDigit()).foregroundStyle(tint)
          ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 3).stroke(.white.opacity(0.5), lineWidth: 1)
            RoundedRectangle(cornerRadius: 2).fill(tint).shadow(color: tint, radius: 4)
              .frame(width: on ? max(CGFloat(moment.percent) / 100 * 22, 2) : 0).padding(2)
          }
          .frame(width: 26, height: 13)
        }
        .frame(width: wing)
      }
      .frame(height: max(camera.height, 30))
    }
    .opacity(on ? 1 : 0)
    .padding(.horizontal, 8)
    .background(NotchShape().fill(.black).scaleEffect(x: on ? 1 : camera.width / (camera.width + 200), anchor: .top))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(moment.kind == .low ? "Low battery" : "Charging"), \(moment.percent) percent")
    .onAppear { withAnimation(.spring(response: 0.55, dampingFraction: 0.7)) { shown = true } }
  }
}
