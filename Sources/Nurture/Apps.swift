import AppKit
import CryptoKit
import EventKit
import Network
import Security

/// Tokens live only in the macOS Keychain, never in files or the project.
enum Keychain {
  private static func query(_ key: String) -> [String: Any] {
    [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.ollie.yappi", kSecAttrAccount as String: key]
  }
  static func get(_ key: String) -> String? {
    var q = query(key); q[kSecReturnData as String] = true
    var out: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Foundation.Data else { return nil }
    return String(data: d, encoding: .utf8)
  }
  static func set(_ key: String, _ value: String?) {
    SecItemDelete(query(key) as CFDictionary)
    guard let value, !value.isEmpty else { return }
    var q = query(key); q[kSecValueData as String] = Foundation.Data(value.utf8)
    SecItemAdd(q as CFDictionary, nil)
  }
}

struct AppError: LocalizedError { let errorDescription: String?; init(_ s: String) { errorDescription = s } }

enum Apps {
  struct Card: Identifiable { var id: String { name }; let name: String; let detail: String }

  static var vercel: Bool { UserDefaults.standard.bool(forKey: "vercelConnected") }
  static var supabase: Bool { Keychain.get("supabase.refresh") != nil }
  static var mail: Bool { UserDefaults.standard.bool(forKey: "mailConnected") }

  /// HTTPS only, to fixed hosts built in this file.
  static func call(_ url: String, token: String?, method: String = "GET", json: [String: Any]? = nil, form: [String: String]? = nil) async throws -> Any {
    guard let u = URL(string: url), u.scheme == "https" else { throw AppError("Bad address") }
    var r = URLRequest(url: u, timeoutInterval: 20)
    r.httpMethod = method
    if let token { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
    if let json { r.httpBody = try JSONSerialization.data(withJSONObject: json); r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
    if let form {
      var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn: "-._~")
      r.httpBody = Foundation.Data(form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }.joined(separator: "&").utf8)
      r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    }
    let (data, response) = try await URLSession.shared.data(for: r)
    let code = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard (200..<300).contains(code) else {
      // The service's own reason, when it gives one, so a refusal can be understood.
      let reason = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["message"] as? String
      throw AppError("\(u.host ?? "Service") refused the request (\(code))" + (reason.map { ": \(String($0.prefix(120)))" } ?? "."))
    }
    return try JSONSerialization.jsonObject(with: data)
  }

  // MARK: Vercel, through its own command-line tool, which keeps the sign-in. Nurture never sees it.

  static func deployments() async throws -> [[String: Any]] {
    guard vercel else { throw AppError("Connect Vercel on the Apps page.") }
    return try await VercelCLI.api("/v6/deployments?limit=10")["deployments"] as? [[String: Any]] ?? []
  }

  static func redeploy(_ project: String) async throws -> String {
    let all = try await deployments()
    guard !project.isEmpty, let d = all.first(where: { ($0["name"] as? String)?.localizedCaseInsensitiveContains(project) == true }),
          let name = d["name"] as? String, let id = d["uid"] as? String else { throw AppError("No recent Vercel project matches “\(project)”.") }
    var body: [String: Any] = ["name": name, "deploymentId": id]
    if let target = d["target"] as? String { body["target"] = target }
    _ = try await VercelCLI.api("/v13/deployments", post: body)
    return "Redeploying \(name)."
  }

  // MARK: Supabase (read only)

  static func projects() async throws -> [String] {
    let t = try await Supabase.token()
    let list = try await call("https://api.supabase.com/v1/projects", token: t) as? [[String: Any]] ?? []
    return list.map { "\($0["name"] as? String ?? "Project"): \(($0["status"] as? String ?? "unknown").replacingOccurrences(of: "_", with: " ").lowercased())" }
  }

  // MARK: Gmail and Outlook, through Apple Mail. You sign in to the account in System Settings.

  static func emails(_ search: String, unreadOnly: Bool) async throws -> [String] {
    guard mail else { throw AppError("Connect Gmail or Outlook on the Apps page.") }
    let out = try await MailApp.run("""
      on run argv
        set q to item 1 of argv
        set out to ""
        tell application "Mail"
          if item 2 of argv is "unread" then
            set found to (messages of inbox whose read status is false)
          else
            set found to (messages of inbox whose subject contains q or sender contains q)
          end if
          set n to count of found
          if n > 6 then set n to 6
          repeat with i from 1 to n
            set m to item i of found
            set out to out & (sender of m) & " | " & (subject of m) & linefeed
          end repeat
        end tell
        return out
      end run
      """, [search, unreadOnly ? "unread" : "search"])
    return out.split(separator: "\n").map(String.init)
  }

  static func send(to: String, subject: String, body: String) async throws -> String {
    guard mail else { throw AppError("Connect Gmail or Outlook on the Apps page.") }
    // The text is passed as arguments, never written into the script itself.
    _ = try await MailApp.run("""
      on run argv
        tell application "Mail"
          set m to make new outgoing message with properties {subject:item 2 of argv, content:item 3 of argv, visible:false}
          tell m to make new to recipient at end of to recipients with properties {address:item 1 of argv}
          send m
        end tell
      end run
      """, [to, subject, body])
    return "Sent to \(to).\nSubject: \(subject)\n\n\(body)"
  }

  // MARK: Calendar. Google and Outlook calendars appear here once the account is added.

  private static func store() async throws -> EKEventStore {
    if EKEventStore.authorizationStatus(for: .event) != .fullAccess {
      guard try await EKEventStore().requestFullAccessToEvents() else { throw AppError("Allow Nurture to use Calendar in System Settings.") }
    }
    return EKEventStore()
  }

  static func events() async throws -> [String] {
    let store = try await store()
    let end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date()))!
    return store.events(matching: store.predicateForEvents(withStart: Date(), end: end, calendars: nil))
      .sorted { $0.startDate < $1.startDate }
      .map { "\($0.isAllDay ? "All day" : $0.startDate.formatted(date: .omitted, time: .shortened)) \($0.title ?? "Event")" }
  }

  static func addEvent(title: String, start: Date, minutes: Int) async throws -> String {
    let store = try await store()
    let event = EKEvent(eventStore: store)
    event.title = title
    event.startDate = start
    event.endDate = start.addingTimeInterval(Double(minutes * 60))
    event.calendar = store.defaultCalendarForNewEvents
    try store.save(event, span: .thisEvent)
    return "Added “\(title)” on \(start.formatted(date: .abbreviated, time: .shortened)), \(minutes) min."
  }

  // MARK: Cards for the notch

  /// All services at once, each given 7 seconds, so one slow service can't hold up the rest.
  @MainActor static func cards() async -> [Card] {
    var jobs: [(String, () async throws -> String)] = []
    if mail { jobs.append(("Mail", { let e = try await emails("", unreadOnly: true); return e.isEmpty ? "Nothing unread" : "\(e.count == 6 ? "6+" : "\(e.count)") unread" })) }
    if EKEventStore.authorizationStatus(for: .event) == .fullAccess { jobs.append(("Calendar", { try await events().first ?? "Nothing else today" })) }
    if vercel {
      jobs.append(("Vercel", {
        let d = try await deployments()
        let failed = d.filter { $0["state"] as? String == "ERROR" }.compactMap { $0["name"] as? String }
        return failed.isEmpty ? "\(d.count) recent deploys, none failed" : "Failed: \(Set(failed).sorted().joined(separator: ", "))"
      }))
    }
    if Cloudflare.connected { jobs.append(("Cloudflare", { try await Cloudflare.summary().joined(separator: "\n") })) }
    if Stripe.connected { jobs.append(("Stripe", { try await Stripe.summary().prefix(3).joined(separator: "\n") })) }
    if GitHub.connected { jobs.append(("GitHub", { try await GitHub.summary().prefix(3).joined(separator: "\n") })) }
    if !HackerNews.word.isEmpty { jobs.append(("Hacker News", { try await HackerNews.summary().prefix(2).joined(separator: "\n") })) }
    if supabase { jobs.append(("Supabase", { try await projects().prefix(3).joined(separator: "\n") })) }
    let tasks = jobs.map { job in Task { await limited(job.0, job.1) } }
    var out: [Card] = []
    for task in tasks { out.append(await task.value) }
    return out
  }

  @MainActor private static func limited(_ name: String, _ work: @escaping () async throws -> String) async -> Card {
    await withCheckedContinuation { done in
      var finished = false
      func finish(_ detail: String) { if !finished { finished = true; done.resume(returning: Card(name: name, detail: detail)) } }
      Task { @MainActor in
        do { finish(try await work()) } catch { finish(error.localizedDescription) }
      }
      Task { @MainActor in
        try? await Task.sleep(for: .seconds(7))
        finish("\(name) didn't answer in time.")
      }
    }
  }
}

/// Sign-in happens in the browser with PKCE; the reply comes back to this Mac only (127.0.0.1).
enum OAuth {
  static func base64url(_ d: Foundation.Data) -> String {
    d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
  }
  private static func random() -> String {
    var bytes = [UInt8](repeating: 0, count: 32)
    precondition(SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess)
    return base64url(Foundation.Data(bytes))
  }

  static func authorize(port fixed: UInt16?, page: @escaping (_ redirect: String, _ state: String, _ challenge: String) -> URL)
    async throws -> (code: String, verifier: String, redirect: String) {
    let verifier = random(), state = random()
    let challenge = base64url(Foundation.Data(SHA256.hash(data: Foundation.Data(verifier.utf8))))
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: fixed.flatMap { NWEndpoint.Port(rawValue: $0) } ?? .any)
    let listener = try NWListener(using: parameters)
    defer { listener.cancel() }
    var redirect = ""

    let code: String = try await withCheckedThrowingContinuation { done in
      var finished = false
      let queue = DispatchQueue(label: "oauth")
      func finish(_ result: Result<String, Error>) { if !finished { finished = true; done.resume(with: result) } }
      listener.newConnectionHandler = { connection in
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
          let line = String(decoding: data ?? .init(), as: UTF8.self).components(separatedBy: "\r\n").first ?? ""
          let path = line.split(separator: " ").dropFirst().first.map(String.init) ?? ""
          let items = URLComponents(string: "http://127.0.0.1" + path)?.queryItems ?? []
          func item(_ n: String) -> String? { items.first { $0.name == n }?.value }
          let ok = item("state") == state && item("code") != nil
          let reply = "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nConnection: close\r\n\r\n" + (ok ? "Connected. You can close this tab." : "Not connected.")
          connection.send(content: Foundation.Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
          if ok { finish(.success(item("code")!)) }
        }
      }
      listener.stateUpdateHandler = { s in
        if case .ready = s, let port = listener.port {
          redirect = "http://127.0.0.1:\(port.rawValue)/callback"
          let url = page(redirect, state, challenge)
          DispatchQueue.main.async { NSWorkspace.shared.open(url) }
        }
        if case .failed(let e) = s { finish(.failure(e)) }
      }
      listener.start(queue: queue)
      queue.asyncAfter(deadline: .now() + 180) { finish(.failure(AppError("Sign-in timed out."))) }
    }
    return (code, verifier, redirect)
  }
}

/// Link sign-in. Nurture registers itself with Supabase on first use and asks only to read organisations and projects.
enum Supabase {
  private static let port: UInt16 = 54533

  static func connect() async throws {
    let redirect = "http://127.0.0.1:\(port)/callback"
    let app = try await Apps.call("https://api.supabase.com/platform/oauth/apps/register", token: nil, method: "POST", json: [
      "client_name": "Nurture", "redirect_uris": [redirect], "grant_types": ["authorization_code", "refresh_token"],
      "response_types": ["code"], "token_endpoint_auth_method": "client_secret_post",
    ]) as? [String: Any]
    guard let id = app?["client_id"] as? String, let secret = app?["client_secret"] as? String else { throw AppError("Supabase didn't accept Nurture.") }
    let reply = try await OAuth.authorize(port: port) { redirect, state, challenge in
      var c = URLComponents(string: "https://api.supabase.com/v1/oauth/authorize")!
      c.queryItems = [
        .init(name: "client_id", value: id), .init(name: "redirect_uri", value: redirect), .init(name: "response_type", value: "code"),
        .init(name: "scope", value: "organizations:read projects:read"), .init(name: "state", value: state),
        .init(name: "code_challenge", value: challenge), .init(name: "code_challenge_method", value: "S256"),
      ]
      return c.url!
    }
    let r = try await Apps.call("https://api.supabase.com/v1/oauth/token", token: nil, method: "POST", form: [
      "grant_type": "authorization_code", "client_id": id, "client_secret": secret, "code": reply.code,
      "code_verifier": reply.verifier, "redirect_uri": reply.redirect,
    ]) as? [String: Any]
    guard let refresh = r?["refresh_token"] as? String else { throw AppError("Supabase didn't return a lasting sign-in.") }
    Keychain.set("supabase.id", id); Keychain.set("supabase.secret", secret); Keychain.set("supabase.refresh", refresh)
  }

  static func token() async throws -> String {
    guard let refresh = Keychain.get("supabase.refresh"), let id = Keychain.get("supabase.id"), let secret = Keychain.get("supabase.secret")
    else { throw AppError("Connect Supabase on the Apps page.") }
    let r: [String: Any]?
    do {
      r = try await Apps.call("https://api.supabase.com/v1/oauth/token", token: nil, method: "POST",
        form: ["grant_type": "refresh_token", "refresh_token": refresh, "client_id": id, "client_secret": secret]) as? [String: Any]
    } catch {
      // Supabase no longer knows this sign-in, so it can't work again: forget it and ask for a fresh one.
      disconnect()
      throw AppError("Supabase sign-in expired. Connect it again on the Apps page.")
    }
    guard let t = r?["access_token"] as? String else { throw AppError("Supabase sign-in expired. Connect again.") }
    if let next = r?["refresh_token"] as? String { Keychain.set("supabase.refresh", next) }
    return t
  }

  static func disconnect() { ["supabase.id", "supabase.secret", "supabase.refresh"].forEach { Keychain.set($0, nil) } }
}

/// Runs the Vercel command-line tool with fixed arguments (never through a shell).
enum VercelCLI {
  private static var binary: String? { Tool.path("vercel") }

  private static func process(_ arguments: [String]) throws -> Process {
    guard let binary else { throw AppError("The Vercel command-line tool isn't installed.") }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: binary)
    p.arguments = arguments
    p.currentDirectoryURL = FileManager.default.temporaryDirectory
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = Tool.searchPath
    p.environment = env
    return p
  }

  static func api(_ path: String, post: [String: Any]? = nil) async throws -> [String: Any] {
    let body = try post.map { try JSONSerialization.data(withJSONObject: $0) }
    return try await Task.detached {
      let p = try process(["api", path, "--raw", "--non-interactive"] + (body == nil ? [] : ["-X", "POST", "--input", "-"]))
      let out = Pipe(), input = Pipe()
      p.standardOutput = out
      p.standardError = FileHandle.nullDevice
      p.standardInput = input
      try p.run()
      if let body { input.fileHandleForWriting.write(body) }
      try input.fileHandleForWriting.close()
      let stop = DispatchWorkItem { p.terminate() }
      DispatchQueue.global().asyncAfter(deadline: .now() + 30, execute: stop)
      let data = out.fileHandleForReading.readDataToEndOfFile()
      p.waitUntilExit(); stop.cancel()
      guard p.terminationStatus == 0, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], json["error"] == nil
      else { throw AppError("Vercel didn't answer. Connect it again.") }
      return json
    }.value
  }

  /// `vercel login` prints a link; open it and wait for you to approve in the browser.
  static func login() async throws {
    // Already signed in on this Mac: nothing to do but switch it on.
    if (try? await api("/v6/deployments?limit=1")) != nil { return UserDefaults.standard.set(true, forKey: "vercelConnected") }
    try await Task.detached {
      let p = try process(["login"])
      let out = Pipe()
      p.standardOutput = out
      p.standardError = out
      p.standardInput = Pipe()
      var seen = "", opened = false
      out.fileHandleForReading.readabilityHandler = { handle in
        seen += String(decoding: handle.availableData, as: UTF8.self)
        // Only Vercel's own sign-in address is ever opened.
        if !opened, let m = seen.firstMatch(of: #/https://(?:www\.)?vercel\.com/[A-Za-z0-9\-._~/?=&%]+(?=\s)/#), let url = URL(string: String(m.output)) {
          opened = true
          DispatchQueue.main.async { NSWorkspace.shared.open(url) }
        }
      }
      try p.run()
      let stop = DispatchWorkItem { p.terminate() }
      DispatchQueue.global().asyncAfter(deadline: .now() + 180, execute: stop)
      p.waitUntilExit(); stop.cancel()
      out.fileHandleForReading.readabilityHandler = nil
      guard p.terminationStatus == 0 else { throw AppError("Vercel sign-in didn't finish.") }
    }.value
    _ = try await api("/v6/deployments?limit=1")
    UserDefaults.standard.set(true, forKey: "vercelConnected")
  }
}

/// Talks to Apple Mail with fixed scripts.
enum MailApp {
  static func run(_ script: String, _ arguments: [String]) async throws -> String {
    try await Task.detached {
      let p = Process(), out = Pipe(), input = Pipe()
      p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
      p.arguments = ["-"] + arguments
      p.standardInput = input
      p.standardOutput = out
      p.standardError = FileHandle.nullDevice
      try p.run()
      input.fileHandleForWriting.write(Foundation.Data(script.utf8))
      try input.fileHandleForWriting.close()
      let stop = DispatchWorkItem { p.terminate() }
      DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: stop)
      let data = out.fileHandleForReading.readDataToEndOfFile()
      p.waitUntilExit(); stop.cancel()
      guard p.terminationStatus == 0 else { throw AppError("Mail didn't answer. Allow Nurture to control Mail in System Settings → Privacy → Automation.") }
      return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
    }.value
  }

  /// The addresses signed in to Mail. Also asks for permission the first time.
  static func accounts() async throws -> [String] {
    try await run("""
      on run argv
        set out to ""
        tell application "Mail"
          repeat with a in (every account)
            if enabled of a then
              repeat with e in (email addresses of a)
                set out to out & e & linefeed
              end repeat
            end if
          end repeat
        end tell
        return out
      end run
      """, []).split(separator: "\n").map(String.init)
  }
}
