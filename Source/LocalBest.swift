import Foundation

/// One preference holds a song ID and its arrangement together. Resolve it
/// against the current library so a removed download never opens a stale chart.
struct PlayedChart {
  let song: Song
  let index: Int

  static func key(song: Song, index: Int) -> String { "\(index):\(song.id)" }

  init?(_ key: String, in songs: [Song]) {
    let fields = key.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
    guard fields.count == 2, let index = Int(fields[0]), (0..<8).contains(index),
      let song = songs.first(where: { $0.id == fields[1] }), song.scores.indices.contains(index)
    else { return nil }
    self.index = index
    self.song = song
  }
}

/// A read-only view over both generations of the on-device scores.
/// Keep the winning chart, so tapping a row opens that same arrangement.
struct LocalBest: Identifiable, Sendable {
  let song: Song
  let chart, score, stars: Int
  var id: String { song.id }

  static func ranked(_ songs: [Song], store: UserDefaults = .standard) -> [Self] {
    let careers = (0...1).map { CareerProgress.load($0, store: store) }
    var entries = [Self]()
    for song in songs {
      var best: Self?
      for index in 0..<min(8, song.scores.count) {
        let key = song.id + String(index)
        let saved = careers[index / 4].charts[key]
        let value = max(store.integer(forKey: key), saved?.score ?? 0)
        guard value > (best?.score ?? 0) else { continue }
        let stars = max(saved?.stars ?? 0, RoundState.rating(for: value, base: song.scores[index]))
        best = Self(song: song, chart: index, score: value, stars: min(5, stars))
      }
      if let best { entries.append(best) }
    }
    return entries.sorted { lhs, rhs in
      if lhs.score != rhs.score { return lhs.score > rhs.score }
      let order = lhs.song.title.localizedStandardCompare(rhs.song.title)
      return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
    }
  }
}
