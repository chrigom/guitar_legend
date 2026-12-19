import SwiftUI

struct Highway: View {
  @Environment(\.quietStage) private var quiet
  @Environment(\.colorSchemeContrast) private var contrast
  let r: RoundState
  var rise: CGFloat = 0
  var projected: Double?
  var lift: CGFloat = 0
  var intro: Int?
  var body: some View {
    Canvas { context, size in
      guard size.width > 0 else { return }
      let scale = size.width / 320
      context.scaleBy(x: scale, y: scale)
      let entrance = OpeningSweep.rise(intro, height: size.height / scale, quiet: quiet)
      context.translateBy(x: 0, y: size.height / scale - 480 - lift + rise + entrance)
      // Extend the distant part of the neck above the strike line. The
      // camera projects the buttons and all impacts into the same space.
      let top = HighwayPainter.horizon(size.height / scale, lift: lift)
      HighwayPainter(
        r: r, top: top, projected: projected, lift: lift, reduceMotion: quiet,
        increasedContrast: contrast == .increased, intro: intro)
        .draw(in: HighwayOutput(canvas: context))
    }
  }
}

struct SustainPulse {
  let width: CGFloat
  let alpha: Double
  init(age: Double) {
    let phase = max(0, age).truncatingRemainder(dividingBy: 300) / 300
    width = phase
    alpha = 1 - phase
  }
}

/// Sample the original 33 ms frames on the display's music clock. Frame
/// zero follows the last frame, including on fractional refresh boundaries.
private struct SustainFrames {
  let first, second: Int
  let weight: Double
  init(_ ms: Double, count: Int, cycleOffset: Double = 0) {
    let phase = max(0, ms) / 33 + cycleOffset * Double(count)
    let whole = Int(phase)
    first = whole % count
    second = (first + 1) % count
    weight = phase - Double(whole)
  }
}

struct HighwayPainter {
  let r: RoundState
  let colors = ["Green", "Red", "Yellow", "Blue"]
  var now: Int { r.lastTime }
  var travel: CGFloat { CGFloat(r.travelMS) }
  let target = FretLayout.center
  let top: CGFloat
  var projected: Double? = nil
  var lift: CGFloat = 0
  var contactLights = true
  var reduceMotion = false
  var increasedContrast = false
  var intro: Int?
  var bottom: CGFloat { 480 + lift }
  static func horizon(_ height: CGFloat, lift: CGFloat) -> CGFloat {
    146 - min(170, max(0, height - 423 - lift) * 0.68)
  }
  var drawTime: Double { projected ?? Double(now) }

  // One pinhole projection for the lane centres, heads, tails and hit line.
  // Both axes divide by the same depth. Continue to project below the pad.
  private let depth = FretProjection.depth
  private func w(_ progress: CGFloat) -> CGFloat { depth - (depth - 1) * progress }
  func y(_ t: Int) -> CGFloat {
    let fraction = min(1.40, max(0, 1 - CGFloat(Double(t) - drawTime) / travel))
    return top + (target - top) * fraction / w(fraction)
  }
  func scale(_ py: CGFloat) -> CGFloat {
    1 + (py - target) * FretProjection.gradient(top)
  }
  func x(_ lane: Int, _ py: CGFloat) -> CGFloat {
    160 + (FretLayout.x(lane) - 160) * scale(py)
  }

  // An accepted head carries the light up to the exact chart crossing.
  // Time for sparks, flames and the ring advances together, without a
  // second ignition when the light reaches the socket.
  struct Impact {
    let age: Double
    let y, scale: CGFloat
    let opacity: Double
  }
  func contactY(_ due: Int) -> CGFloat {
    drawTime < Double(due) ? y(due) : target
  }
  private func phase(_ time: Int, due: Int) -> Double {
    let dt = drawTime - Double(time)
    let lead = Double(max(0, due - time))
    guard lead > 0 else { return dt }
    // Preserve the bright attack until contact, even at the 250 ms limit.
    return min(dt, lead) * 55 / (55 + lead) + max(0, dt - lead)
  }
  func impact(at time: Int, due: Int? = nil) -> Impact? {
    let beat = due ?? time
    let age = phase(time, due: beat)
    let duration = reduceMotion ? 150.0 : 260.0
    guard age >= 0, age < duration else { return nil }
    let fade = min(1, (1 - age / duration) / 0.70)
    let py = contactY(beat)
    return Impact(age: age, y: py, scale: scale(py), opacity: fade * fade * (3 - 2 * fade))
  }

  // Clip in homogeneous coordinates. A previous note can already be
  // behind the projection plane. Never pin just one coordinate of the line.
  func slideEnd(_ previous: Note, _ lane: Int, _ nextY: CGFloat, _ nextLane: Int, held: Bool)
    -> CGPoint?
  {
    let cutoff: CGFloat = held ? target : bottom + 32
    guard nextY < cutoff else { return nil }
    let progress = max(0, 1 - CGFloat(Double(previous.time) - drawTime) / travel)
    let weight = w(progress)
    let yW = top * weight + (target - top) * progress
    let xW = 160 * weight + (FretLayout.x(lane) - 160)
    if yW <= cutoff * weight, weight > 0 {
      return CGPoint(x: xW / weight, y: yW / weight)
    }
    let base = x(nextLane, nextY)
    let t = (cutoff - nextY) / max(0.00001, yW - nextY * weight)
    return CGPoint(x: base + (xW - base * weight) * t, y: cutoff)
  }

  func draw(in ctx: HighwayOutput) {
    ctx.shadow(
      top: top, target: target,
      shade: increasedContrast ? FretLayout.contrastNeckShade : FretLayout.neckShade)
    let opening = reduceMotion ? nil : OpeningSweep(intro)
    let powered = r.powered
    let extent = (target - top) * FretProjection.depth / CGFloat(FretProjection.pitch)
    let neck = FretProjection(x: 160, y: target, top: top, length: extent)
    ctx.mesh(FretInstance(kind: .neck, projection: neck))
    if powered { drawPower(ctx) }
    for t in r.beats.dropFirst(r.beatIndex + 1).prefix(while: { $0 <= now + Int(travel) }) {
      let py = y(t)
      let approach = max(0, min(1, (drawTime + Double(travel) - Double(t)) / 250))
      ctx.mesh(
        FretInstance(
          kind: .fret, projection: FretProjection(x: 160, y: py, top: top),
          tint: powered ? [0.01, 0.56, 0.64] : .zero, opacity: Float(approach)))
    }
    ctx.fretSurface(top: top)
    for side: CGFloat in [-1, 1] {
      let mount = FretProjection(
        x: 160 + side * FretLayout.bindingAxis, y: target, top: top, width: side)
      var reflection: SIMD3<Float> = powered ? [0.02, 0.82, 0.96] : .zero
      if !reduceMotion {
        let lane = side < 0 ? 0 : 3
        reflection += FretInstance.enamel(lane, powered: false) * (opening?.reflection(lane) ?? 0)
        let edge = 1 << lane
        for hit in r.effects where hit.mask == 16 || hit.mask & edge != 0 {
          guard let pose = impact(at: hit.time, due: hit.head?.time) else { continue }
          let reach = max(0, 1 - abs(target - pose.y) / 80)
          let flash = min(1, pose.age / 17) * max(0, 1 - pose.age / 185)
          let tint: SIMD3<Float> = hit.mask == 16 && !hit.blue
            ? [1, 0.47, 0.06] : FretInstance.enamel(lane, powered: hit.blue)
          reflection += tint * Float(reach * flash * 1.94)
        }
      }
      ctx.mesh(FretInstance(
        kind: .grip, projection: mount, tint: reflection))
    }
    drawGauges(ctx)
    drawGuides(ctx)
    for lane in 0..<4 {
      let pressed = r.down & (1 << lane) != 0
      let last = r.effects.last {
        $0.mask & (1 << lane) != 0 && Double(max($0.time, $0.head?.time ?? $0.time)) <= drawTime
      }
      let flash = last.map {
        Float(max(0, 1 - (drawTime - Double(max($0.time, $0.head?.time ?? $0.time))) / 70))
      } ?? 0
      // The glass catches a little of the adjacent lane light at rest.
      // Full brightness is reserved for an actual press or impact.
      let intensity: Float = pressed ? 1 : 0.16 + 0.84 * max(flash * flash, opening?.reflection(lane) ?? 0)
      let hue = FretInstance.enamel(lane, powered: r.powered) * intensity
      ctx.mesh(
        FretInstance(
          kind: .socket, projection: FretProjection(x: FretLayout.x(lane), y: target, top: top),
          tint: hue))
    }
    if r.energy >= 50 && !powered { drawStarButton(ctx) }
    drawLanes(ctx)
    opening?.draw(ctx, top: top)
    drawNotes(ctx, includeHits: true)
  }

  private func drawStarButton(_ ctx: HighwayOutput) {
    // Match the source poses (16, 30, 36, 33 points), then run two waves
    // in the original 990 ms cycle. Follow the audio clock between poses.
    let age = max(0, drawTime - Double(r.chargedAt))
    guard age > 0 else { return }
    let h: Double
    switch age {
    case ..<33: h = 16 * age / 33
    case ..<66: h = 16 + 14 * (age - 33) / 33
    case ..<99: h = 36 - 6 * pow((99 - age) / 33, 2)
    case ..<132: h = 36 - 3 * pow((age - 99) / 33, 2)
    default: h = 33
    }
    // Back-project the two hinges onto the fret plane. The front rim
    // stays registered to the sockets when the thumb height changes.
    let board = ctx.projected(at: target, top: top)
    func depth(_ y: CGFloat) -> CGFloat { target + (y - target) / scale(y) }
    let a = depth(385 - CGFloat(h))
    let b = depth(385)
    board.instrument(.starButton, in: CGRect(x: 5, y: a, width: 310, height: b - a))
    // Seat the foot just in front of the strip centre. The body and its
    // cap project back towards the horizon. Scale the footprint uniformly
    // during the reveal, including when a chart is projected between ticks.
    let center = 385 - CGFloat(h) * 0.5 + 2.0
    let rise = min(1, max(0, (age - 10) / 92))
    let size = CGFloat(rise * (2 - rise))
    if size > 0 {
      let mount = FretProjection(x: 160, y: center, top: top, width: size, length: size)
      ctx.mesh(FretInstance(kind: .powerKey, projection: mount, opacity: Float(min(1, rise * 2))))
    }
    guard age >= 264 else { return }
    let elapsed = (age - 264).truncatingRemainder(dividingBy: 990)
    let t = elapsed < 231 ? elapsed / 231 : (elapsed - 231) / 363
    guard t < 1 else { return }
    let radius = CGFloat(22 + (elapsed < 231 ? 20 : 26) * t)
    let wave = FretProjection(x: 160, y: center, top: top, width: radius, length: radius)
    ctx.mesh(
      FretInstance(
        kind: .powerWave, projection: wave,
        opacity: Float(min(1, t * 9) * (1 - t * t)), additive: true))
  }

  private func drawGuides(_ ctx: HighwayOutput) {
    for h: CGFloat in [399, 447.5] {
      for lane in 0..<4 {
        let color = FretInstance.enamel(lane, powered: r.powered)
        let p = FretProjection(x: x(lane, h), y: h, top: top)
        ctx.mesh(FretInstance(kind: .led, projection: p, tint: color))
      }
    }
    let accent: SIMD3<Float> = r.powered ? [0.02, 0.89, 0.95] : [1, 0.53, 0.006]
    for side: CGFloat in [-1, 1] {
      let p = FretProjection(
        x: 160 + side * (FretLayout.bindingAxis - 4.5), y: target + 1.5, top: top,
        width: side * 4.8, length: 13)
      ctx.mesh(FretInstance(kind: .signal, projection: p, tint: accent))
    }
  }

  private func drawPower(_ ctx: HighwayOutput) {
    let half = 2 * FretLayout.laneSpacing
    let extent = (target - top) * FretProjection.depth / CGFloat(FretProjection.pitch)
    for side: CGFloat in [-1, 1] {
      let p = FretProjection(
        x: 160 + side * half, y: target, top: top, width: -side, length: extent)
      ctx.mesh(
        FretInstance(kind: .energyRail, projection: p, tint: [0.02, 0.82, 0.96], additive: true))
    }

    // Keep the energized rails as a static state indicator in quiet mode.
    guard !reduceMotion else { return }
    // The pulse travels towards the sockets in 8 authored frames, the
    // broader wave rolls into the centre in 15. Use fractional audio time
    // and diffuse solids so the light has no stepped edges at 120 Hz.
    let ticks = max(0, (drawTime - Double(r.activatedAt)) / 33)
    let pulse = CGFloat(ticks.truncatingRemainder(dividingBy: 8) / 8)
    let wave = CGFloat(ticks.truncatingRemainder(dividingBy: 15) / 15)
    let span = FretSurface.top - top
    func bloom(
      _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ depth: CGFloat, _ intensity: CGFloat,
      _ tint: SIMD3<Float>
    ) {
      let p = FretProjection(
        x: x, y: y, top: top, width: w, length: depth / CGFloat(FretProjection.pitch))
      ctx.mesh(
        FretInstance(
          kind: .aura, projection: p, tint: tint, opacity: Float(intensity), additive: true))
    }
    let body = top + span * 0.68
    bloom(160, body, 96, span * 0.89, 0.12, [0.25, 1, 1])
    let y = top + span * (0.08 + pulse * 0.96)
    let radius = 24 + sin(pulse * CGFloat.pi) * 22
    let amount = pow(sin(pulse * CGFloat.pi), 2)
    let waveGain = pow(sin(wave * CGFloat.pi), 2)
    for side: CGFloat in [-1, 1] {
      let axisX = 160 + side * half * scale(y)
      bloom(axisX, y, radius, span * 0.41, amount * 0.84, [0.19, 1, 1])
      bloom(axisX, y, 12, span * 0.26, amount * 0.83, [0.79, 1, 1])
      let delta = half * (1 - 2 * wave)
      bloom(
        160 + side * delta * scale(body), body, 44, span * 0.90, waveGain * 0.18, [0.11, 0.97, 1])
    }

    // Keep each 240-point ribbon on the projected rail as the neck moves.
    let sy = span / 240
    let shear = half * FretProjection.gradient(top) * sy
    let distance = half * scale(FretSurface.top)
    let age = Int(ticks)
    let blend = ticks - Double(age)
    for side: CGFloat in [-1, 1] {
      var fx = ctx
      fx.additive = true
      fx.transform = CGAffineTransform(
        a: 1, b: 0, c: side * shear, d: sy, tx: 160 + side * distance, ty: FretSurface.top
      ).concatenating(ctx.transform)
      fx.sprite("StarPowerStars", age % 12, mirrored: side > 0, alpha: 1 - blend)
      fx.sprite("StarPowerStars", (age + 1) % 12, mirrored: side > 0, alpha: blend)
    }
  }

  func drawLanes(_ ctx: HighwayOutput) {
    for lane in 0..<4 {
      let bit = 1 << lane
      if now - r.missed < 165 && (r.missMask == 16 || r.missMask & bit != 0)
        && !r.effects.contains(where: { $0.time >= r.missed && $0.mask & bit != 0 })
      {
        let fade = 1 - Double(max(0, now - r.missed)) / 165
        ctx.mesh(
          FretInstance(
            kind: .miss, projection: FretProjection(x: x(lane, target), y: target, top: top),
            opacity: Float(fade)))
      }
      if let end = r.abandoned[lane] ?? r.outgoingCaps[lane] {
        // A busy window may expire while the head is still on the pad.
        // The disabled beam starts at that moving head until it exits.
        var start: CGFloat = bottom + 32
        for i in r.departingNotes.reversed() {
          let n = r.notes[i]
          if n.length > 0, n.time + n.length == end, n.mask & bit != 0 {
            start = min(start, y(n.time))
            break
          }
        }
        sustain(
          ctx, lane: lane, from: start, to: y(end), direction: 0, active: false, disabled: true)
      }
    }
    drawHeldStrings(ctx)
  }

  // The entire ribbon stays opaque until it has entered the glass.
  // Only the socket fades, starting at the exact end of the note.
  private static let decay = 72.0

  private func afterglow(_ lane: Int, finish: Int) -> Float {
    let t = (drawTime - Double(finish)) / Self.decay
    guard !reduceMotion, finish >= 0, t >= 0, t < 1 else { return 0 }
    let bit = 1 << lane
    if r.missed >= finish, r.missMask == 16 || r.missMask & bit != 0 { return 0 }
    if r.effects.contains(where: {
      max($0.time, $0.head?.time ?? $0.time) >= finish && ($0.mask == 16 || $0.mask & bit != 0)
    }) { return 0 }
    return Float(1 - t * t * (3 - 2 * t))
  }

  private func drawHeldStrings(_ ctx: HighwayOutput) {
    let fading = !reduceMotion && drawTime - Double(r.completedStrings.max()) < Self.decay
    guard r.sustain != nil || !r.resolvedTails.isEmpty || fading else { return }
    var centers = SIMD4<Double>(repeating: target)
    var levels = SIMD4<Float>.zero
    for lane in 0..<4 {
      let end = r.beamEnd(lane)
      guard let end, Double(end) > drawTime else {
        levels[lane] = afterglow(lane, finish: end ?? r.completedStrings[lane])
        continue
      }
      let py = r.sustain?.end == end ? contactY(r.holdStart) : target
      centers[lane] = py
      levels[lane] = 1
      sustain(ctx, lane: lane, from: py, to: y(end), direction: 0, active: true)
      guard !reduceMotion else { continue }
      let cx = x(lane, py)
      let s = scale(py)
      var spark = ctx.projected(at: py, top: top, upright: true)
      spark.additive = true
      spark.opacity *= min(1, (Double(end) - drawTime) / 60)
      let frames = SustainFrames(drawTime, count: 15, cycleOffset: Double(lane) / 4)
      spark.sprite(
        "GemSparkHighwayBlu", frames.first, x: cx, y: py + 3 * s, scale: 0.73,
        alpha: 0.72 * (1 - frames.weight))
      spark.sprite(
        "GemSparkHighwayBlu", frames.second, x: cx, y: py + 3 * s, scale: 0.73,
        alpha: 0.72 * frames.weight)
    }
    // Seat all the held strings in one instanced pass, in front of their
    // ribbons but behind the next playable notes and the initial strike.
    for lane in 0..<4 where levels[lane] > 0 {
      let py = centers[lane]
      let phase = reduceMotion ? 0 : sin(drawTime * 0.013 + Double(lane))
      let intensity = Float(1 + 0.09 * phase)
      ctx.mesh(FretInstance(
        kind: .sustainContact,
        projection: FretProjection(x: x(lane, py), y: py, top: top),
        tint: SIMD3<Float>(0.016, 0.79, 1) * intensity, opacity: levels[lane]))
    }
  }

  func drawSlide(_ ctx: HighwayOutput, _ i: Int, _ py: CGFloat) {
    guard i > 0, r.notes[i].slide else { return }
    let prev = r.notes[i - 1]
    let pitch = FretLayout.socketAspect
    for (lane, other) in zip(r.notes[i].lanes, prev.lanes) {
      guard let b = slideEnd(prev, other, py, lane, held: r.lastHitIndex == i - 1) else { continue }
      let a = CGPoint(x: x(lane, py), y: py)
      let sa = scale(a.y)
      let sb = scale(b.y)
      // Inverse projection gives an actual direction in the board plane.
      // Rotating the width in screen space makes a diagonal bend as it exits.
      let dx = (b.x - 160) / sb - (a.x - 160) / sa
      let dz = (b.y - a.y) / (pitch * sa * sb)
      let distance = hypot(dx, dz)
      guard distance > 0.001 else { continue }
      var floor = FretProjection(x: a.x, y: a.y, top: top, length: distance)
      floor.direction = [Float(dx / distance), Float(dz / distance)]
      ctx.mesh(
        FretInstance(
          kind: .link, projection: floor,
          tint: r.powered ? [0.07, 0.91, 1] : [0.98, 0.03, 1],
          opacity: Float(min(1, hypot(b.x - a.x, b.y - a.y) / 20)), additive: true))
    }
  }

  func sustain(
    _ ctx: HighwayOutput, lane: Int, from: CGFloat, to: CGFloat,
    direction: Int, active: Bool, disabled: Bool = false
  ) {
    guard from > to else { return }
    let type =
      disabled
      ? "GrayHighway"
      : (active || r.powered)
        ? "BluHighway"
        : direction != 0 ? (direction > 0 ? "StrumRight" : "StrumLeft") : colors[lane] + "Highway"
    let nearScale = scale(from)
    let farScale = scale(to)
    let near = CGPoint(x: x(lane, from), y: from)
    let far = CGPoint(x: x(lane, to), y: to)
    let laneWidth = x(1, target) - x(0, target)
    // SystemData._sustainLineWidth is a half-width in lane units (0xcac30).
    let beamWidth = laneWidth * 0.2
    let left = Double(r.swingEnds[lane] ?? 0) - drawTime
    let elapsed = max(0, drawTime - Double(r.swingBegan[lane] ?? now))
    // The animation contains six oscillations. Filter out frequencies
    // that no longer resolve as the remaining strip shrinks to zero.
    // The steady beam and the cap last until the actual end of the hold.
    let remaining = near.y - far.y
    let t = active && !reduceMotion
      ? max(0, min(1, (remaining - 24) / 48, elapsed / 32, left / 42)) : 0
    let detail = t * t * (3 - 2 * t)
    if detail < 1 {
      var steady = ctx
      steady.opacity *= 1 - detail
      steady.strip(
        "hold" + type, 0, from: near, to: far,
        near: beamWidth * nearScale, far: beamWidth * farScale)
    }
    if detail > 0 {
      let frames = SustainFrames(elapsed, count: 6)
      var animated = ctx
      animated.opacity *= detail
      animated.strip(
        "WhammyEffectStarPowerBlu", frames.first, from: near, to: far,
        near: beamWidth * nearScale, far: beamWidth * farScale, nextWeight: frames.weight)
    }
    if to > top {
      ctx.sprite("holdCap" + type, x: far.x, y: far.y, scale: beamWidth * farScale / 56)
    }
    guard detail > 0 else { return }

    // Two objects are created for one hold (0xc5bb8, 0xc5c60). Events
    // 13/14 switch the base texture and gate the secondary pulse. The
    // original defaults at 0x48768 use two 300 ms cycles and a maximum
    // half-width of half a lane. The pulse is anchored to the object's
    // creation on the highway, not restarted by each touch sample.
    let age = max(0, drawTime - Double(r.holdStart) + Double(travel))
    let pulse = SustainPulse(age: age)
    let width = laneWidth * pulse.width
    guard width > 0.01 else { return }
    var vibration = ctx
    vibration.additive = true
    vibration.opacity *= pulse.alpha * detail
    vibration.strip(
      "holdBluHighway2", 0, from: near, to: far,
      near: width * nearScale, far: width * farScale)
    // These frames have different source widths. Blend the projected
    // quads additively so each keeps its own texture coordinates.
    let ripple = SustainFrames(age, count: 13)
    var part = vibration
    part.opacity = vibration.opacity * (1 - ripple.weight)
    part.strip(
      "holdBluHighwayWiggle", ripple.first, from: near, to: far,
      near: width * nearScale, far: width * farScale)
    part.opacity = vibration.opacity * ripple.weight
    part.strip(
      "holdBluHighwayWiggle", ripple.second, from: near, to: far,
      near: width * nearScale, far: width * farScale)
    if to > top {
      vibration.sprite("holdCapBluHighway2", x: far.x, y: far.y, scale: width * farScale / 56)
    }
  }

  func drawNotes(_ context: HighwayOutput, includeHits: Bool = false) {
    let visible = r.notes.dropFirst(r.cursor).prefix { $0.time - now <= Int(travel) }
    // Draw the connections before the gems so that they always tuck under the caps.
    for i in visible.indices.reversed() {
      let n = visible[i]
      let py = y(n.time)
      if n.slide { drawSlide(context, i, py) }
      if n.length > 0 {
        let lanes = n.lanes
        for lane in lanes {
          if n.direction != 0 && lane != (n.direction < 0 ? lanes.first : lanes.last) { continue }
          sustain(
            context, lane: lane, from: py, to: y(n.time + n.length), direction: n.direction,
            active: false)
        }
      }
    }
    for i in r.departingNotes.reversed() where r.notes[i].slide {
      drawSlide(context, i, y(r.notes[i].time))
    }
    if !reduceMotion {
      for hit in r.effects.reversed() {
        if let n = hit.head { drawHead(context, n, hit: hit) }
      }
    }
    // Keep an approaching cap, its white edge and the direction prompt
    // readable even if it is already inside the previous hit's light.
    if includeHits { drawHits(context) }
    for n in visible.reversed() { drawHead(context, n) }
    // A missed note simply continues through the strike line, in the
    // same depth order it had while judgement was pending.
    for i in r.departingNotes.reversed() { drawHead(context, r.notes[i]) }
  }

  func drawHead(_ context: HighwayOutput, _ n: Note, hit: RoundState.Hit? = nil) {
    // All heads follow the chart's projection, including the last frame
    // before contact and the first frame after it. Never replay a tail.
    let py = y(n.time)
    guard py <= bottom + 60 else { return }
    let star = n.flags & 1 != 0
    let powered = hit?.blue ?? r.powered
    var ctx = context
    let struck: Bool
    if let hit, drawTime >= Double(hit.time) {
      let t = phase(hit.time, due: n.time) / 200
      guard t < 1 else { return }
      ctx.opacity *= (1 - t) * (1 - t) * (1 + 1.6 * t)
      struck = true
    } else {
      ctx.opacity *= max(0, min(1, (Double(travel) + drawTime - Double(n.time)) / 250))
      struck = false
    }
    if n.mask == 16 {
      ctx.mesh(
        FretInstance(
          kind: star ? .starMute : .mute,
          projection: FretProjection(x: 160, y: py, top: top),
          tint: powered ? FretInstance.enamel(0, powered: true) : SIMD3(1, 0.59, 0.03),
          struck: struck))
    } else if n.direction != 0 {
      let right = n.direction > 0
      let lane = n.leadingLane
      if !struck {
        // Only the metal arrow leaves the pad. Retire the pink invitation
        // to swipe as soon as the gesture has been accepted.
        let s = scale(py) * 1.06
        let tail = (powered ? "strumArrowStarPower" : "strumArrowRight") + String(n.lanes.count)
        let cx = (x(lane, py) + x(n.trailingLane, py)) / 2 + (right ? 13 : -13) * s
        ctx.projected(at: py, top: top).sprite(tail, x: cx, y: py, scale: s, mirrored: !right)
      }
      ctx.mesh(
        FretInstance(
          kind: star ? .starArrow : .arrow,
          projection: FretProjection(x: x(lane, py), y: py, top: top, width: right ? -1 : 1),
          tint: FretInstance.enamel(lane, powered: powered), struck: struck))
    } else {
      for lane in n.lanes {
        let kind: FretModel.Kind = n.slide ? (star ? .hammerStar : .hammer) : (star ? .star : .gem)
        ctx.mesh(
          FretInstance(
            kind: kind, projection: FretProjection(x: x(lane, py), y: py, top: top),
            tint: FretInstance.enamel(lane, powered: powered), struck: struck))
      }
    }
  }

  func drawHits(_ context: HighwayOutput) {
    guard !r.effects.isEmpty else { return }
    var ctx = context
    ctx.additive = true
    if !reduceMotion {
      for hit in r.effects where hit.mask > 0 && hit.direction == 0 {
        guard let pose = impact(at: hit.time, due: hit.head?.time) else { continue }
        ImpactLight(ctx, hit, pose, top: top, quiet: false).burst(hit)
      }
    }
    if ctx.batch == nil || reduceMotion { drawFlames(ctx) }
    // Keep procedural lights together in the same instanced geometry pass.
    for hit in r.effects {
      guard let pose = impact(at: hit.time, due: hit.head?.time), hit.mask > 0 else { continue }
      let light = ImpactLight(ctx, hit, pose, top: top, quiet: reduceMotion)
      if hit.direction != 0 {
        light.swipe(hit)
      } else if hit.mask == 16 {
        light.accent(hit, reflections: contactLights)
      } else if hit.mask < 16 {
        light.strings(hit)
      }
    }
    if contactLights && !reduceMotion { drawContacts(ctx) }
  }

  // Canvas uses the atlas. Reduced motion holds one quiet frame on both
  // renderers, without travelling filaments, sparks or a moving ring.
  private func drawFlames(_ ctx: HighwayOutput) {
    for hit in r.effects where hit.direction == 0 && hit.mask != 16 {
      guard let pose = impact(at: hit.time, due: hit.head?.time) else { continue }
      let py = pose.y
      let upright = ctx.projected(at: py, top: top, upright: true)
      let elapsed = (reduceMotion ? 33 : pose.age) / 33
      let frame = Int(elapsed)
      let mix = elapsed - Double(frame)
      let chord = hit.mask.nonzeroBitCount > 1
      for lane in 0..<4 where hit.mask & (1 << lane) != 0 {
        let color = hit.blue ? "Blu" : colors[lane]
        let cx = x(lane, py)
        let mirror = (hit.time / 17 + lane) & 1 == 1
        let strength = hit.slide != 0 ? 0.50 : hit.sustain ? 0.67 : chord ? 0.80 : 0.93
        let size: CGFloat = hit.slide != 0 ? 0.62 : hit.sustain ? 0.73 : chord ? 0.86 : 1
        let s = pose.scale * size * (mirror ? 0.95 : 1)
        for step in 0...1 {
          let age = frame + step
          let alpha = pose.opacity * (step == 0 ? 1 - mix : mix)
          if alpha <= 0.0001 { continue }
          if age < 10 {
            upright.sprite(
              color + "TapExplosion", age, x: cx + (mirror ? 4 : -4) * s, y: py + 15 * s,
              scale: s, mirrored: mirror, alpha: alpha * strength)
          }
          if hit.star && !reduceMotion {
            upright.sprite(
              hit.blue ? "GemSparkHighwayBlu" : "GemSparkHighway", age,
              x: cx, y: py + 4 * s, scale: s, alpha: alpha)
          }
        }
      }
    }
  }

  func drawContacts(_ ctx: HighwayOutput) {
    for hit in r.effects where hit.direction == 0 && hit.mask < 16 {
      guard let pose = impact(at: hit.time, due: hit.head?.time) else { continue }
      for lane in 0..<4 where hit.mask & (1 << lane) != 0 {
        if let light = ContactLight(hit: hit, lane: lane, time: Double(hit.time) + pose.age) {
          ctx.contact(light, at: pose, top: top)
        }
      }
    }
  }
}

// Offsets belong to each trimmed frame, including those with shifted origins.
extension GraphicsContext {
  func sprite(
    _ key: String, _ index: Int = 0, x: CGFloat = 0, y: CGFloat = 0,
    width: CGFloat? = nil, scale: CGFloat = 1, mirrored: Bool = false,
    alpha: Double = 1
  ) {
    guard let frames = Sprites.shared.metadata[key], frames.indices.contains(index),
      let image = Sprites.shared.frames[key]?[index]
    else { return }
    let f = frames[index]
    guard f.width > 1 || f.height > 1 else { return }
    var c = self
    c.opacity *= alpha
    c.translateBy(x: x, y: y)
    c.scaleBy(x: mirrored ? -scale : scale, y: scale)
    c.draw(
      image,
      in: CGRect(
        x: CGFloat(f.dx), y: CGFloat(f.dy),
        width: width ?? CGFloat(f.width), height: CGFloat(f.height)))
  }
}
