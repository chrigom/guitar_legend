import Foundation

// Timings are absolute. A late frame cannot stretch the count or leave the
// rank display one award behind. Sounds use these same event boundaries.
enum ResultsCount {
  static let duration = 0.76
  static let firstStar = 1.76
  static let rankEntrance = 2.85
  static let meterStart = 3.25
  static let meterEnd = 4.65
  static let dockStart = 4.44
  static let end = 5.2
  static func entry(_ row: Int) -> Double { 0.07 + 0.215 * Double(row) }
  static func start(_ row: Int) -> Double { entry(row) + 0.145 }
  static func star(_ index: Int) -> Double { firstStar + 0.2 * Double(index) }
  static func fraction(_ time: Double, from: Double, duration: Double) -> Double {
    min(1, max(0, (time - from) / duration))
  }
  static func ease(_ time: Double, from: Double, duration: Double) -> Double {
    let t = fraction(time, from: from, duration: duration)
    return 1 - (1 - t) * (1 - t) * (1 - t)
  }
  static func value(_ total: Int, row: Int, at time: Double) -> Int {
    guard total > 0 else { return 0 }
    let f = ease(time, from: start(row), duration: duration)
    if f >= 1 { return total }
    return min(total - 1, Int(Double(total) * f))
  }
  static func cues(stars: Int) -> [(Double, String)] {
    var events = [(0.01, "PostGame_Menu_Whoosh")]
    for i in 0..<4 { events.append((entry(i), "PostGame_Counter_SlideOut")) }
    for i in 0..<max(0, min(5, stars)) {
      events.append((star(i), "PostGame_Star" + String(i + 1) + "_Hit"))
    }
    events.append((rankEntrance, "PostGame_XP_Meter_Slide"))
    events.append((meterEnd, "PostGame_XP_Meter_Slam"))
    return events
  }
}

/// The meter rests visibly at 100% before a level changes. The final
/// level always shows the saved balance, even at an exact threshold.
struct RankAward {
  struct Frame {
    let points: Int
    let completed: Bool
    let flash: Double
  }
  let stops: [Int]
  init(before: Int, after: Int, thresholds: [Int]) {
    stops = [before] + thresholds.filter { $0 > before && $0 <= after } + [after]
  }
  func frame(at time: Double) -> Frame {
    let start = ResultsCount.meterStart
    let duration = ResultsCount.meterEnd - start
    let progress = ResultsCount.fraction(time, from: start, duration: duration)
    let count = stops.count - 1
    let segment = min(count - 1, Int(progress * Double(count)))
    let t = progress * Double(count) - Double(segment)
    let promotes = segment < count - 1
    let amount = ResultsCount.ease(t, from: 0, duration: promotes ? 0.79 : 1)
    let from = stops[segment]
    let to = stops[segment + 1]
    let points = from + Int(Double(to - from) * amount)
    let atLimit = promotes && amount >= 1
    let elapsed = time - start - duration * Double(segment) / Double(count)
    let pulse = segment > 0 ? sin(.pi * min(1, max(0, elapsed / 0.38))) : 0
    return Frame(
      points: atLimit ? to - 1 : points,
      completed: atLimit, flash: pulse)
  }
}

struct GameplayCues {
  // Shuffle once per performance, away from the contact and render paths.
  // Start each new fault with a ringing string. Alternate with short
  // picks only for repeated attempts while the instrument is damped.
  struct MissStrings {
    private let sounds: [String]
    private var index = 0

    init() {
      let ringing = ["GP_Bad_Note_2", "GP_Bad_Note_4", "GP_Bad_Note_5"].shuffled()
      let picked = ["GP_Bad_Note_1", "GP_Bad_Note_3", "GP_Bad_Note_6"].shuffled()
      sounds = zip(ringing, picked).flatMap { [$0, $1] }
    }

    mutating func next(ringing: Bool = false) -> String {
      if ringing && !index.isMultiple(of: 2) { index = (index + 1) % sounds.count }
      defer { index = (index + 1) % sounds.count }
      return sounds[index]
    }
  }

  private var strings = MissStrings()
  private var lastStringMS = -1000

  struct State {
    let meter: StarPowerMeter
    let stars, faults, wrongTaps: Int
    let damped: Bool
    let slide: Int?
    init(_ r: RoundState) {
      slide = r.powerSlide
      meter = r.meter
      stars = r.stars
      faults = r.faults
      wrongTaps = r.wrongTaps
      damped = r.damped
    }
  }
  mutating func update(from old: State, to round: RoundState, play: (String) -> Void) {
    if round.stars > old.stars { play(Self.rank(round.stars)) }
    if round.faults > old.faults {
      // Base the cooldown on the last audible error. A dense unattended
      // passage stays quiet and cannot suppress a later deliberate press.
      // A broken multiplier already has visual feedback on the gauge.
      let attempt = round.wrongTaps > old.wrongTaps
      let gap = old.damped ? 220 : 150
      if (attempt || (!old.damped && round.damped)), round.missed - lastStringMS >= gap {
        play(strings.next(ringing: !old.damped))
        lastStringMS = round.missed
      }
    }
    Self.meter(from: old.meter, to: round.meter, play: play)
    if let slide = round.powerSlide, slide != old.slide {
      play(slide == 3 ? "SP_SnapshotFinal" : "SP_Snapshot")
    }
  }
  // The fifth star has its own sound in the live score update (0x721a4).
  static func rank(_ stars: Int) -> String {
    stars == 5 ? "Five_Star_Rank_Gain" : "Star_Rank_Earned"
  }
  static func meter(from old: StarPowerMeter, to new: StarPowerMeter, play: (String) -> Void) {
    // Three independent callbacks. A completed phrase can still sound
    // while active or full (13/0 at 0x309bc). The readiness sound is
    // posted only on the rising edge (13/2 at 0x1c2d4 and 0x8f4a4).
    if new.fills > old.fills { play("SP_Acquire_Full") }
    if new.phrases > old.phrases { play("SP_Increase") }
    if new.ready && !old.ready { play("SP_Acquire") }
    if new.active && !old.active { play("SP_PowerUp") }
    if old.active && !new.active { play("SP_Deactivate") }
  }
}
