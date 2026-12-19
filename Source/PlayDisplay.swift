import Observation

/// Keep the simulation and its contact history outside SwiftUI. Views observe
/// only the values they display. An advancing clock that has not moved a
/// pixel on the integer progress meter does not invalidate the score strip.
@MainActor @Observable final class PlayDisplay {
  struct Score: Sendable, Equatable {
    let value, accuracy, stars: Int
    let meter: PlayMeter
    init(_ round: RoundState, durationMS: Int) {
      value = round.score
      accuracy = round.currentAccuracy
      stars = round.starSteps
      meter = PlayMeter(round: round, durationMS: durationMS)
    }
  }
  var paused = true
  var done = false
  var pausePressed = false
  private(set) var ready = false
  private(set) var score: Score
  private let durationMS: Int
  #if DEBUG
    var diagnostic: String?
  #endif

  init(durationMS: Int) {
    self.durationMS = durationMS
    score = Score(RoundState(notes: []), durationMS: durationMS)
  }
  func publish(_ round: RoundState, interactive: Bool) {
    let canActivate = interactive && round.meter.ready
    if ready != canActivate { ready = canActivate }
    let next = Score(round, durationMS: durationMS)
    if score != next { score = next }
  }
}
