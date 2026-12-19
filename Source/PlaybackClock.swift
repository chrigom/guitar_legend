import Foundation

/// A host-time mapping for drawables and coalesced finger samples. Audio is
/// authoritative, but its cursor can arrive in buffer-sized steps. Correct
/// small differences progressively, while accepting real seeks immediately.
struct PlaybackClock {
  private var anchor: TimeInterval?
  private var milliseconds = 0.0

  mutating func sample(host: TimeInterval, audioMS: Double) {
    guard host.isFinite, audioMS.isFinite else { return }
    let predicted = self.milliseconds(at: host)
    let delta = audioMS - predicted
    if let anchor, host >= anchor, abs(delta) < 75 {
      let gain = min(0.10, (host - anchor) * 2)
      milliseconds = predicted + min(0.45, max(-0.45, delta * gain))
    } else {
      milliseconds = audioMS
    }
    anchor = host
  }
  func milliseconds(at host: TimeInterval) -> Double {
    guard let anchor else { return milliseconds }
    return milliseconds + (host - anchor) * 1000
  }
  private func position(_ host: TimeInterval, _ delay: Int, _ end: Int) -> Double {
    min(Double(end), max(0, milliseconds(at: host) - Double(delay)))
  }
  func frame(at host: TimeInterval, displayAt: TimeInterval?, delay: Int, end: Int) -> (
    play: Int, draw: Double
  ) {
    let display = max(host, min(host + 0.040, displayAt ?? host))
    // The highway continues to scroll before chart time zero when the user
    // has applied positive calibration. Only the judgement time is clamped.
    let visual = min(Double(end), milliseconds(at: display) - Double(delay))
    return (Int(position(host, delay, end).rounded()), visual)
  }
  func event(at stamp: TimeInterval, now: TimeInterval, delay: Int, end: Int) -> Int {
    Int(position(max(now - 0.250, min(now, stamp)), delay, end).rounded())
  }
  var running: Bool { anchor != nil }
}

/// The run loop owns one outstanding request. A stalled surface can
/// absorb many ticks, but only the latest target still matters on return.
struct DrawableRequest {
  private(set) var waiting = false
  private var target: TimeInterval?

  mutating func begin(at time: TimeInterval) -> Bool {
    if waiting {
      if target != nil { target = time }
      return false
    }
    waiting = true
    target = time
    return true
  }
  mutating func cancel() { target = nil }
  mutating func finish() -> TimeInterval? {
    defer { waiting = false; target = nil }
    return target
  }
}

/// Estimate the distance from a display link's target to the actual Metal
/// presentation. This is purely visual. Input continues to use UITouch time.
struct PresentationClock {
  private var lastTarget = -Double.infinity
  private var older = 0.0, newer = 0.0
  private var estimate = 0.0, correction = 0.0
  private var frame = 0

  // Calibrate during the hidden lead-in, then sample a few frames per second.
  var needsSample: Bool { frame <= 24 || frame.isMultiple(of: 24) }

  mutating func observe(target: TimeInterval, presented: TimeInterval) {
    let delta = presented - target
    guard presented > 0, target > lastTarget, (-0.002...0.040).contains(delta) else { return }
    lastTarget = target
    let sample = max(0, delta)
    // Median of three without allocations. A single late callback is not
    // evidence of an extra frame in the pipeline.
    estimate = min(max(older, newer), max(min(older, newer), sample))
    older = newer
    newer = sample
  }

  mutating func predict(_ target: TimeInterval) -> TimeInterval {
    frame &+= 1
    // Never introduce a visible step after a change of power / refresh rate.
    correction += min(0.00025, max(-0.00025, estimate - correction))
    return target + correction
  }
}

struct LeadIn {
  enum Phase { case intro, resume }
  let phase: Phase
  let began: TimeInterval
  var duration: Int { phase == .intro ? 4000 : 1800 }
  func elapsed(at now: TimeInterval) -> Int {
    min(duration, max(0, Int((now - began) * 1000)))
  }
  var elapsed: Int { elapsed(at: ProcessInfo.processInfo.systemUptime) }
  func number(_ at: Int) -> Int { max(1, 3 - at / 600) }
  func roadTime(at presentation: TimeInterval, delay: Int, frozen: Int) -> Double {
    guard phase == .intro else { return Double(frozen) }
    // At 120 Hz a drawable can reach the song before the CPU's lead-in
    // callback ends. Use the same signed time and calibration on both
    // sides. Only countdown artwork uses the capped integer elapsed time.
    return (presentation - began) * 1000 - Double(duration + delay)
  }
  var remaining: Int { duration - elapsed }
}
