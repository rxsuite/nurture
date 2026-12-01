import Foundation
import Combine

struct Entry: Codable, Identifiable { var id = UUID(); var date = Date(); var text: String; var app: String; var seconds: Double
  var words: Int { text.split(whereSeparator: \.isWhitespace).count } }

enum Level: String, Codable, CaseIterable { case light = "Light", balanced = "Balanced", strict = "Strict" }
/// Code editors and terminals get your words as said.
func isCode(bundle: String) -> Bool {
  ["com.apple.terminal", "iterm", "vscode", "xcode", "todesktop.230313mzl4w4u92", "warp", "ghostty", "zed", "jetbrains"]
    .contains(where: bundle.lowercased().contains)
}

enum Category: String, Codable, CaseIterable { case personal = "Personal messaging", work = "Work messaging", writing = "Writing and everything else"
  static func of(bundle: String) -> Category {
    let b = bundle.lowercased()
    if isCode(bundle: b) { return .writing }
    if ["mobilesms", "whatsapp", "telegram", "discord", "signal"].contains(where: b.contains) { return .personal }
    if ["mail", "slack", "outlook", "teams"].contains(where: b.contains) { return .work }
    return .writing
  } }

struct Memory: Codable { var about = "", people = "", words = "", links = "", rules = "" }

struct Data_: Codable {
  var history: [Entry] = []
  var memory = Memory()
  var levels: [String: Level] = [Category.personal.rawValue: .light, Category.work.rawValue: .balanced, Category.writing.rawValue: .balanced]
}

@MainActor final class Store: ObservableObject {
  static let shared = Store()
  static let dir: URL = {
    let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Yappi")
    try? FileManager.default.createDirectory(at: u.appendingPathComponent("agents"), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    return u
  }()
  private let file = Store.dir.appendingPathComponent("data.json")
  @Published var data = Data_() { didSet { save() } }
  init() { if let d = try? Foundation.Data(contentsOf: file), let v = try? JSONDecoder().decode(Data_.self, from: d) { data = v } }
  private func save() {
    guard let d = try? JSONEncoder().encode(data) else { return }
    try? d.write(to: file, options: .atomic)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
  }
  func add(_ e: Entry) { data.history.insert(e, at: 0); if data.history.count > 2000 { data.history.removeLast() } }
  func level(_ c: Category) -> Level { data.levels[c.rawValue] ?? .balanced }
  private var entries: [String] {
    (data.memory.words + "," + data.memory.people).split(whereSeparator: { ",\n".contains($0) })
      .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
  }
  /// Spellings to listen for: for "heard = written" lines, the written form.
  var vocabulary: [String] { entries.map { $0.components(separatedBy: "=").last!.trimmingCharacters(in: .whitespaces) } }

  /// Applies your "heard = written" lines to dictated text, whole words only, ignoring case.
  func corrected(_ text: String) -> String {
    entries.reduce(text) { out, entry in
      let parts = entry.components(separatedBy: "=").map { $0.trimmingCharacters(in: .whitespaces) }
      guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return out }
      return out.replacingOccurrences(of: "(?<![\\p{L}\\p{N}])\(NSRegularExpression.escapedPattern(for: parts[0]))(?![\\p{L}\\p{N}])",
        with: NSRegularExpression.escapedTemplate(for: parts[1]), options: [.regularExpression, .caseInsensitive])
    }
  }
}

extension Store {
  nonisolated static var dirNonisolated: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Yappi")
  }
}

enum Pref {
  static var d: UserDefaults { .standard }
  static func bool(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) == nil ? def : d.bool(forKey: k) }
  static var language: String { d.string(forKey: "language") ?? "en-GB" }
  static var mic: String { d.string(forKey: "mic") ?? "" }
}
