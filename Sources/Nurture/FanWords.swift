import Foundation

/// Turns a spoken fan request into one fixed command. No model is involved.
enum FanCommand: Equatable {
  case automatic
  case speed(Int)
  case maximum
  case rule(degrees: Int, rpm: Int)
  case status
  case unclear

  static func parse(_ request: String) -> FanCommand? {
    var s = request.lowercased()
    s = s.replacingOccurrences(of: #"(?<=\d),(?=\d{3})"#, with: "", options: .regularExpression)
    s = s.replacingOccurrences(of: #"(?<=\d)\s?k\b"#, with: "000", options: .regularExpression)
    let words = Set(s.split { !$0.isLetter }.map(String.init))
    guard !words.isDisjoint(with: ["fan", "fans"]),
          words.isDisjoint(with: ["email", "mail", "message", "send", "calendar", "event", "meeting", "remind"]) else { return nil }
    let numbers = s.split { !$0.isNumber }.compactMap { Int($0) }
    let rpm = numbers.first { $0 >= 1000 && $0 <= 10000 }
    if !words.isDisjoint(with: ["when", "whenever", "if", "once", "hits", "reaches"]) {
      guard let degrees = numbers.first(where: { $0 >= 25 && $0 <= 55 }), let rpm else { return .unclear }
      return .rule(degrees: degrees, rpm: rpm)
    }
    if let rpm { return .speed(rpm) }
    if !words.isDisjoint(with: ["auto", "automatic", "normal", "off", "reset", "default", "stop"]) { return .automatic }
    if !words.isDisjoint(with: ["max", "maximum", "full"]) { return .maximum }
    return .status
  }
}
