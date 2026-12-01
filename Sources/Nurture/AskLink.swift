import AppKit
import Security

/// Lets you answer Claude's questions in Nurture, with the Claude window closed or hidden.
///
/// Claude Code runs `Nurture --claude-question` before it shows a question. That helper passes the
/// question to the running app over a private local socket and waits for your click. If Nurture isn't
/// running, you don't answer in time, or you choose "Answer in Claude", the helper prints nothing
/// and Claude shows its own question as usual.
///
/// An answer can only come from the real Nurture app: the helper checks the code signature of whatever
/// is on the other end of the socket before believing it. Nothing is read from files, and there is no
/// command that answers a question.
enum AskLink {
  static let flag = "--claude-question"
  static let wait = 120
  static var socketPath: String { Store.dirNonisolated.appendingPathComponent("ask.sock").path }

  private static func address(_ path: String) -> sockaddr_un {
    var a = sockaddr_un()
    a.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &a.sun_path) { buffer in
      path.utf8.prefix(buffer.count - 1).enumerated().forEach { buffer[$0.offset] = $0.element }
    }
    return a
  }

  private static func withAddress<T>(_ a: inout sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
    withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
  }

  static func readLine(_ fd: Int32, limit: Int = 200_000) -> Foundation.Data? {
    var out = Foundation.Data(), byte: UInt8 = 0
    while out.count < limit, recv(fd, &byte, 1, 0) == 1 {
      if byte == 10 { return out }
      out.append(byte)
    }
    return nil
  }

  static func writeLine(_ fd: Int32, _ data: Foundation.Data) {
    var line = data
    line.append(10)
    _ = line.withUnsafeBytes { send(fd, $0.baseAddress, $0.count, 0) }
  }

  /// True only if the other end is this same signed app.
  private static func isNurture(_ fd: Int32) -> Bool {
    var token = audit_token_t()
    var size = socklen_t(MemoryLayout<audit_token_t>.size)
    guard getsockopt(fd, 0 /* SOL_LOCAL */, 0x006 /* LOCAL_PEERTOKEN */, &token, &size) == 0 else { return false }
    let attributes = [kSecGuestAttributeAudit: Foundation.Data(bytes: &token, count: MemoryLayout<audit_token_t>.size)] as CFDictionary
    var peer: SecCode?, me: SecCode?, myStatic: SecStaticCode?, requirement: SecRequirement?
    guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &peer) == errSecSuccess, let peer,
          SecCodeCopySelf([], &me) == errSecSuccess, let me,
          SecCodeCopyStaticCode(me, [], &myStatic) == errSecSuccess, let myStatic,
          SecCodeCopyDesignatedRequirement(myStatic, [], &requirement) == errSecSuccess, let requirement else { return false }
    return SecCodeCheckValidity(peer, [], requirement) == errSecSuccess
  }

  // MARK: The helper Claude Code runs

  static func helper() {
    signal(SIGPIPE, SIG_IGN)
    let input = FileHandle.standardInput.readDataToEndOfFile()
    guard input.count < 150_000, let hook = try? JSONSerialization.jsonObject(with: input) as? [String: Any],
          hook["tool_name"] as? String == "AskUserQuestion",
          let tool = hook["tool_input"] as? [String: Any],
          let line = try? JSONSerialization.data(withJSONObject: hook) else { return }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return }
    defer { close(fd) }
    var a = address(socketPath)
    guard withAddress(&a, { connect(fd, $0, $1) }) == 0, isNurture(fd) else { return }
    var limit = timeval(tv_sec: wait, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
    writeLine(fd, line)
    guard let reply = readLine(fd), let json = try? JSONSerialization.jsonObject(with: reply) as? [String: Any],
          let answers = json["answers"] as? [String: String], !answers.isEmpty else { return }
    var updated = tool
    updated["answers"] = answers
    let output: [String: Any] = ["hookSpecificOutput": ["hookEventName": "PreToolUse", "permissionDecision": "allow", "updatedInput": updated]]
    if let data = try? JSONSerialization.data(withJSONObject: output) { FileHandle.standardOutput.write(data) }
  }

  // MARK: The app's side

  struct Question { let text: String; let options: [String]; let multi: Bool }
  struct Pending: Identifiable { let id: Int32; let session: String; let folder: String; let transcript: String; let questions: [Question] }

  static func listen(asked: @escaping @MainActor (Pending) -> Void, gone: @escaping @MainActor (Int32) -> Void) {
    signal(SIGPIPE, SIG_IGN)
    let path = socketPath
    unlink(path)
    let server = socket(AF_UNIX, SOCK_STREAM, 0)
    guard server >= 0 else { return }
    var a = address(path)
    guard withAddress(&a, { bind(server, $0, $1) }) == 0, Darwin.listen(server, 8) == 0 else { close(server); return }
    chmod(path, 0o600)
    Thread.detachNewThread {
      while true {
        let fd = accept(server, nil, nil)
        guard fd >= 0 else { continue }
        Thread.detachNewThread {
          guard let line = readLine(fd), let hook = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                let list = (hook["tool_input"] as? [String: Any])?["questions"] as? [[String: Any]] else { close(fd); return }
          let questions = list.prefix(4).compactMap { q -> Question? in
            guard let text = q["question"] as? String else { return nil }
            let options = (q["options"] as? [[String: Any]] ?? []).prefix(6).compactMap { $0["label"] as? String }
            return Question(text: text, options: options, multi: q["multiSelect"] as? Bool ?? false)
          }
          guard !questions.isEmpty, questions.allSatisfy({ !$0.options.isEmpty }) else { close(fd); return }
          let pending = Pending(id: fd, session: hook["session_id"] as? String ?? "", folder: ((hook["cwd"] as? String ?? "Claude") as NSString).lastPathComponent,
                                transcript: hook["transcript_path"] as? String ?? "", questions: questions)
          DispatchQueue.main.async { MainActor.assumeIsolated { asked(pending) } }
          // The helper sends nothing more, so this returns when it goes away or after we answer.
          var byte: UInt8 = 0
          while recv(fd, &byte, 1, 0) > 0 {}
          DispatchQueue.main.async { MainActor.assumeIsolated { gone(fd); close(fd) } }
        }
      }
    }
  }

  /// `nil` hands the question back to Claude.
  static func reply(_ id: Int32, _ answers: [String: String]?) {
    let body: [String: Any] = answers.map { ["answers": $0] } ?? ["pass": true]
    if let data = try? JSONSerialization.data(withJSONObject: body) { writeLine(id, data) }
    shutdown(id, SHUT_RDWR)
  }
}
