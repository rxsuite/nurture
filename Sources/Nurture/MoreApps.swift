import AppKit

/// Runs a company's own command-line tool with fixed arguments (never through a shell).
/// The tool keeps the sign-in; Nurture asks it for data only when needed.
enum Tool {
  /// The copies shipped inside the app (release builds) come first.
  static let bundled = (Bundle.main.resourcePath ?? "") + "/tools/bin"
  static let searchPath = bundled + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"

  static func path(_ name: String) -> String? {
    [bundled + "/", "/opt/homebrew/bin/", "/usr/local/bin/", FileManager.default.homeDirectoryForCurrentUser.path + "/.local/bin/"]
      .map { $0 + name }.first(where: FileManager.default.isExecutableFile(atPath:))
  }

  /// `heard` gets the output so far, for tools that print a sign-in link or code.
  static func run(_ name: String, _ arguments: [String], input: String = "", timeout: Double = 40,
                  heard: (@Sendable (String) -> Void)? = nil) async throws -> String {
    guard let binary = path(name) else { throw AppError("The \(name) tool isn't installed.") }
    return try await Task.detached {
      let p = Process(), out = Pipe(), stdin = Pipe()
      p.executableURL = URL(fileURLWithPath: binary)
      p.arguments = arguments
      p.currentDirectoryURL = FileManager.default.temporaryDirectory
      var env = ProcessInfo.processInfo.environment
      env["PATH"] = searchPath
      p.environment = env
      p.standardOutput = out
      p.standardError = heard == nil ? FileHandle.nullDevice : out
      p.standardInput = stdin
      try p.run()
      stdin.fileHandleForWriting.write(Foundation.Data(input.utf8))
      try stdin.fileHandleForWriting.close()
      let stop = DispatchWorkItem { p.terminate() }
      DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
      var data = Foundation.Data()
      while case let chunk = out.fileHandleForReading.availableData, !chunk.isEmpty {
        data.append(chunk)
        heard?(String(decoding: data, as: UTF8.self))
      }
      p.waitUntilExit(); stop.cancel()
      guard p.terminationStatus == 0 else { throw AppError("\(name) didn't answer. Sign in again.") }
      return String(decoding: data, as: UTF8.self)
    }.value
  }

  /// Skips any banner printed before the JSON.
  static func json(_ text: String) -> Any? {
    guard let start = text.firstIndex(where: { $0 == "{" || $0 == "[" }) else { return nil }
    return try? JSONSerialization.jsonObject(with: Foundation.Data(text[start...].utf8))
  }
}

/// Cloudflare, signed in through Wrangler. Nurture only lists things.
enum Cloudflare {
  static var connected: Bool { UserDefaults.standard.bool(forKey: "cloudflareConnected") }

  static func login() async throws {
    if (try? await summary(checkOnly: true)) == nil { _ = try await Tool.run("wrangler", ["login"], timeout: 180) }
    _ = try await summary(checkOnly: true)
    UserDefaults.standard.set(true, forKey: "cloudflareConnected")
  }

  static func summary(checkOnly: Bool = false) async throws -> [String] {
    guard checkOnly || connected else { throw AppError("Connect Cloudflare on the Apps page.") }
    let auth = Tool.json(try await Tool.run("wrangler", ["auth", "token", "--json"])) as? [String: Any]
    guard let token = auth?["token"] as? String else { throw AppError("Sign in to Cloudflare again.") }
    func list(_ path: String) async throws -> [[String: Any]] {
      (try await Apps.call("https://api.cloudflare.com/client/v4" + path, token: token) as? [String: Any])?["result"] as? [[String: Any]] ?? []
    }
    var out: [String] = []
    for account in try await list("/accounts").prefix(3) {
      guard let id = account["id"] as? String, id.allSatisfy(\.isHexDigit) else { continue }
      let workers = try await list("/accounts/\(id)/workers/scripts").compactMap { $0["id"] as? String }
      let pages = ((try? await list("/accounts/\(id)/pages/projects")) ?? []).compactMap { $0["name"] as? String }
      out.append("\(workers.count) Worker\(workers.count == 1 ? "" : "s"): \(workers.prefix(5).joined(separator: ", "))")
      out.append("\(pages.count) Pages site\(pages.count == 1 ? "" : "s"): \(pages.prefix(5).joined(separator: ", "))")
    }
    return out
  }
}

/// Stripe, signed in through the Stripe tool. Read only: balance and recent payments. Nurture never moves money.
enum Stripe {
  static var connected: Bool { UserDefaults.standard.bool(forKey: "stripeConnected") }

  /// Run from an app, `stripe login` prints a link and exits; a second command waits for your approval.
  static func login(code: @escaping @Sendable (String) -> Void) async throws {
    if (try? await check()) == nil {
      let first = Tool.json(try await Tool.run("stripe", ["login", "--non-interactive"])) as? [String: Any]
      // Only Stripe's own addresses are opened or polled.
      func stripeURL(_ text: String?) -> URL? {
        guard let m = text?.firstMatch(of: #/https://[A-Za-z0-9\-._~:/?=&%]+/#), let u = URL(string: String(m.output)),
              let host = u.host, host == "stripe.com" || host.hasSuffix(".stripe.com") else { return nil }
        return u
      }
      guard let page = stripeURL(first?["browser_url"] as? String), let poll = stripeURL(first?["next_step"] as? String)
      else { throw AppError("Stripe didn't give a sign-in link.") }
      code(first?["verification_code"] as? String ?? "shown by Stripe")
      _ = await MainActor.run { NSWorkspace.shared.open(page) }
      _ = try await Tool.run("stripe", ["login", "--complete", poll.absoluteString], timeout: 300)
      try await check()
    }
    UserDefaults.standard.set(true, forKey: "stripeConnected")
  }

  /// Succeeds only with a working sign-in.
  private static func check() async throws {
    let balance = Tool.json(try await Tool.run("stripe", ["balance", "retrieve", "--live"])) as? [String: Any]
    guard balance?["object"] as? String == "balance" else { throw AppError("Stripe sign-in didn't finish.") }
  }

  private static func money(_ amount: Int, _ currency: String) -> String {
    (Double(amount) / 100).formatted(.currency(code: currency.uppercased()))
  }

  static func summary() async throws -> [String] {
    guard connected else { throw AppError("Connect Stripe on the Apps page.") }
    let balance = Tool.json(try await Tool.run("stripe", ["balance", "retrieve", "--live"])) as? [String: Any]
    let charges = Tool.json(try await Tool.run("stripe", ["charges", "list", "--limit", "5", "--live"])) as? [String: Any]
    guard let balance, let charges else { throw AppError("Stripe didn't answer.") }
    let midnight = Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)
    let today = Tool.json(try await Tool.run("stripe", ["charges", "list", "--limit", "100", "-d", "created[gte]=\(midnight)", "--live"])) as? [String: Any]
    var revenue: [String: Int] = [:]
    for c in today?["data"] as? [[String: Any]] ?? [] where c["status"] as? String == "succeeded" {
      revenue[c["currency"] as? String ?? "gbp", default: 0] += (c["amount"] as? Int ?? 0) - (c["amount_refunded"] as? Int ?? 0)
    }
    let more = today?["has_more"] as? Bool == true ? "at least " : ""
    var out = revenue.isEmpty ? ["No payments today"] : revenue.map { "Today: \(more)\(money($0.value, $0.key))" }
    for key in ["available", "pending"] {
      for b in balance[key] as? [[String: Any]] ?? [] {
        out.append("\(key.capitalized): \(money(b["amount"] as? Int ?? 0, b["currency"] as? String ?? "gbp"))")
      }
    }
    for c in charges["data"] as? [[String: Any]] ?? [] {
      out.append("Payment \(money(c["amount"] as? Int ?? 0, c["currency"] as? String ?? "gbp")), \(c["status"] as? String ?? "")")
    }
    return out
  }
}

/// GitHub, read only, through the `gh` tool you're already signed in to.
enum GitHub {
  static var connected: Bool { UserDefaults.standard.bool(forKey: "githubConnected") }

  private static func prs(_ arguments: [String]) async throws -> [[String: Any]] {
    let out = try await Tool.run("gh", ["search", "prs", "--author", "@me", "--limit", "50", "--json", "title,repository"] + arguments)
    guard let list = Tool.json(out) as? [[String: Any]] else { throw AppError("GitHub didn't answer.") }
    return list
  }

  static func connect() async throws {
    _ = try await prs(["--state", "open"])
    UserDefaults.standard.set(true, forKey: "githubConnected")
  }

  static func summary() async throws -> [String] {
    guard connected else { throw AppError("Connect GitHub on the Apps page.") }
    let week = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-7 * 86400)).prefix(10)
    let open = try await prs(["--state", "open"])
    let merged = try await prs(["--merged-at", ">=\(week)"])
    return ["\(open.count) open pull requests, \(merged.count) merged in 7 days"] + open.prefix(5).map {
      "\(($0["repository"] as? [String: Any])?["name"] as? String ?? ""): \($0["title"] as? String ?? "")"
    }
  }
}

/// Stories mentioning your chosen word. Only that word is sent, to Hacker News' public search.
enum HackerNews {
  static var word: String { (UserDefaults.standard.string(forKey: "hnWord") ?? "").trimmingCharacters(in: .whitespaces) }

  static func summary() async throws -> [String] {
    guard !word.isEmpty else { throw AppError("Set a Hacker News word on the Apps page.") }
    var c = URLComponents(string: "https://hn.algolia.com/api/v1/search_by_date")!
    let since = Int(Date().addingTimeInterval(-7 * 86400).timeIntervalSince1970)
    c.queryItems = [.init(name: "query", value: word), .init(name: "tags", value: "story"), .init(name: "numericFilters", value: "created_at_i>\(since)")]
    let r = try await Apps.call(c.url!.absoluteString, token: nil) as? [String: Any]
    let titles = (r?["hits"] as? [[String: Any]] ?? []).compactMap { $0["title"] as? String }
    return ["\(r?["nbHits"] as? Int ?? titles.count) stories about “\(word)” this week"] + titles.prefix(3)
  }
}
