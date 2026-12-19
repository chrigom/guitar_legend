import Foundation

let levels = ["Easy", "Medium", "Hard", "Expert"]

struct RockRank: Decodable, Identifiable {
  let number, sp: Int
  let title: String
  let assets: [String]
  let active: Bool
  var id: Int { number }
}

struct Challenge: Decodable, Identifiable {
  struct Requirement: Decodable {
    let kind: Metric
    let goal: Int
  }
  enum Metric: String, Decodable, CaseIterable {
    case StarsAchieved, PercentageNotesHit, NoteStreak, StarPowerEarned
    case hits, taps, chords, slides, accents, strums, SustainNotesWhammied,
      StarPowerActivationCounter
    case SongCompletedCount, PointCounter, UniqueSongsCompleted, totalhits, totalslides
    case totalSustainNotesWhammied, totalStarPowerActivationCounter, totalstrums, totalaccents
    case HighScoreStarsAchieved, Multiplier, HighScoreTotalAchieved
  }
  let id, title, category, objective, group: String
  let tier, sp, instrument: Int
  let assets: [String]
  let requirements: [Requirement]
  let level: Int?, atLeast: Bool?, song: String?
  func applies(to difficulty: Int) -> Bool {
    guard let level else { return true }
    return atLeast == true ? difficulty >= level : difficulty == level
  }
}

struct CareerCatalog: Decodable {
  static let shared: Self = {
    do {
      return try PropertyListDecoder().decode(
        Self.self, from: ConcertText.read("Career"))
    } catch {
      assertionFailure("Career data: \(error)")
      return Self(ranks: [[], []], challenges: [])
    }
  }()
  let ranks: [[RockRank]]
  let challenges: [Challenge]

  func rank(_ part: Int, _ sp: Int) -> RockRank {
    ranks[part].last(where: { $0.active && $0.sp <= sp })
      ?? RockRank(number: 1, sp: 0, title: part == 0 ? "Guitar" : "Bass", assets: [], active: true)
  }
  func nextRank(_ part: Int, _ sp: Int) -> RockRank? {
    ranks[part].first(where: { $0.active && $0.sp > sp })
  }
  func available(_ part: Int, song: String?, completed: Set<String>) -> [Challenge] {
    // ListAndSyncTiered gates tiers 2 and 3 behind another completed song.
    // Freeze the set of available objectives before evaluating this round.
    let relevant = challenges.filter { $0.instrument == part && $0.song == song }
    let open = Dictionary(grouping: relevant, by: { $0.group }).compactMapValues { group in
      group.filter { !completed.contains($0.id) }.min(by: { $0.tier < $1.tier })?.id
    }
    return relevant.filter { open[$0.group] == $0.id }
  }
}

struct CareerProgress: Codable {
  struct Score: Codable {
    var score = 0, stars = 0, accuracy = 0, streak = 0
    // A missing value belongs to a save written before per-chart
    // counts were recorded. Preserve that distinction from zero.
    var plays: Int? = 0
    mutating func record(_ r: RoundState) {
      plays = plays.map { $0 + 1 }
      score = max(score, r.score)
      stars = max(stars, r.stars)
      accuracy = max(accuracy, r.accuracy)
      streak = max(streak, r.best)
    }
  }
  struct PerformanceCounts: Codable {
    var sessions = 0, taps = 0, chords = 0, holds = 0, misses = 0, score = 0, gameplayMS = 0
    mutating func record(_ round: RoundState) {
      sessions += 1
      taps += round.tapHits
      chords += round.chordHits
      holds += round.sustainHits
      misses += round.missedNotes
      score += round.score
      gameplayMS += max(0, round.lastTime)
    }
  }
  var details: PerformanceCounts? = nil
  func levelSummary(_ difficulty: Int, part: Int) -> (plays: Int?, averageStars: Double?) {
    let suffix = String(part * 4 + difficulty)
    let scores = charts.filter { $0.key.hasSuffix(suffix) }.values
    let stars = Double(scores.reduce(0) { $0 + $1.stars })
    let plays = scores.compactMap(\.plays)
    return (
      plays.count == scores.count ? plays.reduce(0, +) : nil,
      scores.isEmpty ? nil : stars / Double(scores.count)
    )
  }
  var sp = 0, plays = 0, hits = 0, slides = 0, strums = 0, accents = 0, whammies = 0,
    activations = 0
  var songs = [String: Score]()
  var charts = [String: Score]()
  var completed = Set<String>()
  var progress = [String: Int]()

  func value(_ metric: Challenge.Metric, round: RoundState) -> Int {
    switch metric {
    case .StarsAchieved: return round.stars
    case .PercentageNotesHit: return round.accuracy
    case .NoteStreak: return round.best
    case .StarPowerEarned: return round.energyEarned
    case .hits: return round.hits
    case .taps: return round.tapHits
    case .chords: return round.chordHits
    case .slides: return round.slideHits
    case .strums: return round.strumHits
    case .accents: return round.accentHits
    case .SustainNotesWhammied: return round.whammyHits
    case .StarPowerActivationCounter: return round.activationCount
    case .SongCompletedCount: return plays
    case .PointCounter: return round.score
    case .UniqueSongsCompleted: return songs.count
    case .totalhits: return hits
    case .totalslides: return slides
    case .totalSustainNotesWhammied: return whammies
    case .totalStarPowerActivationCounter: return activations
    case .totalstrums: return strums
    case .totalaccents: return accents
    case .HighScoreStarsAchieved: return songs.values.reduce(0) { $0 + $1.stars }
    case .Multiplier: return round.bestMultiplier
    case .HighScoreTotalAchieved: return songs.values.reduce(0) { $0 + $1.score }
    }
  }
  mutating func finish(
    _ song: String, index: Int, round: RoundState, priorBest: Int = 0,
    catalog: CareerCatalog = .shared
  ) -> RoundSummary {
    let part = index / 4
    let key = song + String(index)
    var report = RoundSummary()
    report.before = sp
    let last = charts[key] ?? Score()
    report.bestScore = round.score > max(priorBest, last.score)
    report.bestAccuracy = round.accuracy > last.accuracy
    charts[key, default: Score()].record(round)
    songs[song, default: Score()].record(round)
    if details == nil { details = PerformanceCounts() }
    details?.record(round)
    plays += 1
    hits += round.hits
    slides += round.slideHits
    strums += round.strumHits
    accents += round.accentHits
    whammies += round.whammyHits
    activations += round.activationCount
    let open =
      catalog.available(part, song: nil, completed: completed)
      + catalog.available(part, song: song, completed: completed)
    for goal in open where goal.applies(to: index % 4) {
      var met = true
      for (i, term) in goal.requirements.enumerated() {
        let score = value(term.kind, round: round)
        if i == 0 { progress[goal.id] = max(progress[goal.id, default: 0], min(term.goal, score)) }
        if score < term.goal { met = false }
      }
      if met && completed.insert(goal.id).inserted {
        report.unlocked.append(goal)
      }
    }
    report.notes = round.hits
    // Some pack reward refs name the opposite instrument. Apply the
    // original SP amount to the instrument used by the condition.
    sp += report.notes + report.bonus
    report.earnedRanks = catalog.ranks[part].filter {
      $0.active && $0.sp > report.before && $0.sp <= sp
    }
    return report
  }
  static func key(_ part: Int) -> String { "career.1.\(part)" }
  static func load(_ part: Int, store: UserDefaults = .standard) -> Self {
    guard let data = store.data(forKey: key(part)),
      let progress = try? JSONDecoder().decode(Self.self, from: data)
    else { return Self() }
    return progress
  }
  static func save(_ song: String, index: Int, round: RoundState, store: UserDefaults = .standard)
    -> RoundSummary
  {
    let part = index / 4
    let chart = song + String(index)
    var progress = Self.load(part, store: store)
    let previous = store.integer(forKey: chart)
    let report = progress.finish(song, index: index, round: round, priorBest: previous)
    if let data = try? JSONEncoder().encode(progress) { store.set(data, forKey: key(part)) }
    store.set(max(previous, round.score), forKey: chart)
    for (name, amount) in round.stats {
      store.set(store.integer(forKey: name) + amount, forKey: name)
    }
    store.set(max(round.best, store.integer(forKey: "Best streak")), forKey: "Best streak")
    return report
  }
}
struct RoundSummary {
  var before = 0, notes = 0
  var bestScore = false, bestAccuracy = false
  var unlocked = [Challenge]()
  var earnedRanks = [RockRank]()
  var bonus: Int { unlocked.reduce(0) { $0 + $1.sp } }
  var after: Int { before + notes + bonus }
}
extension RoundState {
  var stats: [(String, Int)] {
    [
      ("Songs completed", 1), ("Notes hit", hits), ("Total score", score), ("Tap Gems", tapHits),
      ("Tap Chords", chordHits), ("Strum Gems", strumHits), ("Slide Notes", slideHits),
      ("Accent Gems", accentHits), ("Holds", sustainHits), ("Whammies", whammyHits),
      ("Missed notes", missedNotes), ("Wrong taps", wrongTaps),
      ("Star Power uses", activationCount),
    ]
  }
}
