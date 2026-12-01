import Foundation

struct PlanItem { let text: String; var status: String }

/// What a Claude Code session last said, read from its own log. All of it is shown as plain text, never run.
struct SessionInfo {
  var title = "", headline = "", detail = "", recap = "", model = "", look = ""
  var next: [String] = []
  var plan: [PlanItem] = []
  var tokens = 0
  var forYou = false

  var planDone: Int { plan.filter { $0.status == "completed" }.count }

  /// Only `.jsonl` files inside ~/.claude/projects are ever opened.
  static func read(_ path: String) -> SessionInfo? {
    let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
    let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects").resolvingSymlinksInPath().path + "/"
    guard url.path.hasPrefix(root), url.pathExtension == "jsonl", let file = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? file.close() }
    let size = (try? file.seekToEnd()) ?? 0
    try? file.seek(toOffset: size > 3_000_000 ? size - 3_000_000 : 0)
    guard let data = try? file.readToEnd() else { return nil }

    var info = SessionInfo(), last = ""
    for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
      guard let d = try? JSONSerialization.jsonObject(with: Foundation.Data(line.utf8)) as? [String: Any], d["isSidechain"] as? Bool != true else { continue }
      switch d["type"] as? String {
      case "custom-title": info.title = d["customTitle"] as? String ?? info.title
      case "ai-title": if info.title.isEmpty { info.title = d["aiTitle"] as? String ?? "" }
      case "assistant":
        guard let m = d["message"] as? [String: Any] else { continue }
        if let model = m["model"] as? String, model.hasPrefix("claude-") { info.model = pretty(model) }
        if let u = m["usage"] as? [String: Any] {
          info.tokens = ["input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"].reduce(0) { $0 + (u[$1] as? Int ?? 0) }
        }
        for block in m["content"] as? [[String: Any]] ?? [] {
          if block["type"] as? String == "text", let t = block["text"] as? String, !t.isEmpty { last = t }
          if block["type"] as? String == "tool_use", let name = block["name"] as? String, let input = block["input"] as? [String: Any] {
            plan(&info.plan, name, input)
          }
        }
      default: break
      }
    }
    info.parse(String(last.prefix(6000)))
    return info
  }

  private static func pretty(_ model: String) -> String {
    let p = model.dropFirst(7).split(separator: "-")
    guard let family = p.first else { return model }
    return "\(family.capitalized) \(p.dropFirst().prefix { $0.count < 3 }.joined(separator: "."))"
  }

  private static func plan(_ plan: inout [PlanItem], _ name: String, _ input: [String: Any]) {
    func items(_ key: String) -> [PlanItem]? {
      (input[key] as? [[String: Any]])?.map { PlanItem(text: $0["content"] as? String ?? "", status: $0["status"] as? String ?? "pending") }
    }
    if name == "TodoWrite" { plan = items("todos") ?? plan }
    guard name.hasSuffix("update_plan") else { return }
    if let all = items("items") { plan = all; return }
    for n in input["done"] as? [Int] ?? [] where plan.indices.contains(n - 1) { plan[n - 1].status = "completed" }
    if let n = input["start"] as? Int, plan.indices.contains(n - 1) { plan[n - 1].status = "in_progress" }
    if input["advance"] as? Bool == true, let i = plan.firstIndex(where: { $0.status == "in_progress" }) {
      plan[i].status = "completed"
      if let j = plan.firstIndex(where: { $0.status == "pending" }) { plan[j].status = "in_progress" }
    }
  }

  /// Understands "For you:/Why:/Recap:/Next:/Look:" endings; otherwise the first line is the headline.
  mutating func parse(_ text: String) {
    var fields: [String: String] = [:], body: [String] = []
    for raw in text.split(separator: "\n") {
      let line = raw.trimmingCharacters(in: .whitespaces)
      if let key = ["For you", "Why", "Recap", "Next", "Look", "Result"].first(where: { line.hasPrefix($0 + ":") }) {
        let value = line.dropFirst(key.count + 1).trimmingCharacters(in: .whitespaces)
        fields[key] = fields[key].map { $0 + " " + value } ?? value
      } else if !line.isEmpty, !line.hasPrefix("```") {
        body.append(line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: ""))
      }
    }
    let ask = fields["For you"] ?? ""
    forYou = !ask.isEmpty && !ask.lowercased().hasPrefix("nothing")
    headline = forYou ? ask : body.first ?? fields["Result"] ?? ""
    detail = (forYou ? body : Array(body.dropFirst())).joined(separator: " ")
    recap = fields["Recap"] ?? ""
    next = (fields["Next"] ?? "").components(separatedBy: " / ").filter { !$0.isEmpty }
    look = fields["Look"] ?? ""
  }
}
