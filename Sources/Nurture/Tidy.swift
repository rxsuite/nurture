import Foundation

/// Spoken requests about files and the guard that stops the assistant acting on a guess. Fixed words, no model.
enum Tidy {
  static func wantsScreenshotsMoved(_ request: String) -> Bool {
    let s = request.lowercased()
    return ["screenshot", "screen shot", "screen recording"].contains(where: s.contains)
      && s.range(of: #"\b(move|put|tidy|clean|sort|organi[sz]e)\b"#, options: .regularExpression) != nil
      && s.range(of: #"\b(delete|email|send)\b"#, options: .regularExpression) == nil
  }

  /// Moves (never deletes or overwrites) screen captures from `desktop` into its screenshots folder.
  static func moveScreenshots(desktop: URL) -> String {
    let fm = FileManager.default
    guard let items = try? fm.contentsOfDirectory(at: desktop, includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles) else {
      return "I couldn't read your Desktop. Allow it under System Settings, Privacy and Security, Files and Folders."
    }
    let captures = items.filter { url in
      let name = url.lastPathComponent.lowercased()
      return ["screenshot ", "screen shot ", "screen recording "].contains(where: name.hasPrefix)
        && ["png", "jpg", "jpeg", "heic", "mov", "mp4"].contains(url.pathExtension.lowercased())
        && (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }
    guard !captures.isEmpty else { return "There are no screenshots or screen recordings on your Desktop." }
    let folder = items.first { $0.hasDirectoryPath && $0.lastPathComponent.trimmingCharacters(in: .whitespaces).lowercased() == "screenshots" }
      ?? desktop.appendingPathComponent("Screenshots", isDirectory: true)
    do { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
    catch { return "I couldn't make the Screenshots folder." }
    var moved = 0
    for file in captures {
      var target = folder.appendingPathComponent(file.lastPathComponent)
      var n = 2
      while fm.fileExists(atPath: target.path) {
        target = folder.appendingPathComponent("\(file.deletingPathExtension().lastPathComponent) \(n).\(file.pathExtension)")
        n += 1
      }
      if (try? fm.moveItem(at: file, to: target)) != nil { moved += 1 }
    }
    let failed = captures.count - moved
    return "Moved \(moved) of your screenshots and recordings into the Screenshots folder." + (failed > 0 ? " \(failed) couldn't be moved." : "")
  }

  private static let mail = "e?mails?|inbox|messages?"
  private static let subjects: [String: String] = [
      "unread_email": mail, "search_email": mail, "send_email": mail + "|send|tell",
      "today": "today|calendar|schedule|diary|meetings?|events?|appointments?",
      "add_event": "calendar|schedule|diary|meetings?|events?|appointments?|book",
      "deployments": "vercel|deploy\\w*|builds?", "redeploy": "re-?deploy\\w*|deploy\\w*",
      "projects": "supabase|projects?|databases?", "cloudflare": "cloudflare|workers?",
      "stripe": "stripe|revenue|sales|payments?|money|earn\\w*",
      "github": "git ?hub|pull requests?|prs?|repos?\\w*|issues?",
      "hacker_news": "hacker news", "morning_brief": "brief\\w*|catch me up",
      "create_note": "notes?|list", "add_reminder": "remind\\w*", "open_app": "open|launch|start",
      "web_search": "search|google|look up", "set_volume": "volume|louder|quieter|mute", "set_brightness": "bright\\w*|dim|darker",
      "play_pause": "play|pause|resume|music|song", "screenshot": "screen ?shot|capture"]
  /// The model sometimes picks an unrelated action. It only runs if the request mentions that subject.
  static func allows(_ action: String, _ request: String) -> Bool {
    guard let words = subjects[action] else { return true }
    return request.lowercased().range(of: "\\b(\(words))\\b", options: .regularExpression) != nil
  }

  /// Every action whose subject the request mentions. None means it is plain conversation.
  static func candidates(_ request: String) -> [String] {
    let s = request.lowercased()
    return subjects.keys.sorted().filter { s.range(of: "\\b(\(subjects[$0]!))\\b", options: .regularExpression) != nil }
  }

  /// Looking things up needs no planning: one clear subject and nothing that asks for a change.
  static func readOnly(_ found: [String], _ asked: String) -> String? {
    let changes = #"\b(send|add|schedule|book|create|make|remind\w*|re-?deploy\w*|open|set|play|pause|search|find|tell|reply|delete|merge|close|post|note|write)\b"#
    guard asked.range(of: changes, options: .regularExpression) == nil else { return nil }
    // These two only count when the request actually asks for a change, which was ruled out above.
    let found = found.filter { !["add_event", "redeploy"].contains($0) }
    if found.count == 1, ["today", "deployments", "projects", "cloudflare", "stripe", "github", "hacker_news"].contains(found[0]) { return found[0] }
    if Set(found).isSubset(of: ["unread_email", "search_email", "send_email"]), asked.range(of: #"\b(unread|new|inbox)\b"#, options: .regularExpression) != nil { return "unread_email" }
    return nil
  }
}
