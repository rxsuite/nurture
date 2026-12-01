import Foundation

/// The morning brief: gathered in the background so it's instant, and told in plain sentences.
/// The sentences are built in code from the real figures, so nothing is made up.
@MainActor enum Briefing {
  private static var cache: (date: Date, cards: [Apps.Card])?
  private static var running: Task<[Apps.Card], Never>?

  /// Fetches again if what we have is older than `age` seconds.
  static func cards(maxAge age: TimeInterval = 300) async -> [Apps.Card] {
    if let cache, Date().timeIntervalSince(cache.date) < age { return cache.cards }
    if let running { return await running.value }
    let task = Task { await Apps.cards() }
    running = task
    let cards = await task.value
    cache = (Date(), cards)
    running = nil
    return cards
  }

  static func speech(_ cards: [Apps.Card]) -> String {
    let hour = Calendar.current.component(.hour, from: Date())
    let greeting = hour < 12 ? "Morning" : hour < 18 ? "Afternoon" : "Evening"
    let name = NSFullUserName().split(separator: " ").first.map { String($0).capitalized } ?? ""
    var problems: [String] = [], news: [String] = [], fine: [String] = []
    for card in cards {
      let lines = card.detail.split(separator: "\n").map(String.init)
      let first = lines.first ?? ""
      if first.contains("refused") || first.contains("didn't") || first.contains("Connect ") {
        problems.append("I couldn't get through to \(card.name).")
        continue
      }
      switch card.name {
      case "Vercel":
        if first.hasPrefix("Failed: ") { problems.append("heads up, a recent deploy of \(first.dropFirst(8)) failed on Vercel.") }
        else { fine.append("your deploys") }
      case "Supabase":
        let sick = lines.filter { !$0.hasSuffix("active healthy") }
        if sick.isEmpty { fine.append("Supabase") } else { problems.append("Supabase needs a look: one of your projects isn't healthy.") }
      case "Cloudflare":
        let counts = lines.compactMap { $0.split(separator: ":").first.map(String.init) }
        if !counts.isEmpty { news.append("On Cloudflare you've got \(counts.joined(separator: " and ")).") }
      case "Mail":
        news.append(first == "Nothing unread" ? "No new email." : "You've got \(first.replacingOccurrences(of: "unread", with: "unread emails")).")
      case "Calendar":
        if first.hasPrefix("Nothing") { news.append("Your calendar's clear for the rest of today.") }
        else if first.hasPrefix("All day ") { news.append("Today you've got \(first.dropFirst(8)), all day.") }
        else if let space = first.firstIndex(of: " ") { news.append("Next up is \(first[first.index(after: space)...]) at \(first[..<space]).") }
      case "Stripe":
        if first.hasPrefix("Today: ") { news.append("You've taken \(first.dropFirst(7)) on Stripe today.") }
        else if first == "No payments today" { news.append("Nothing's come in on Stripe yet today.") }
      case "GitHub":
        news.append(first.hasPrefix("0 open") ? "Nothing's waiting on GitHub." : "On GitHub, you've got \(first).")
      case "Hacker News": news.append("On Hacker News there are \(first).")
      default: break
      }
    }
    var parts = ["\(greeting) \(name)."]
    if problems.isEmpty { parts.append("Nothing's on fire.") }
    parts += problems.enumerated().map { $0.offset == 0 ? $0.element.prefix(1).uppercased() + $0.element.dropFirst() : "Also, " + $0.element }
    parts += news
    if !fine.isEmpty { parts.append("\(fine.joined(separator: " and ").prefix(1).uppercased() + fine.joined(separator: " and ").dropFirst()) \(fine.count == 1 && fine[0] == "Supabase" ? "is" : "are") looking good.") }
    return parts.joined(separator: " ")
  }
}
