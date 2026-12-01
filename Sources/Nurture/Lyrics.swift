import SwiftUI

/// Lyrics from LRCLIB (lrclib.net), a free community database. Off until switched on, because the
/// song title and artist are sent there. The words are shown as plain text and never saved to disk.
struct LyricLine: Identifiable, Equatable {
  let id: Int
  let time: Double?
  let text: String
}

enum Lyrics {
  /// "[01:02.50] words" lines. Anything else is ignored.
  static func timed(_ lrc: String) -> [LyricLine] {
    lrc.split(separator: "\n").prefix(600).enumerated().compactMap { i, raw in
      guard let m = String(raw).wholeMatch(of: #/\[(\d{1,3}):(\d{2}(?:\.\d{1,3})?)\](.*)/#),
            let minutes = Double(m.1), let seconds = Double(m.2) else { return nil }
      let words = m.3.trimmingCharacters(in: .whitespaces)
      return LyricLine(id: i, time: minutes * 60 + seconds, text: words.isEmpty ? "♪" : String(words.prefix(200)))
    }
  }

  static func fetch(title: String, artist: String) async -> [LyricLine]? {
    var url = URLComponents(string: "https://lrclib.net/api/get")!
    url.queryItems = [.init(name: "track_name", value: title), .init(name: "artist_name", value: artist)]
    guard let address = url.url else { return nil }
    var request = URLRequest(url: address, timeoutInterval: 10)
    request.setValue("Nurture", forHTTPHeaderField: "User-Agent")
    guard let (data, response) = try? await URLSession.shared.data(for: request),
          (response as? HTTPURLResponse)?.statusCode == 200, data.count < 200_000,
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    let synced = timed(json["syncedLyrics"] as? String ?? "")
    if !synced.isEmpty { return synced }
    let plain = (json["plainLyrics"] as? String ?? "").split(separator: "\n").prefix(600)
    return plain.isEmpty ? nil : plain.enumerated().map { LyricLine(id: $0, time: nil, text: String($1.prefix(200))) }
  }
}

/// `position` is how far into the song the player is, so the current line can be lit.
struct LyricsPanel: View {
  let title: String
  let artist: String
  let position: () -> Double?
  let close: () -> Void
  @AppStorage("lyrics") private var allowed = false
  @State private var lines: [LyricLine]?
  @State private var loading = false
  @State private var current: Int?

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text(verbatim: title).font(.system(size: 12, weight: .bold)).lineLimit(1)
        Spacer()
        Button("Close", action: close).buttonStyle(.plain).font(.system(size: 11, weight: .semibold))
      }
      if !allowed {
        Text("Lyrics come from lrclib.net. Turning this on sends it the song title and artist.").foregroundStyle(.secondary)
        Button("Turn on lyrics") { allowed = true }
      } else if let lines {
        ScrollViewReader { scroll in
          ScrollView {
            VStack(alignment: .leading, spacing: 4) {
              ForEach(lines) { line in
                Text(verbatim: line.text).font(.system(size: 13, weight: line.id == current ? .bold : .regular))
                  .opacity(current == nil || line.id == current ? 1 : 0.45).id(line.id)
              }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
          }
          .onChange(of: current) { if let current { withAnimation { scroll.scrollTo(current, anchor: .center) } } }
        }
      } else {
        Text(loading ? "Looking…" : "No lyrics found for this song.").foregroundStyle(.secondary)
      }
      Spacer(minLength: 0)
    }
    .padding(10)
    .frame(height: 200)
    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 18))
    .task(id: "\(title)\n\(artist)\n\(allowed)") {
      lines = nil
      current = nil
      guard allowed else { return }
      loading = true
      let found = await Lyrics.fetch(title: title, artist: artist)
      guard !Task.isCancelled else { return }
      lines = found
      loading = false
      while !Task.isCancelled, found?.first?.time != nil {
        if let now = position() { current = found?.last { ($0.time ?? 0) <= now }?.id }
        try? await Task.sleep(for: .milliseconds(500))
      }
    }
  }
}
