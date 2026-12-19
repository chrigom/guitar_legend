import Foundation

// All points use the original 320 x 480 layout, anchored at the bottom of the view.
// The catcher artwork is inset, but the original tap rectangles cover the
// entire width in four equal quarters (0xee1a4). Tap edges are inclusive.
struct FretPad<ID: Hashable> {
  struct Stroke {
    private var start, last: SIMD2<Double>
    private var previousAngle: Float?
    private var strength = 1
    private var pivot: SIMD2<Double>?
    private var reach: ClosedRange<Double> = 0...0
    private var lastAdvance = 0
    enum Verdict { case open, rejected, hit }
    var verdict = Verdict.open {
      didSet { pivot = verdict == .open ? nil : last }
    }
    init(_ x: Double, _ y: Double) {
      // The old recognizer samples integer points on a 320-wide pad.
      // Keep subpixel precision for slide interpolation outside Stroke.
      start = SIMD2(x, y).rounded(.towardZero)
      last = start
    }

    mutating func credit(_ x: Double, at time: Int) {
      verdict = .hit
      reach = x...x
      lastAdvance = time
    }

    // Measure a pause before incorporating this sample. Vertical movement
    // and jitter inside the span don't extend a paid sweep, but even slow
    // subpixel travel beyond either edge does. A pause alone never scores.
    mutating func continuesSweep(_ x: Double, at time: Int) -> Bool {
      guard verdict == .hit else { return false }
      let moving = time - lastAdvance <= 50
      if !reach.contains(x) {
        reach = min(reach.lowerBound, x)...max(reach.upperBound, x)
        lastAdvance = time
      }
      return moving
    }

    // At 0xef9a0 a stroke starts with strength 1. Discard samples up to
    // five pixels, then accumulate intervals of 5, 10 and 15 pixels. A
    // signed angle change greater than 145° resets the same touch. At
    // 0xefa5c this is a direct subtraction, even across +180°/-180°.
    mutating func extend(_ x: Double, _ y: Double) -> Bool {
      let end = SIMD2(x, y).rounded(.towardZero)
      let delta = end - last
      let squared = delta.x * delta.x + delta.y * delta.y
      guard squared > 25 else { return false }
      let angle = atan2f(Float(delta.y), Float(delta.x)) * 180 / Float.pi
      if let previousAngle, abs(angle - previousAngle) > 145 {
        start = last
        strength = 1
        verdict = .open
      } else if let turn = pivot {
        // With dense samples a thumb can trace a U-turn without any
        // two adjacent velocities differing by 145°. Measure the new
        // stroke from the horizontal extremum, never from a timer.
        let back = end - turn
        if (turn.x - start.x) * back.x > 0 {
          pivot = end
        } else if abs(back.x) > 10 && abs(back.y) <= abs(back.x) {
          start = turn
          strength = 3
          verdict = .open
        }
      }
      strength = min(4, strength + (squared > 225 ? 3 : squared > 100 ? 2 : 1))
      previousAngle = angle
      last = end
      return strength >= 3 && verdict == .open
    }

    static func inside(_ lane: Int, _ x: Double, _ y: Double) -> Bool {
      // SystemData._strumZoneForgiveness adds 48 to each side of an
      // 80-point rectangle (0xee220), clipped to the note catcher.
      (388...480).contains(y) && x >= Double(max(0, lane * 80 - 48))
        && x <= Double(min(320, (lane + 1) * 80 + 48))
    }
    func aimed(at note: Note) -> Bool {
      let delta = (last - start) * Double(note.direction)
      return delta.x > 0 && delta.y >= -delta.x && delta.y < delta.x
        && startsInside(note)
    }
    func startsInside(_ note: Note) -> Bool {
      Self.inside(note.leadingLane, start.x, start.y)
    }
    func matches(_ note: Note) -> Bool {
      aimed(at: note) && Self.inside(note.trailingLane, last.x, last.y)
    }
  }
  struct Finger {
    var lane: Int
    var coverage: Int
    var x, y: Double
    var referenceX: Int
    var time: Int
    var stroke: Stroke
    // A wrong tap ends chord participation immediately. Expiring a
    // head also releases the swipe, even if it already incurred a fault.
    var faultsAtContact, missesAtStroke: Int
    var ownsHold = false
    var overlapIndex: Int?
  }
  enum Phase { case began, moved, ended, cancelled }
  private(set) var fingers: [ID: Finger] = [:]
  private var outside = Set<ID>()
  static var lag: Int { 50 }
  static func lane(_ x: Double) -> Int { min(3, max(0, Int(x / 80))) }
  static func coverage(x: Double, y: Double) -> Int {
    guard (0...320).contains(x), (388...480).contains(y) else { return 0 }
    let l = lane(x)
    let bit = 1 << l
    // At 0xeea38 every closed rectangle is checked. An exact seam
    // touches both frets. Keep fractional coordinates on modern screens.
    return l > 0 && x == Double(80 * l) ? bit | (bit >> 1) : bit
  }

  mutating func reset() {
    fingers.removeAll()
    outside.removeAll()
  }

  private func participating(_ faults: Int) -> Int {
    var mask = 0
    for finger in fingers.values where finger.faultsAtContact == faults {
      mask |= finger.coverage
    }
    return mask
  }

  mutating func handle(
    _ id: ID, _ phase: Phase, x: Double, y: Double, time: Int,
    simultaneous: Int = 0, round r: inout RoundState
  ) {
    guard x.isFinite, y.isFinite else { return }
    let t = max(0, time)
    // Track actual contacts above the catcher so crossing into it can
    // register, but a stale movement after cancellation can never start it.
    if phase == .began || (phase == .moved && outside.contains(id)) {
      let priorFrame = r.lastTime
      r.advance(t, inputLag: Self.lag)
      if let old = fingers.removeValue(forKey: id) { lift(old, round: &r) }
      let contact = Self.coverage(x: x, y: y)
      guard contact != 0 else {
        outside.insert(id)
        return
      }
      outside.remove(id)
      let lane = Self.lane(x)
      r.prepare(at: t)
      var f = Finger(
        lane: lane, coverage: contact, x: x, y: y, referenceX: Int(x), time: t,
        stroke: Stroke(x, y),
        faultsAtContact: r.faults, missesAtStroke: r.missedNotes)
      let previous = participating(r.faults)
      r.down |= contact
      if simultaneous != 0, r.missed == t,
        let rejected = fingers.values.first(where: {
          $0.time == t && $0.coverage & simultaneous != 0 && $0.faultsAtContact != r.faults
        })
      {
        // The entire simultaneous group was rejected on its first
        // contact. Its other fingers aren't independent retries.
        f.faultsAtContact = rejected.faultsAtContact
      } else if r.continueHold(lane, at: t) {
        f.ownsHold = r.held[lane] != nil
      } else if previous != 0 && !r.pendingInput {
        // 0xeeb54 and 0xee61c allow the next finger to arrive while
        // the first is still down. The open note must have seen the
        // previous position first. A re-tap on the same lane needs a lift.
        if r.cursor < r.notes.count {
          let n = r.notes[r.cursor]
          if simultaneous & previous == 0,
            n.direction == 0 && n.mask == contact && n.mask.nonzeroBitCount == 1
              && previous & contact == 0 && priorFrame >= n.time - r.window(n, early: true)
          {
            f.overlapIndex = r.cursor
          }
        }
      } else if r.cursor < r.notes.count, r.notes[r.cursor].direction != 0 {
        let n = r.notes[r.cursor]
        if abs(n.time - t) > r.window(n, early: t < n.time) {
          if r.cursor > 0 { r.stray(lane, at: t) }
        } else if !Stroke.inside(n.leadingLane, x, y) {
          r.stray(lane, at: t)
        } else {
          r.pendingStrum = true
        }
      } else {
        // Treat all .began contacts in a UIKit event as one chord.
        // The iteration order of Set<UITouch> must not affect scoring.
        r.press(lane, at: t, contacts: previous | contact | simultaneous)
        // The finger that completed a chord starts both sustained lanes.
        for (key, other) in fingers
        where other.faultsAtContact == r.faults && !other.ownsHold && r.held[other.lane] != nil {
          fingers[key]?.ownsHold = true
          fingers[key]?.referenceX = Int(other.x)
        }
        f.ownsHold = r.held[lane] != nil
      }
      fingers[id] = f
      return
    }

    guard var f = fingers.removeValue(forKey: id) else {
      if phase == .ended || phase == .cancelled { outside.remove(id) }
      r.advance(t, inputLag: Self.lag)
      return
    }
    guard phase != .cancelled, x >= -8, x <= 328, y >= 376, y <= 492 else {
      r.advance(t, inputLag: Self.lag)
      if phase != .cancelled { endAttempt(f, at: t, round: &r) }
      lift(f, round: &r)
      if phase == .moved { outside.insert(id) }
      if phase == .cancelled && participating(r.faults) == 0 { r.pendingStrum = false }
      return
    }
    // Resolve a running sustain before looking for a new target. For a
    // free slide, process intermediate lane crossings before its endpoint.
    if f.ownsHold {
      r.advance(t, inputLag: Self.lag)
      if f.faultsAtContact != r.faults { f.ownsHold = false }
    }
    let next = Self.lane(x)
    let diff = x - f.x
    let continuing = f.stroke.continuesSweep(x, at: t)
    let target = r.candidate(at: t)
    // An arrow is judged at the sample, whereas a slide is judged at
    // each interpolated boundary. Don't consume a slide's earlier time.
    if let n = target, n.direction != 0 {
      r.prepare(at: t)
      // One unbroken sweep that already scored cannot earn another
      // arrow by merely passing a deadline. Await a turn or a rest.
      if !continuing,
        f.missesAtStroke != r.missedNotes
          || (f.faultsAtContact != r.faults && !f.stroke.startsInside(n))
      {
        f.stroke = Stroke(f.x, f.y)
        f.missesAtStroke = r.missedNotes
      }
    }
    let sweep = f.stroke.extend(x, y)
    if f.ownsHold, let cap = r.resolvedTails[f.lane], t < cap {
      // The note has earned its remaining points. Motion belonging to
      // its visible tail cannot double as the following arrow.
      f.stroke = Stroke(x, y)
    } else if f.ownsHold, r.held[f.lane] != nil {
      // 0x782c, 0x78d8, 0x7a5c: each contact has an integer reference.
      // The first movement beyond 15 starts the effect. Moving farther
      // in the same direction or moving back can keep it alive.
      let displacement = Int(x) - f.referenceX
      if abs(displacement) > 15 {
        f.referenceX = Int(x)
        r.wiggle(f.lane, at: t, direction: displacement.signum())
      }
    } else if let n = target, n.direction != 0 {
      let inTime = abs(n.time - t) <= r.window(n, early: t < n.time)
      if f.faultsAtContact == r.faults && r.pendingStrum && sweep && inTime
        && !f.stroke.aimed(at: n)
      {
        // Event 15 consumes this *stroke*. Reversing the same finger
        // can still play the note if the original deadline hasn't passed.
        r.stray(f.lane, at: t)
        f.stroke.verdict = .rejected
      }
      if sweep && inTime && f.stroke.matches(n) {
        lift(f, round: &r)
        f.lane = n.trailingLane
        f.coverage = 1 << f.lane
        f.stroke.credit(x, at: t)
        f.referenceX = Int(x)
        r.press(f.lane, at: t, movement: n.direction)
        f.faultsAtContact = r.faults
        f.ownsHold = r.held[f.lane] != nil
      } else if next != f.lane {
        lift(f, round: &r)
        f.lane = next
        f.coverage = 1 << next
        f.ownsHold = false
        r.down |= 1 << next
      }
    } else if f.faultsAtContact == r.faults, r.partial != 0, r.cursor < r.notes.count,
      t <= r.deadline(at: r.cursor), !r.notes[r.cursor].slide,
      Self.coverage(x: x, y: y) != f.coverage
    {
      // Re-evaluate the *current* chord. One finger may move to the
      // other side before a second finger completes it.
      let contact = Self.coverage(x: x, y: y)
      if contact == 0 { endAttempt(f, at: t, round: &r) }
      lift(f, round: &r)
      f.lane = next
      f.coverage = contact
      if contact != 0 {
        r.down |= contact
        r.press(next, at: t, contacts: participating(r.faults) | contact)
        f.ownsHold = r.held[next] != nil
      }
    } else if next != f.lane && abs(diff) > 0 {
      f.ownsHold = false
      let sign = next > f.lane ? 1 : -1
      // While a finger rests, UIKit emits no .moved samples. A new
      // slide belongs to the recent frame interval, not the entire
      // time since the initial press. Keep the delivery grace period.
      let from = max(f.time, min(t, r.lastTime - Self.lag))
      while f.lane != next {
        let boundary = Double(80 * (sign == 1 ? f.lane + 1 : f.lane)) + Double(sign) * 3
        if (x - boundary) * Double(sign) < 0 { break }
        let frac = min(1, max(0, (boundary - f.x) / diff))
        let at = min(t, from + Int(Double(t - from) * frac))
        lift(f, round: &r)
        f.lane += sign
        f.coverage = 1 << f.lane
        r.down |= 1 << f.lane
        var sample = at
        var note = r.candidate(at: at)
        // A sample can straddle the previous head's deadline. Prefer a
        // real crossing of that head. Otherwise the newly entered lane
        // may be the next slide at the endpoint of this same sample.
        if f.lane == next, note != target, let end = target, end.slide,
          end.mask & f.coverage != 0, let earlier = note,
          !earlier.slide || earlier.mask & f.coverage == 0
        {
          sample = t
          note = end
        }
        if let n = note, n.slide, n.mask & f.coverage != 0 {
          let before = r.hits
          r.press(f.lane, at: sample, movement: sign)
          if r.hits > before || r.partial & f.coverage != 0 {
            f.faultsAtContact = r.faults
            f.missesAtStroke = r.missedNotes
          }
          // A movement used for a connected note cannot also play the
          // next arrow when their timing windows overlap (0x1eca0).
          if r.hits > before {
            f.stroke.credit(x, at: t)
            for (key, other) in fingers
            where other.faultsAtContact == r.faults && n.mask & (1 << other.lane) != 0 {
              fingers[key]?.stroke.credit(other.x, at: t)
              fingers[key]?.ownsHold = r.held[other.lane] != nil
              fingers[key]?.referenceX = Int(other.x)
            }
          }
          f.ownsHold = r.held[f.lane] != nil
          f.referenceX = Int(x)
        }
      }
    }
    if t > r.lastTime { r.advance(t, inputLag: Self.lag) }
    f.time = t
    f.x = x
    f.y = y
    if phase == .ended {
      endAttempt(f, at: t, round: &r)
      lift(f, round: &r)
      let active = participating(r.faults)
      if f.faultsAtContact == r.faults, active != 0, r.cursor < r.notes.count,
        active == r.notes[r.cursor].mask,
        t <= r.deadline(at: r.cursor),
        let (key, waiting) = fingers.first(where: {
          $0.value.faultsAtContact == r.faults && $0.value.overlapIndex == r.cursor
            && $0.value.coverage == active
        })
      {
        r.press(waiting.lane, at: t, contacts: active)
        fingers[key]?.overlapIndex = nil
        fingers[key]?.ownsHold = r.held[waiting.lane] != nil
        fingers[key]?.referenceX = Int(waiting.x)
      }
    } else {
      fingers[id] = f
    }
  }

  private func endAttempt(_ f: Finger, at t: Int, round r: inout RoundState) {
    guard f.faultsAtContact == r.faults, r.pendingInput, participating(r.faults) == 0 else {
      return
    }
    r.prepare(at: t)
    if r.pendingInput { r.stray(f.lane, at: t) }
  }

  private func lift(_ f: Finger, round r: inout RoundState) {
    var removed = f.coverage
    var remaining = 0
    for other in fingers.values {
      remaining |= other.coverage
      if other.faultsAtContact == r.faults { removed &= ~other.coverage }
    }
    while removed != 0 {
      r.release(removed.trailingZeroBitCount)
      removed &= removed - 1
    }
    r.down |= remaining
  }

  // Even a connected gem on the same lane needs an input event.
  mutating func tick(_ time: Int, round r: inout RoundState) {
    r.advance(time, inputLag: Self.lag)
  }
}
