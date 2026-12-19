import Foundation

/// Render data only. The session, the results screen and VoiceOver still
/// read the exact integer values calculated by RoundState and PlayMeter.
struct ScoreFrame: Equatable {
  static let height: CGFloat = 57
  /// The first stage texel sits just under the last row of the HUD.
  static func stageTop(pixelsWide width: Int) -> CGFloat {
    (height * CGFloat(width) / 320).rounded(.down) * 320 / CGFloat(width)
  }
  struct Number: Equatable {
    let from, to: Int
    let mix: CGFloat
    init(_ value: Int, from: Int? = nil, mix: CGFloat = 1) {
      self.from = from ?? value
      to = value
      self.mix = mix
    }
  }

  let elapsed, earned, stars: CGFloat
  let score, accuracy, seconds: Number
  var hit: CGFloat = 0
  var starAge = SIMD8<Double>(repeating: 1000)
  var powered = false
  var pausePressed = false

  /// A single travelling glint reflects the last star across the row.
  /// Quiescent and seek frames have no finite completion time.
  func reflection(_ slot: Int) -> CGFloat {
    let age = starAge[4]
    guard slot < 4, age >= 0, age < 480, stars == 5 else { return 0 }
    let peak = 158 + 67 * Double(3 - slot)
    let u = max(0, 1 - abs(age - peak) / 106)
    return u * u * (3 - 2 * u)
  }

  func accent(_ slot: Int) -> CGFloat {
    let age = starAge[slot]
    guard age >= 0 && age < 290 else { return 0 }
    let u = min(1, age / 51, (290 - age) / 239)
    return u * u * (3 - 2 * u)
  }
}

/// One instance per session. Its only time base is the presentation time
/// of the music, so a held frame cannot make the UI run ahead of the neck.
struct ScoreMotion {
  private struct Fill {
    var from: CGFloat = 0
    var to: CGFloat = 0
    var start: Double = 0

    mutating func value(_ target: CGFloat, _ time: Double, over span: Double, snap: Bool) -> CGFloat
    {
      if snap {
        from = target
        to = target
        start = time
      }
      let t = min(1, max(0, (time - start) / span))
      let remain = 1 - t
      let visible = t == 1 ? to : to + (from - to) * remain * remain * remain
      if target != to {
        start = time
        from = visible
        to = target
      }
      return visible
    }
  }

  private struct Roll {
    var from = 0, to = 0
    var start: Double = 0

    mutating func value(_ target: Int, _ time: Double, over span: Double, snap: Bool)
      -> ScoreFrame.Number
    {
      if snap {
        from = target
        to = target
      }
      // Finish the current pair even when a sustain scores every 20 ms.
      // Keep only the latest target, never a queue of unshown increments.
      if from != to && time - start >= span { from = to }
      if from == to && target != to {
        start = time
        to = target
      }
      guard from != to else { return .init(to) }
      let t = min(1, max(0, (time - start) / span))
      return .init(to, from: from, mix: t * t * (3 - 2 * t))
    }
  }

  private var lastTime: Double?
  private var score = Roll(), accuracy = Roll(), timer = Roll()
  private var stars = Fill(), earned = Fill()
  private var previous = 0
  private var completed = SIMD8<Double>(repeating: -.infinity)
  private var lastHit = -1000
  private var onset: Double = -.infinity

  mutating func sample(_ r: RoundState, durationMS: Int, at stamp: Double, quiet: Bool = false)
    -> ScoreFrame
  {
    let duration = Double(max(1, durationMS))
    let time = min(duration, max(0, stamp))
    let dt = time - (lastTime ?? time)
    let snap = quiet || lastTime == nil || dt < 0 || dt > 350 || time == duration
    lastTime = time
    let elapsed = 228 * time / duration
    let fraction = min(1, CGFloat(r.hits) / CGFloat(max(1, r.cursor)))
    let accuracyFill = earned.value(fraction, time, over: 164, snap: snap)
    let rating = stars.value(CGFloat(r.starProgress), time, over: 178, snap: snap)
    let full = min(5, Int(rating))
    if snap {
      completed = SIMD8(repeating: -.infinity)
      onset = -.infinity
    } else {
      if r.flash >= 0 && r.flash > lastHit { onset = time }
      if full > previous {
        for i in previous..<full { completed[i] = time }
      } else if full < previous {
        for i in full..<previous { completed[i] = -.infinity }
      }
    }
    previous = full
    lastHit = r.flash
    let pulse = max(0, 1 - (time - onset) / 156)
    let seconds = PlayMeter(round: r, durationMS: durationMS).remaining
    return ScoreFrame(
      elapsed: elapsed, earned: elapsed * accuracyFill, stars: rating,
      score: score.value(r.score, time, over: 86, snap: snap),
      accuracy: accuracy.value(r.currentAccuracy, time, over: 116, snap: snap),
      seconds: timer.value(seconds, time, over: 154, snap: snap),
      hit: pulse * pulse, starAge: SIMD8(repeating: time) - completed, powered: r.powered)
  }
}
