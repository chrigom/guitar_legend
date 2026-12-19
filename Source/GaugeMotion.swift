import CoreGraphics

/// Light travels in the same coordinates as the ten sockets. Fractions
/// are always measured from the bottom collar, before projecting the board.
struct GaugeMotion {
  let meter: StageGauges
  let row, energy, tab: CGFloat
  let hit, power, change, charging: Double
  let outgoing: GaugeEvents.Release?
  let transfer: Double
  let full: Bool

  init(_ round: RoundState, time: Double, quiet: Bool) {
    let events = round.gauges
    let level = round.normalMultiplier
    meter = StageGauges(
      normal: level, streak: round.streak, energyUnits: round.meter.units, powered: round.powered,
      secondsShown: (time - Double(round.streakShownAt)) / 1000,
      secondsLost: (time - Double(round.streakLostAt)) / 1000)
    full = level == 4
    let aged = 1000.0
    // A held frame only samples these envelopes. No frame counter, timer,
    // implicit SwiftUI animation or accumulation of missed display ticks.
    if quiet {
      row = CGFloat(meter.pips) / 10
      energy = meter.energy
      tab = round.streak >= 10 ? 1 : 0
      hit = aged
      power = aged
      change = aged
      charging = aged
      outgoing = nil
      transfer = 1
      return
    }
    let release = events.release
    let age = time - Double(release?.at ?? -1000)
    outgoing = age >= 0 && age < 160 ? release : nil
    transfer = min(1, max(0, age / 160))
    row = (events.row.target == meter.pips ? events.row.value(time) : Double(meter.pips)) / 10
    energy = events.energy.value(time) / Double(StarPowerMeter.capacity)
    let opened = Double(round.streakLostAt - round.streakShownAt)
    if round.streak < 10, opened >= 0, opened < 231 {
      // A miss during the extension retracts the visible part only.
      tab = meter.tab * Self.ease(opened / 231)
    } else {
      tab = meter.tab
    }
    hit = round.streak > 0 ? time - Double(round.flash) : aged
    power = time - Double(max(round.activatedAt, events.powerEndedAt))
    change = min(power, release?.promoted == true ? age : aged)
    charging = time - Double(events.energyBlinkAt)
  }

  static func ease(_ t: Double) -> Double {
    let p = min(1, max(0, t))
    return p * p * (3 - 2 * p)
  }
  static func pulse(_ age: Double, _ duration: Double) -> Double {
    guard age > 0, age < duration else { return 0 }
    let t = age / duration
    return ease(t * 5) * (1 - ease((t - 0.2) / 0.8))
  }
}

extension HighwayPainter {
  func drawGauges(_ ctx: HighwayOutput) {
    let motion = GaugeMotion(r, time: drawTime, quiet: reduceMotion)
    let gauge = motion.meter
    // At full pulse the housing reaches 204 units from the centre line.
    // Keep 3 units clear on tall displays even with the pad fully lowered.
    // The clamp and both sleeves stay anchored at their original frets.
    let anchor = min(214, FretLayout.center - 0.23 / FretProjection.gradient(top))
    let s = scale(anchor)
    let pitch = s * FretLayout.socketAspect
    let face: CGFloat = 1.34
    let zoom: CGFloat = 1.10
    let far: CGFloat = 236, near: CGFloat = 347
    let farScale = scale(far)
    let reach = (near - far) / (FretLayout.socketAspect * farScale * scale(near))
    let join = (far - anchor) / (pitch * farScale)
    let step = reach / 110
    let dial = ctx.projected(at: anchor, top: top)
    // Every light uses the sleeve's local axis, including its leading edge.
    // The short arm connects the left rail to a parallel, offset dial.
    let inset = FretLayout.bindingAxis * s
    let centre = 160 - inset - 24 * s
    func panel(_ z: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
      CGRect(x: centre - w * s / 2, y: anchor + z * pitch, width: w * s, height: h * pitch)
    }
    func rail(_ z: CGFloat, _ w: CGFloat, _ h: CGFloat, right: Bool = false) -> CGRect {
      CGRect(
        x: 160 + (right ? inset : -inset) - w * s / 2,
        y: anchor + (join + z * step) * pitch,
        width: w * s, height: h * step * pitch)
    }
    func light(_ tile: SurfaceTile, _ frame: CGRect, _ strength: Double) {
      guard strength > 0.001 else { return }
      var glow = dial
      glow.additive = true
      glow.opacity *= strength
      glow.instrument(tile, in: frame)
    }
    let start = 13 * face * zoom
    let arm = panel(start, 36, (join - start + step * 3) * 1.4).offsetBy(dx: 10 * s, dy: 0)
    dial.instrument(.arm, in: arm)
    let cells = rail(9, 14, 92)
    // Both instances sit on the same pair of fret positions. The sign
    // mirrors the entire cross-section, including both end caps.
    for side: CGFloat in [-1, 1] {
      let x = 160 + side * FretLayout.bindingAxis * farScale
      let place = FretProjection(x: x, y: far, top: top, width: side, length: reach)
      ctx.mesh(FretInstance(kind: .sleeve, projection: place))
    }
    dial.instrument(.seriesWell, in: cells)
    if let old = motion.outgoing {
      var tail = dial
      let level = old.powered ? 3 : max(0, old.level - 2)
      let progress = motion.transfer
      if old.promoted {
        // Sweep the previous ten lights up into the clamp while the new
        // bank charges from below. At 4x the last bank stays fully lit.
        if !motion.full { tail.opacity *= 1 - GaugeMotion.ease(progress) }
        tail.instrument(
          SurfaceTile.lights[level], in: cells,
          portion: old.amount / 10, omit: progress)
        light(
          SurfaceTile.flares[gauge.tint], rail(94 - 96 * progress, 18, 14),
          GaugeMotion.pulse(motion.change, 160))
      } else {
        // A dropped streak leaves only a brief falling afterglow. A
        // fresh chain is drawn independently, on top, on its first hit.
        tail.opacity *= 1 - GaugeMotion.ease(progress)
        tail.instrument(
          SurfaceTile.lights[level], in: cells,
          portion: old.amount / 10 * (1 - progress), omit: motion.row)
      }
    }
    let tint = gauge.tint
    if motion.power < 160 {
      let wave = CGFloat(max(0, motion.power / 160))
      let before = r.powered ? max(0, r.normalMultiplier - 2) : 3
      dial.instrument(SurfaceTile.lights[before], in: cells, portion: motion.row, omit: wave)
      dial.instrument(SurfaceTile.lights[tint], in: cells, portion: min(motion.row, wave))
      light(
        SurfaceTile.flares[tint], rail(94 - 92 * wave, 18, 14),
        GaugeMotion.pulse(motion.power, 160))
    } else {
      dial.instrument(SurfaceTile.lights[tint], in: cells, portion: motion.row)
    }
    if motion.hit < 160 {
      let pulse = GaugeMotion.pulse(motion.hit, 160)
      let capped = motion.full && motion.change >= 160
      let location = capped ? 0.76 + 0.24 * min(1, motion.hit / 100) : motion.row
      light(
        SurfaceTile.flares[tint], rail(94 - 92 * location, 17, 14),
        pulse * (capped ? 0.48 : 0.96))
    }

    // The pickup feeds the pipe, then the two sides of the metal rim.
    // These are projected glints, not screen-space particles.
    if (125..<250).contains(motion.change) {
      let age = motion.change - 125
      let point = StageGauges.Joint.location(max(0, 1 - age / 100), in: arm)
      let spot = CGRect(
        x: point.x - 8 * s, y: point.y - 10 * pitch, width: 16 * s, height: 20 * pitch)
      light(SurfaceTile.flares[tint], spot, GaugeMotion.pulse(age, 125))
    }
    let tab = motion.tab
    if tab > 0 {
      var plate = dial
      plate.opacity *= min(1, tab * 3)
      let h = 47 * zoom * tab
      let w = 46 * zoom * (0.46 + 0.54 * tab)
      let housing = panel(-19 * face * zoom - h, w, h)
      let origin = FretProjection(x: centre, y: anchor, top: top)
        .project([0, Float((housing.midY - anchor) / pitch), 0])
      let mount = FretProjection(
        x: CGFloat(origin.x), y: CGFloat(origin.y), top: top, width: w / 42, length: h / 24)
      plate.mesh(FretInstance(kind: .counterShell, projection: mount))
      plate.instrument(.streak, in: housing)
      if tab > 0.48 {
        plate.opacity *= GaugeMotion.ease((tab - 0.48) / 0.52)
        let accent = GaugeMotion.pulse(motion.hit, 100)
        let glyphs = housing.insetBy(dx: -1.15 * s * accent, dy: -pitch * accent)
        plate.streak(r.streak, in: glyphs)
      }
    }
    // Light rolls up to the face. Keep the centre pinned and display the
    // real multiplier immediately, even if a power event overlaps a tier.
    let swell = GaugeMotion.pulse(motion.change, 200)
    let magnification = zoom * (1 + 0.055 * swell)
    let size = 52 * magnification
    let bezel = FretProjection(
      x: centre, y: anchor, top: top, width: magnification, length: magnification * face)
    ctx.mesh(FretInstance(kind: .dialShell, projection: bezel, tint: gauge.reflection))
    dial.instrument(
      SurfaceTile.numbers[gauge.badge], in: panel(-size * face / 2, size, size * face))
    if motion.change < 250 {
      let d = magnification * (49 + 13 * GaugeMotion.ease(motion.change / 250))
      light(
        SurfaceTile.halos[tint], panel(-d * face / 2, d, d * face),
        GaugeMotion.pulse(motion.change, 250))
      let y = magnification * (18 - 36 * GaugeMotion.ease((motion.change - 40) / 160))
      let span = 2 * sqrt(max(0, 400 * magnification * magnification - y * y))
      light(
        SurfaceTile.flares[tint], panel((y - 6) * face, span, 12 * face),
        0.44 * GaugeMotion.pulse(motion.change - 40, 160))
    }

    if (175..<275).contains(motion.change) {
      let age = motion.change - 175
      let angle = age * .pi / 100
      let radius = size * 23 / 52
      let x = radius * sin(angle) * s
      let arc = panel((radius * cos(angle) - 6) * face, 14, 12 * face)
      let intensity = 0.8 * GaugeMotion.pulse(age, 100)
      light(SurfaceTile.flares[tint], arc.offsetBy(dx: -x, dy: 0), intensity)
      light(SurfaceTile.flares[tint], arc.offsetBy(dx: x, dy: 0), intensity)
    }

    // Star power has its own clock. Each beat and every whammy sample
    // starts from the actual light level reached by the previous one.
    let well = rail(9, 14, 92, right: true)
    dial.instrument(.energyWell, in: well)
    let amount = motion.energy
    if amount > 0 {
      let v = 101 - 92 * amount
      dial.instrument(.energy, in: well, portion: amount)
      var tip = dial
      tip.opacity *= min(1, amount * 100)
      tip.instrument(.tip, in: rail(v - 8, 16, 16, right: true))
      let charging = r.gauges.gaining
      let glow = GaugeMotion.pulse(motion.charging, 160)
      light(
        .cyanFlare, rail(v - 6, 18, 12, right: true),
        tip.opacity * glow * (charging ? 0.76 : 0.34))
    }
  }
}
