import SwiftUI

/// The notch's Home page: which widgets it shows, in what order.
enum Widget: String, CaseIterable, Identifiable {
  case music, battery, controls, today, vitals, fans
  var id: String { rawValue }
  var name: String {
    switch self {
    case .music: "Now playing"
    case .battery: "Battery"
    case .controls: "Controls"
    case .today: "Today"
    case .vitals: "Memory & heat"
    case .fans: "Fans"
    }
  }
  /// A row holds four units.
  var units: Int { self == .today ? 4 : self == .music ? 2 : 1 }
}

enum Board {
  static let standard = "music,battery,controls,today"

  static func list(_ saved: String) -> [Widget] {
    var seen = Set<Widget>()
    return saved.split(separator: ",").compactMap { Widget(rawValue: String($0)) }.filter { seen.insert($0).inserted }
  }
  /// Adds or moves `widget` so it sits where `target` is. No target means the end.
  static func place(_ widget: Widget, at target: Widget?, in list: [Widget]) -> [Widget] {
    if widget == target { return list }
    let index = target.flatMap { list.firstIndex(of: $0) }
    var out = list.filter { $0 != widget }
    out.insert(widget, at: min(index ?? out.count, out.count))
    return out
  }
  static func rows(_ list: [Widget]) -> [[Widget]] {
    list.reduce(into: [[Widget]]()) { rows, w in
      if let last = rows.last, last.reduce(0, { $0 + $1.units }) + w.units <= 4 { rows[rows.count - 1].append(w) }
      else { rows.append([w]) }
    }
  }
}

/// Click and hold a widget to arrange: drag to move, − to remove, drag or click one from the tray to add.
struct WidgetBoard<Tile: View>: View {
  @Binding var saved: String
  @Binding var editing: Bool
  @ViewBuilder let tile: (Widget) -> Tile
  @State private var frames: [Widget: CGRect] = [:]
  @State private var dragging: Widget?
  @State private var offset = CGSize.zero

  private var list: [Widget] { Board.list(saved) }
  private func save(_ list: [Widget]) { saved = list.map(\.rawValue).joined(separator: ",") }

  var body: some View {
    VStack(spacing: 8) {
      ForEach(Board.rows(list), id: \.first) { row in
        HStack(spacing: 8) { ForEach(row) { cell($0) } }
          .frame(height: row == [.today] ? 84 : 96)
          .zIndex(row.contains { $0 == dragging } ? 1 : 0)
      }
      if list.isEmpty && !editing {
        Button("Add widgets") { editing = true }
      }
      if editing { tray }
    }
    .coordinateSpace(.named("board"))
  }

  private func cell(_ w: Widget) -> some View {
    tile(w)
      // While arranging, the widget's own buttons are covered so they can't fire by accident.
      .overlay {
        if editing {
          RoundedRectangle(cornerRadius: 18).fill(.white.opacity(0.04))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4])))
            .contentShape(Rectangle())
            .gesture(drag(w))
        }
      }
      .overlay(alignment: .topLeading) {
        if editing {
          Button { save(list.filter { $0 != w }) } label: {
            Image(systemName: "minus.circle.fill").font(.system(size: 15)).foregroundStyle(.white, .red)
          }
          .buttonStyle(.plain).accessibilityLabel("Remove \(w.name)")
        }
      }
      .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("board")) }) { frames[w] = $0 }
      // Offsets move only the picture, so the window never resizes in the middle of a drag.
      .offset(dragging == w ? offset : .zero)
      .zIndex(dragging == w ? 1 : 0)
      .simultaneousGesture(LongPressGesture(minimumDuration: 0.6).onEnded { _ in editing = true })
  }

  private func drag(_ w: Widget) -> some Gesture {
    DragGesture(minimumDistance: 3, coordinateSpace: .named("board"))
      .onChanged { dragging = w; offset = $0.translation }
      .onEnded { value in
        if let target = list.first(where: { $0 != w && frames[$0]?.contains(value.location) == true }) {
          save(Board.place(w, at: target, in: list))
        }
        dragging = nil
        offset = .zero
      }
  }

  private var tray: some View {
    VStack(spacing: 6) {
      HStack(spacing: 6) {
        ForEach(Widget.allCases.filter { !list.contains($0) }) { w in
          Text("+ \(w.name)").font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(.white.opacity(0.16), in: Capsule())
            .offset(dragging == w ? offset : .zero)
            .gesture(
              DragGesture(minimumDistance: 0, coordinateSpace: .named("board"))
                .onChanged { dragging = w; offset = $0.translation }
                .onEnded { value in
                  // Dropped on a widget it goes there; a click or a drop anywhere else adds it at the end.
                  let target = list.first { frames[$0]?.contains(value.location) == true }
                  save(Board.place(w, at: target, in: list))
                  dragging = nil
                  offset = .zero
                })
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { save(Board.place(w, at: nil, in: list)) }
        }
      }
      HStack {
        Text(list.count == Widget.allCases.count ? "Drag to move, − to remove." : "Drag one up, or click it.").foregroundStyle(.secondary)
        Spacer()
        Button("Done") { editing = false }
      }
    }
    .zIndex(dragging.map { !list.contains($0) } == true ? 2 : 0)
  }
}
