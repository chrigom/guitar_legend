import Foundation

extension Challenge {
  func preferredLevel(_ selected: Int) -> Int {
    applies(to: selected) ? selected : (level ?? selected)
  }
  var medal: String { tier < 0 ? "" : ["Bronze", "Silver", "Gold"][tier] }

  // Keep the pack and saved identifiers stable. Use the actual judgement
  // rules for the text, including the distinction between Hard and Hard+.
  var sectionTitle: String {
    switch category {
    case "Star Power": "Boost"
    case "Count - Notes": "Note total"
    case "Count - Songs": "Song total"
    default: category
    }
  }

  var playInstruction: String {
    let part = instrument == 0 ? "guitar" : "bass"
    let difficulty: String
    if let level, levels.indices.contains(level) {
      let higher = atLeast == true && level < levels.count - 1
      difficulty = " (\(levels[level])\(higher ? " or higher" : ""))"
    } else {
      difficulty = ""
    }
    let action = requirements.map(\.instruction).joined(separator: " and ")
    return action.prefix(1).uppercased() + action.dropFirst() + " on \(part)\(difficulty)."
  }
}

extension Challenge.Requirement {
  private func amount(_ value: Int) -> String {
    switch kind {
    case .StarPowerEarned:
      return (Double(value) / 100).formatted(.number.precision(.fractionLength(0...2)))
    case .Multiplier: return "\(value)×"
    case .PercentageNotesHit: return "\(value)%"
    default: return value.formatted()
    }
  }
  func progressText(_ current: Int) -> String {
    "\(amount(current)) / \(amount(goal))"
  }

  fileprivate var instruction: String {
    let n = amount(goal)
    switch kind {
    case .StarsAchieved: return goal == 1 ? "earn a star" : "earn \(n) stars"
    case .PercentageNotesHit: return "hit \(n) of the notes"
    case .NoteStreak: return "hit \(n) notes in a row"
    case .StarPowerEarned:
      return goal == 100 ? "earn one full meter of Boost" : "earn \(n) full meters of Boost"
    case .hits: return "hit \(n) notes in one song"
    case .taps: return "hit \(n) tap notes"
    case .chords: return "play \(n) chords"
    case .slides: return "slide to \(n) notes"
    case .accents: return "hit \(n) accent notes"
    case .strums: return "strum \(n) notes"
    case .SustainNotesWhammied: return "bend \(n) held notes"
    case .StarPowerActivationCounter: return "use Boost \(n) times in one song"
    case .SongCompletedCount: return goal == 1 ? "finish a song" : "finish \(n) songs"
    case .PointCounter: return "score \(n) points in one song"
    case .UniqueSongsCompleted: return "finish \(n) different songs"
    case .totalhits: return "hit a total of \(n) notes"
    case .totalslides: return "slide to a total of \(n) notes"
    case .totalSustainNotesWhammied: return "bend a total of \(n) held notes"
    case .totalStarPowerActivationCounter: return "use Boost a total of \(n) times"
    case .totalstrums: return "strum a total of \(n) notes"
    case .totalaccents: return "hit a total of \(n) accent notes"
    case .HighScoreStarsAchieved: return "collect \(n) stars across your best results"
    case .Multiplier: return "raise the multiplier to \(n)"
    case .HighScoreTotalAchieved: return "reach \(n) points across your best scores"
    }
  }
}

/// One row for a linked set of medals. The next unearned medal is always
/// selected with the same ordering as CareerCatalog.available.
struct GoalGroup: Identifiable {
  let stages: [Challenge]
  let current: Challenge
  let done: Int
  var id: String { current.group }
  var complete: Bool { done == stages.count }
  var name: String {
    guard stages.count > 1, current.title.hasSuffix(" \(current.tier+1)") else {
      return current.title
    }
    return String(current.title.dropLast(2))
  }
}

struct ChallengeDirectory {
  struct Tally {
    var total = 0, done = 0
    var fraction: Double { Double(done) / Double(max(total, 1)) }
    mutating func add(_ group: GoalGroup) {
      total += group.stages.count
      done += group.done
    }
  }
  let songs: [String: Song]
  let profiles: [CareerProgress]
  let groups: [GoalGroup]
  var overall = Tally(), tracks = Tally()
  var instruments = [Tally(), Tally()]
  var general = [[GoalGroup](), [GoalGroup]()]
  var bySong = [String: Tally]()
  var songGoals = [String: [GoalGroup]]()

  init(songs: [Song], profiles: [CareerProgress], catalog: CareerCatalog = .shared) {
    let installed = Dictionary(uniqueKeysWithValues: songs.map { ($0.id, $0) })
    self.songs = installed
    self.profiles = profiles
    // Keep source ordering stable so a saved scroll target or a random
    // generator with a known seed reproduces the same result.
    let index = Dictionary(grouping: catalog.challenges, by: \.group)
    groups = catalog.challenges.compactMap { first in
      guard let stages = index[first.group], stages.first?.id == first.id else { return nil }
      if let song = first.song, installed[song] == nil { return nil }
      let sorted = stages.sorted { $0.tier < $1.tier }
      let earned = profiles[first.instrument].completed
      let pending = sorted.filter { !earned.contains($0.id) }
      return GoalGroup(
        stages: sorted, current: pending.first ?? sorted.last ?? first,
        done: sorted.count - pending.count)
    }
    for group in groups {
      let goal = group.current
      overall.add(group)
      if let id = goal.song {
        tracks.add(group)
        bySong[id, default: Tally()].add(group)
        songGoals[id, default: []].append(group)
      } else {
        instruments[goal.instrument].add(group)
        general[goal.instrument].append(group)
      }
    }
  }
}

/// Pick a playable goal on this device. Alternate between discovering
/// unplayed arrangements, continuing a medal run and the full open set.
struct ChallengeSuggestion {
  let group: GoalGroup?
  let song: Song?
  let reason: Reason
  enum Reason { case newArrangement, nextMedal, open, finished, empty }

  static func draw<R: RandomNumberGenerator>(
    _ directory: ChallengeDirectory, avoiding previous: String?, using random: inout R
  ) -> Self {
    guard !directory.songs.isEmpty else { return Self(group: nil, song: nil, reason: .empty) }
    let pending = directory.groups.filter { !$0.complete }
    let open = pending.count > 1 ? pending.filter { $0.id != previous } : pending
    guard !open.isEmpty else { return Self(group: nil, song: nil, reason: .finished) }
    let candidates: [GoalGroup]
    let reason: Reason
    switch Int.random(in: 0..<3, using: &random) {
    case 0:
      candidates = open.filter { group in
        let goal = group.current
        guard let song = goal.song else { return false }
        return directory.profiles[goal.instrument].songs[song] == nil
      }
      reason = .newArrangement
    case 1:
      candidates = open.filter { $0.done > 0 }
      reason = .nextMedal
    default:
      candidates = open
      reason = .open
    }
    let group = (candidates.isEmpty ? open : candidates).randomElement(using: &random)
    let song = group?.current.song.flatMap { directory.songs[$0] }
    return Self(group: group, song: song, reason: candidates.isEmpty ? .open : reason)
  }
}
