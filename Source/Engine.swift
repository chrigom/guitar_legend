import Foundation

struct Song: Codable, Identifiable, Equatable, Sendable {
  let id, title, artist: String
  let intensity: [String]
  let scores, beats: [Int]
  let demoStartMS, demoLengthMS: Int
  var lengthSeconds: Int? = nil
  var signatures: [Int]? = nil
  /// Recorded RMS envelope, quantized off-device during the content import.
  var previewPeaks: Data? = nil
  var durationText: String {
    let seconds = max(0, lengthSeconds ?? ((beats.last ?? 0) / 1000))
    return String(format: "%d:%02d", seconds / 60, seconds % 60)
  }
  func intensityLabel(_ instrument: Int) -> String {
    // Pack 0002 omits this field entirely, and Ace of Spades has only one
    // tag. These are editorial group labels, independent of playable charts.
    guard intensity.indices.contains(instrument) else { return intensity.first ?? "Unrated" }
    return intensity[instrument]
  }
  var preview: SongPreview {
    SongPreview(id: id, startMS: demoStartMS, lengthMS: demoLengthMS)
  }
}

struct SongSearch {
  private let words: [String]
  static func normalized(_ s: String) -> String {
    s.folding(
      options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive],
      locale: Locale(identifier: "en_US_POSIX")
    )
    .filter { $0.isLetter || $0.isNumber }
  }
  init(_ query: String) {
    words = query.split(whereSeparator: \.isWhitespace).map { Self.normalized(String($0)) }
      .filter { !$0.isEmpty }
  }
  func matches(_ s: Song) -> Bool {
    if words.isEmpty { return true }
    let haystack = Self.normalized(s.title) + " " + Self.normalized(s.artist)
    return words.allSatisfy { haystack.contains($0) }
  }
}

// The start position is song-specific in both core and expansion Songlist.igx.
struct SongPreview: Equatable {
  let id: String
  let startMS, lengthMS: Int
  func interval(duration: TimeInterval) -> Range<TimeInterval>? {
    let start = Double(startMS) / 1000
    let end = min(duration, start + Double(lengthMS) / 1000)
    return start >= 0 && end > start ? start..<end : nil
  }
}
// One 64-bit value in memory and on disk. Time and duration stay in
// integer milliseconds. No rounding to display frames or musical ticks.
struct Note: Equatable, Sendable {
  let packed: UInt64
  init(packed: UInt64) { self.packed = packed }
  init(_ raw: [Int]) {
    precondition(
      raw.count == 4 && UInt32(exactly: raw[0]) != nil && UInt16(exactly: raw[1]) != nil
        && UInt8(exactly: raw[2]) != nil && UInt8(exactly: raw[3]) != nil)
    packed =
      UInt64(raw[0]) | (UInt64(raw[1]) << 32) | (UInt64(raw[2]) << 48) | (UInt64(raw[3]) << 56)
  }
  var time: Int { Int(packed & 0xFFFF_FFFF) }
  var length: Int { Int((packed >> 32) & 0xFFFF) }
  var mask: Int { Int((packed >> 48) & 0xFF) }
  var flags: Int { Int(packed >> 56) }
  var direction: Int { flags & 8 != 0 ? -1 : flags & 16 != 0 ? 1 : 0 }
  // The same chord is inspected for its line, gem and input at up to
  // 120 Hz. Share the 16 immutable four-lane combinations between notes.
  private static let laneTable = (0..<16).map { bits in
    (0..<4).filter { bits & (1 << $0) != 0 }
  }
  var lanes: [Int] { Self.laneTable[mask & 15] }
  var slide: Bool { flags & 64 != 0 }
  var leadingLane: Int {
    direction < 0 ? Int.bitWidth - 1 - mask.leadingZeroBitCount : mask.trailingZeroBitCount
  }
  var trailingLane: Int {
    direction < 0 ? mask.trailingZeroBitCount : Int.bitWidth - 1 - mask.leadingZeroBitCount
  }
}

// 0xd6fe8 initializes the integer capacity. Channel 13 (0x8f284)
// credits full phrases and timed contacts. A beat costs one 32nd of a
// full meter on every 4/4 chart (0xd9eb4), even across tempo changes.
struct StarPowerMeter {
  static let capacity = 8192
  private(set) var units = 0
  private(set) var earned = 0
  private(set) var phrases = 0
  private(set) var fills = 0
  private(set) var active = false
  var ready: Bool { !active && units >= Self.capacity / 2 }
  var percent: Int { units * 100 / Self.capacity }

  mutating func award(_ amount: Int) {
    guard amount > 0 else { return }
    // Notification 7 precedes saturation in the original (0xda050).
    earned += amount
    if units < Self.capacity && units + amount >= Self.capacity { fills += 1 }
    units = min(Self.capacity, units + amount)
  }
  mutating func phrase() {
    phrases += 1
    award(Self.capacity / 4)
  }
  mutating func credit(_ ms: Int, moving: Bool) {
    award(Self.capacity * ms / (moving ? 15_000 : 30_000))
  }
  mutating func activate() {
    if ready { active = true }
  }
  mutating func beat() {
    guard active else { return }
    units = max(0, units - Self.capacity / 32)
    if units == 0 { active = false }
  }

  // The legacy listener rounds each update down. Accumulate at the
  // original 30 Hz independently of rendering and touch sample rates.
  // A 33 or 34 ms tick earns the same integer value in either mode.
  private var segmentMS = 0
  private var segmentMoving = false
  private var ticks: Int { (segmentMS * 30 + 29) / 1000 }
  mutating func accumulate(_ ms: Int, moving: Bool) {
    guard ms > 0 else { return }
    if segmentMoving != moving {
      settle()
      segmentMoving = moving
    }
    let before = ticks
    segmentMS += ms
    let count = ticks - before
    if count > 0 {
      let step = Self.capacity * 33 / (moving ? 15_000 : 30_000)
      award(count * step)
    }
  }
  mutating func settle() {
    let remainder = segmentMS - ticks * 1000 / 30
    if remainder > 0 { credit(remainder, moving: segmentMoving) }
    segmentMS = 0
  }
}

/// Animation anchors only. The score and input logic always see the current
/// streak and exact meter units. Rendering can sample these on either display
/// clock without advancing the simulation or allocating one tween per hit.
struct GaugeEvents {
  struct Ramp {
    let at: Int
    let from: Double
    let target: Int
    let duration: Double

    static let empty = Ramp(at: -1000, from: 0, target: 0, duration: 100)

    func progress(_ time: Double) -> Double {
      min(1, max(0, (time - Double(at)) / duration))
    }
    func value(_ time: Double) -> Double {
      from + (Double(target) - from) * progress(time)
    }
  }

  struct Release {
    let at, level: Int
    let amount: Double
    let powered, promoted: Bool
  }

  private(set) var row = Ramp.empty
  private(set) var energy = Ramp.empty
  private(set) var release: Release?
  private(set) var energyBlinkAt = -1000
  private(set) var gaining = false
  var powerEndedAt = -1000

  static func count(_ streak: Int, level: Int) -> Int {
    level == 4 ? 10 : min(10, max(0, streak - (level - 1) * 10))
  }

  mutating func note(
    _ streak: Int, from level: Int, to next: Int, powered: Bool, at time: Int
  ) {
    // At 4x every later hit lights the top collar. It must not restart
    // the sweep already filling the last bank.
    if next == 4 && level == next { return }
    let amount = row.value(Double(time))
    let handoff = level != next || streak == 0
    if handoff {
      release = Release(
        at: time, level: level, amount: amount, powered: powered, promoted: streak > 0)
    }
    row = Ramp(
      at: time, from: handoff ? 0 : amount, target: Self.count(streak, level: next),
      duration: next == 4 ? 160 : 100)
  }

  mutating func charge(_ units: Int, at time: Int) {
    guard units != energy.target else { return }
    // A held note can add charge every 33 ms. Pick up the light where
    // it actually was when the new event arrived, even between frames.
    let from = energy.value(Double(time))
    let delta = units - energy.target
    let phrase = delta >= StarPowerMeter.capacity / 4
    // Reserve the accent for phrases, beat costs and the end stops.
    // Continuous whammy credit moves the steady tip without flashing at 30 Hz.
    if abs(delta) >= StarPowerMeter.capacity / 32 || units == StarPowerMeter.capacity {
      energyBlinkAt = time
      gaining = delta > 0
    }
    energy = Ramp(at: time, from: from, target: units, duration: phrase ? 160 : 100)
  }
}

/// Descriptive feedback only. Keep the input path allocation-free and don't
/// mix the completion time of a gesture with the onset of a single tap.
struct TapTiming {
  static let tolerance = 30
  private(set) var early = 0, centered = 0, late = 0
  private var sum = 0
  var count: Int { early + centered + late }
  var mean: Int? { count == 0 ? nil : Int((Double(sum) / Double(count)).rounded()) }

  mutating func record(_ delta: Int) {
    sum += delta
    if delta < -Self.tolerance { early += 1 }
    else if delta > Self.tolerance { late += 1 }
    else { centered += 1 }
  }
}

struct RoundState {
  let notes: [Note]
  var cursor = 0, streak = 0, best = 0, hits = 0
  private(set) var meter = StarPowerMeter()
  var energy: Int { meter.active ? 0 : meter.percent }
  var energyEarned: Int { meter.earned * 100 / StarPowerMeter.capacity }
  // Keep the sub-five remainder between updates. The ARM score display
  // at 0x72000 rounds the running accumulator down to multiples of five.
  var points = 0
  var score: Int {
    get { points / 5 * 5 }
    set { points = newValue }
  }
  var down = 0, partial = 0, held = [Int: Int]()
  // State 4 (0xef06c) separates a valid start from a finished gesture.
  // Releasing an incomplete chord or arrow sends event 15 immediately.
  var pendingStrum = false
  var pendingInput: Bool { pendingStrum || partial != 0 }
  var lastTime = 0, flash = -1000, missed = -1000
  private(set) var gauges = GaugeEvents()
  var streakShownAt = -1000, streakLostAt = -1000
  var chargedAt = -1000, activatedAt = -1000
  var activationCount = 0, bestMultiplier = 1
  // Channel 11 keeps one accepted sustain (+0x262) and a separate
  // contact state (+0x261). A chord has one score cursor for all strings.
  struct Sustain {
    let start, end, deadline, mask, strings: Int
    var paid = 0
    init(_ n: Note, nextTime: Int?, early: Int) {
      start = n.time
      end = n.time + n.length
      // 0x1efd8..0x1f020 subtracts the current note's early window
      // from the next onset. Its type may differ from the following one.
      deadline = min(end, (nextTime ?? (end + early)) - early)
      mask = n.direction == 0 ? n.mask : 1 << n.trailingLane
      strings = (n.mask & 15).nonzeroBitCount
    }
    func includes(_ lane: Int) -> Bool { mask & (1 << lane) != 0 }
  }
  private(set) var sustain: Sustain?
  // A scored cap can still be on screen after the next window opens.
  private(set) var resolvedTails: [Int: Int] = [:]
  // Visual only. Record a completed contact at the chart end, even when
  // the next scoring window opened early. Letting go early leaves no light.
  private(set) var completedStrings = SIMD4<Int>(repeating: -1000)
  var abandoned: [Int: Int] = [:]
  var outgoingCaps: [Int: Int] = [:]
  // Judgement can close several notes before their sprites reach the
  // glass. Indices here are render-only and never enter hit testing.
  private(set) var departingNotes: [Int] = []
  var swingEnds: [Int: Int] = [:]
  var swingBegan: [Int: Int] = [:]
  var swingDirection: [Int: Int] = [:]
  var holdStart: Int { sustain?.start ?? 0 }
  var wrongTaps = 0, missMask = 0, sustainPoints = 0
  var heldMS = 0, whammyMS = 0, sustainHits = 0, whammyHits = 0
  var lastHitIndex = -1, lastWhammyIndex = -1
  var missedNotes: Int { cursor - hits }
  // Faults drive feedback. Accuracy uses missedNotes and keeps its own
  // denominator, even when one wrong press and one timeout refer to one gem.
  private(set) var faults = 0
  // Channel 11 controls the mix separately from streaks (0x3248).
  // 3, 8, 9 and 15 enable the filter. 1, 2 and 12 clear it.
  private(set) var damped = false
  private(set) var faultedIndex = -1
  var whammying: Bool { swingEnds.values.contains { $0 > lastTime } }
  struct Hit {
    let time, mask, direction: Int
    let star, blue: Bool
    // Preserve the gesture that caused the flash after the cursor moves.
    // The mask alone cannot distinguish a tap, slide and held note.
    var sustain = false
    var slide = 0
    // Keep the packed chart head for rendering after judgement. Its time
    // may differ from the touch time by a whole early/late input window.
    var head: Note?
  }
  private func slideDirection(_ n: Note, movement: Int) -> Int {
    if movement != 0 { return movement.signum() }
    guard cursor > 0 else { return 1 }
    return n.leadingLane < notes[cursor - 1].trailingLane ? -1 : 1
  }
  var effects: [Hit] = []
  private(set) var timing = TapTiming()
  var tapHits = 0, strumHits = 0, slideHits = 0, chordHits = 0, accentHits = 0
  var phraseOK = true
  var powered: Bool { meter.active }
  // Both the standalone calculator (0x120e0) and the score controller
  // (0x1edec) compare the streak to 11, 21 and 31, then double for power.
  var normalMultiplier: Int { min(4, 1 + max(0, streak - 1) / 10) }
  var multiplier: Int { normalMultiplier * (powered ? 2 : 1) }
  var accuracy: Int { hits * 100 / max(1, notes.count) }
  var currentAccuracy: Int { hits * 100 / max(1, cursor) }
  // Match the single-precision thresholds and interpolation in 0xd9628
  // and 0x72000. Replacing these with integer percentage comparisons
  // changes the second-star boundary in Laredo (Hard bass).
  private static let scoreThresholds: [Float] = [0.07, 0.18, 0.32, 0.49, 0.70]
  private static let trainingThresholds: [Float] = [20, 40, 60, 80, 95]
  private static func progress(_ value: Int, base: Int, thresholds: [Float]) -> Float {
    let points = Float(max(0, value))
    var previous: Float = 0
    for i in thresholds.indices {
      let next = Float(base) * thresholds[i]
      if points < next {
        let fraction = (points - previous) / (next - previous)
        return Float(i) + fraction
      }
      previous = next
    }
    return Float(thresholds.count)
  }
  static func rating(for score: Int, base: Int) -> Int {
    guard base > 0 else { return 0 }
    return Int(progress(score, base: base, thresholds: scoreThresholds))
  }
  var starProgress: Float {
    if baseScore == 0 {
      return Self.progress(accuracy, base: 1, thresholds: Self.trainingThresholds)
    }
    return Self.progress(score, base: baseScore, thresholds: Self.scoreThresholds)
  }
  var stars: Int { Int(starProgress) }
  // 0x43d90 draws ten partial phases and the *last* frame of the
  // 12-frame clip when complete. The last partial is frame 9.
  var starSteps: Int {
    let progress = starProgress
    let full = Float(Int(progress))
    let pending = (progress - full) * 10
    return Int(full * 10 + pending)
  }
  static func starFrame(_ index: Int, steps: Int) -> Int {
    let relative = steps - index * 10
    return relative >= 10 ? 11 : max(0, relative)
  }
  func starFrame(_ index: Int) -> Int { Self.starFrame(index, steps: starSteps) }
  var difficulty = 0
  var beats: [Int] = [], baseScore = 0, beatIndex = 0
  var travelMS: Int { [2000, 1700, 1300, 1100][difficulty] }
  // Rendering only. Keep missed artwork far enough past the strike plane
  // to clear even the highest grip. Input windows remain chart-defined.
  private var departureMS: Int { travelMS * 2 / 5 }
  private(set) var powerBeatIndex = 0
  enum PowerSequence {
    static let intro = 660, poses = 4, poseDuration = 1200, lightInterval = 2000
    static let end = intro + poses * poseDuration
  }
  var powerSlide: Int? {
    guard powered && activatedAt >= 0 else { return nil }
    let elapsed = lastTime - activatedAt
    guard (PowerSequence.intro..<PowerSequence.end).contains(elapsed) else { return nil }
    return (elapsed - PowerSequence.intro) / PowerSequence.poseDuration
  }
  mutating func addEnergy(_ amount: Int) {
    guard amount > 0 else { return }
    let wasReady = meter.ready
    if amount == 25 {
      meter.phrase()
    } else {
      meter.award((amount * StarPowerMeter.capacity + 99) / 100)
    }
    gauges.charge(meter.units, at: lastTime)
    if !wasReady && meter.ready { chargedAt = lastTime }
  }
  var lastMask = 0
  // SystemData.igx tapWindow and strumWindow in milliseconds.
  private static let tapEarly = [175, 200, 190, 150]
  private static let tapLate = [175, 200, 190, 175]
  private static let strumWindow = [225, 250, 240, 200]
  func window(_ n: Note, early: Bool) -> Int {
    if n.direction != 0 { return Self.strumWindow[difficulty] }
    return (early ? Self.tapEarly : Self.tapLate)[difficulty]
  }
  // 0x1ef84 and 0x29414 cap the late edge at 75% of the interval
  // to the next gem, regardless of lanes. The comparison at 0xef0cc
  // still accepts the boundary itself, including on an incomplete chord.
  func deadline(at index: Int) -> Int {
    let n = notes[index]
    let late = window(n, early: false)
    guard index + 1 < notes.count else { return n.time + late }
    return n.time + min(late, (notes[index + 1].time - n.time) * 3 / 4)
  }
  // Look ahead without consuming a note. More than one boundary can be
  // crossed by the same sampled movement, each at a different time.
  func candidate(at time: Int) -> Note? {
    var index = cursor
    while index < notes.count, deadline(at: index) < time { index += 1 }
    return index < notes.count ? notes[index] : nil
  }
  mutating func activate() {
    guard meter.ready else { return }
    activatedAt = lastTime
    meter.activate()
    // 0x42774..0x42878 posts the beat as its marker enters the neck.
    // The strict comparison is against chart time plus travel (0xc543c).
    powerBeatIndex = beatIndex
    while powerBeatIndex < beats.count && beats[powerBeatIndex] < lastTime + travelMS {
      powerBeatIndex += 1
    }
    activationCount += 1
    bestMultiplier = max(bestMultiplier, multiplier)
  }
  private var nextPowerBeat: Int? {
    // Synthetic practice boards without a chart use 120 bpm.
    if beats.isEmpty { return activatedAt + 500 * (powerBeatIndex + 1) }
    guard powerBeatIndex < beats.count else { return nil }
    return beats[powerBeatIndex] - travelMS + 1
  }
  mutating func breakStreak(at time: Int) {
    faults += 1
    damped = true
    if streak > 0 {
      gauges.note(0, from: normalMultiplier, to: 1, powered: powered, at: time)
    }
    if streak >= 10 { streakLostAt = time }
    streak = 0
    missed = time
  }
  mutating func missPending(at time: Int) {
    let note = notes[cursor]
    if time - note.time <= departureMS { departingNotes.append(cursor) }
    // The catcher judges the head. The line still scrolls to the end of
    // the chart event in the disabled (grey) state. It is not a released
    // scored hold, and must never grant a second attempt at the head.
    let end = note.time + note.length
    if note.length > 0, time - end <= 350 {
      for lane in note.lanes where note.direction == 0 || lane == note.trailingLane {
        guard held[lane] == nil else { continue }
        if end > time { abandoned[lane] = end } else { outgoingCaps[lane] = end }
      }
    }
    if note.flags & 1 != 0 { phraseOK = false }
    if note.flags & 2 != 0 { phraseOK = true }
    // At 0xef724 a bad strike sets the per-note flag at +0x28f. Both
    // timeout paths (0x1f0a4 and 0xef7c0) suppress a second miss event.
    if faultedIndex != cursor {
      if pendingInput { wrongTaps += 1 }
      breakStreak(at: time)
      missMask = note.mask
    }
    partial = 0
    pendingStrum = false
    cursor += 1
  }
  mutating func stray(_ lane: Int, at time: Int) {
    wrongTaps += 1
    partial = 0
    pendingStrum = false
    if cursor < notes.count {
      let candidate = notes[cursor]
      if abs(candidate.time - time) <= window(candidate, early: time < candidate.time) {
        faultedIndex = cursor
        if candidate.flags & 1 != 0 { phraseOK = false }
      } else if cursor > 0 && notes[cursor - 1].flags & 3 == 1 {
        // State 2 retains the previous star flag until the next window
        // (0x25630). Event 11 invalidates this phrase even between heads.
        phraseOK = false
      }
    }
    breakStreak(at: time)
    missMask = 1 << lane
  }
  mutating func wiggle(_ lane: Int, at time: Int, direction: Int = 1) {
    guard let end = held[lane], end > time else { return }
    if (swingEnds[lane] ?? 0) <= time { swingBegan[lane] = time }
    // State 4 (0x79c4) allows 250 ms without another qualifying movement.
    swingEnds[lane] = min(end, time + 250)
    swingDirection[lane] = direction
    if lastHitIndex != lastWhammyIndex {
      whammyHits += 1
      lastWhammyIndex = lastHitIndex
    }
  }
  mutating func advance(_ time: Int, inputLag: Int = 0) {
    guard time >= lastTime else { return }
    // Split a late frame at every musical pulse. Neither a sustain nor
    // a stalled renderer can extend the multiplier past the last beat.
    while powered, let next = nextPowerBeat, next <= time {
      if next > lastTime { advancePart(next, inputLag: inputLag) }
      meter.beat()
      gauges.charge(meter.units, at: next)
      if !powered { gauges.powerEndedAt = next }
      powerBeatIndex += 1
    }
    advancePart(time, inputLag: inputLag)
  }
  private mutating func advancePart(_ time: Int, inputLag: Int) {
    while beatIndex + 1 < beats.count && beats[beatIndex + 1] <= time { beatIndex += 1 }
    for (lane, end) in resolvedTails where end <= time {
      completedStrings[lane] = end
      resolvedTails[lane] = nil
    }
    // The head is a separate controller update. A coalesced touch and
    // a display tick with the same timestamp cannot pay a short tail
    // immediately, even when the next window already overlaps it.
    if var line = sustain, time > lastTime {
      if !held.isEmpty {
        // 0xf0068 starts the contact clock at the accepted touch. The
        // score clock below still starts at the chart's note onset.
        let start = lastTime
        let until = min(time, line.deadline)
        let heldFor = max(0, until - start)
        let movingFor = max(0, min(until, swingEnds.values.max() ?? 0) - start)
        heldMS += heldFor
        whammyMS += movingFor
        let wasReady = meter.ready
        meter.accumulate(movingFor, moving: true)
        meter.accumulate(heldFor - movingFor, moving: false)
        gauges.charge(meter.units, at: time)
        if !wasReady && meter.ready { chargedAt = time }
      }
      // Event 4 continues while the head is valid, including between
      // release (6) and re-entry (5). On success, 0xef408 posts the
      // original duration. 0x26cd8 charges only the new 20 ms units.
      let finished = time > line.deadline || time >= line.end
      let steps = max(0, (finished ? line.end : time) - line.start) / 20
      let change = (steps - line.paid) * multiplier * line.strings
      sustainPoints += change
      points += change
      line.paid = steps
      if finished {
        if !held.isEmpty {
          for lane in 0..<4 where line.includes(lane) {
            if line.end > time { resolvedTails[lane] = line.end }
            else { completedStrings[lane] = line.end }
          }
        }
        // lastTime still names the previous tick. Both the whole ticks
        // above and the final fraction belong to this animation instant.
        finishHold(at: time)
      } else {
        sustain = line
      }
    }
    for (lane, end) in abandoned where end <= time {
      outgoingCaps[lane] = end
      abandoned[lane] = nil
    }
    for (lane, end) in outgoingCaps where time - end > departureMS { outgoingCaps[lane] = nil }
    if let first = departingNotes.first, time - notes[first].time > departureMS {
      let cutoff = time - departureMS
      let chart = notes
      departingNotes.removeAll { chart[$0].time < cutoff }
    }
    if let first = effects.first, time - first.time > 500 {
      effects.removeAll { time - $0.time > 500 }
    }
    lastTime = time
    expire(before: time - inputLag, feedbackAt: time)
  }
  private mutating func expire(before sample: Int, feedbackAt time: Int) {
    while cursor < notes.count && deadline(at: cursor) < sample {
      missPending(at: time)
    }
  }
  private mutating func clearContact(_ lane: Int) {
    held[lane] = nil
    swingEnds[lane] = nil
    swingBegan[lane] = nil
    swingDirection[lane] = nil
  }
  private mutating func finishHold(at time: Int) {
    settleEnergy(at: time)
    sustain = nil
    for lane in held.keys { clearContact(lane) }
  }
  private mutating func settleEnergy(at time: Int) {
    let wasReady = meter.ready
    meter.settle()
    gauges.charge(meter.units, at: time)
    if !wasReady && meter.ready { chargedAt = time }
  }
  func beamEnd(_ lane: Int) -> Int? {
    if let line = sustain, !held.isEmpty, line.includes(lane) { return line.end }
    return resolvedTails[lane]
  }
  mutating func release(_ lane: Int) {
    down &= ~(1 << lane)
    partial &= down
    guard held[lane] != nil else { return }
    clearContact(lane)
    if held.isEmpty, let line = sustain, line.end > lastTime {
      settleEnergy(at: lastTime)
      // 0xeec64 clears contact only. The tail turns grey, energy stops,
      // and the note is still eligible for score until its deadline.
      for l in 0..<4 where line.includes(l) { abandoned[l] = line.end }
    }
  }
  // Returns true if the contact was handled by an existing sustain.
  @discardableResult
  mutating func continueHold(_ lane: Int, at time: Int) -> Bool {
    guard let line = sustain else { return false }
    if held.isEmpty && !line.includes(lane) {
      // 0xeec84 clears the second flag only on a wrong re-entry.
      // Event 9 breaks the streak and darkens the mix, with no second head.
      finishHold(at: lastTime)
      wrongTaps += 1
      breakStreak(at: time)
      missMask = 1 << lane
      return true
    }
    for l in 0..<4 where line.includes(l) { abandoned[l] = nil }
    held[lane] = line.end
    down |= 1 << lane
    return true
  }
  mutating func liftAll() {
    for lane in 0..<4 where held[lane] != nil { release(lane) }
    // A transport reset sends 8 followed by 12 (0xef360).
    finishHold(at: lastTime)
    damped = false
    down = 0
    partial = 0
    pendingStrum = false
  }
  // Display ticks wait for delayed UIKit events. A real sample uses its
  // own timestamp even when the audio clock has already advanced farther.
  mutating func prepare(at time: Int) {
    if time < lastTime {
      expire(before: time, feedbackAt: time)
    } else {
      advance(time)
    }
  }
  // A movement can complete a strum or follow a slide without another tap.
  mutating func press(_ lane: Int, at time: Int, movement: Int = 0, contacts: Int? = nil) {
    guard (0..<4).contains(lane) else { return }
    prepare(at: time)
    let bit = 1 << lane
    down |= bit
    if sustain != nil {
      if movement == 0 { continueHold(lane, at: time) }
      return
    }
    // The opening wait (0xeef5c) allows the finger to rest on the pad.
    // State 2 (0x254dc) rejects early presses between notes. State 6
    // ignores contacts once the last playable event has ended.
    guard cursor < notes.count else { return }
    let n = notes[cursor]
    guard abs(n.time - time) <= window(n, early: time < n.time) else {
      if movement == 0 && cursor > 0 { stray(lane, at: time) }
      return
    }
    if n.direction != 0 {
      guard movement == n.direction, n.mask & bit != 0 else { return }
    } else if n.mask != 16 {
      guard movement == 0 || n.slide else { return }
      let active = contacts ?? (partial | bit)
      guard active & ~n.mask == 0 else {
        if movement == 0 {
          stray(lane, at: time)
        }
        return
      }
      partial = active
      guard partial == n.mask else { return }
    }
    if n.length > 0 {
      sustainHits += 1
      let next = cursor + 1 < notes.count ? notes[cursor + 1].time : nil
      let line = Sustain(n, nextTime: next, early: window(n, early: true))
      sustain = line
      for l in 0..<4 where line.includes(l) || (n.mask == 16 && l == lane) {
        resolvedTails[l] = nil
        abandoned[l] = nil
        outgoingCaps[l] = nil
        held[l] = line.end
      }
    }
    if n.flags & 2 != 0 {
      if phraseOK { addEnergy(25) }
      phraseOK = true
    }
    // 0x2182c tests all five bits, including each string in an arrow.
    points += 50 * multiplier * n.mask.nonzeroBitCount
    lastHitIndex = cursor
    damped = false
    let previousLevel = normalMultiplier
    streak += 1
    gauges.note(streak, from: previousLevel, to: normalMultiplier, powered: powered, at: time)
    if streak == 10 { streakShownAt = time }
    hits += 1
    if n.direction != 0 {
      strumHits += 1
    } else if n.slide && movement != 0 {
      slideHits += 1
    } else if n.mask == 16 {
      accentHits += 1
    } else if n.mask.nonzeroBitCount > 1 {
      chordHits += 1
    } else {
      tapHits += 1
      if !n.slide { timing.record(time - n.time) }
    }
    bestMultiplier = max(bestMultiplier, multiplier)
    best = max(best, streak)
    effects.append(
      Hit(
        time: time, mask: n.mask, direction: n.direction,
        star: n.flags & 1 != 0, blue: powered, sustain: n.length > 0,
        slide: n.slide ? slideDirection(n, movement: movement) : 0, head: n))
    lastMask = n.mask
    flash = time
    cursor += 1
    partial = 0
    pendingStrum = false
  }
}

// The grey track is the elapsed time. Only its played fraction can turn gold.
// These are the integer operations in the original in-game display update.
struct PlayMeter: Equatable, Sendable {
  let elapsed, gold, remaining: Int
  init(round r: RoundState, durationMS: Int) {
    let duration = max(1, durationMS)
    let time = min(max(0, r.lastTime), duration)
    elapsed = time * 228 / duration
    // The marker is drawn above the rail, so it needs no reserved tail.
    // The gold portion represents accuracy within the elapsed portion.
    gold = min(elapsed, elapsed * r.hits / max(1, r.cursor))
    remaining = (duration - time) / 1000
  }
  var countdown: String { String(format: "-%d:%02d", remaining / 60, remaining % 60) }
}
