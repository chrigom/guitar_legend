import CoreGraphics

/// A projected origin that comes to rest on the strike line.
/// All fragments use chart time. Holding a frame still or changing refresh
/// rate never regenerates the spark pattern.
struct ImpactLight {
  typealias Ink = SIMD3<Float>
  let ctx: HighwayOutput
  let pose: HighwayPainter.Impact
  let top: CGFloat
  let origin: FretProjection
  let seed: Int
  let quiet: Bool
  let time: CGFloat

  init(
    _ output: HighwayOutput, _ hit: RoundState.Hit, _ impact: HighwayPainter.Impact,
    top: CGFloat, quiet: Bool
  ) {
    ctx = output
    pose = impact
    self.top = top
    origin = FretProjection(x: 160, y: impact.y, top: top)
    seed = (hit.time &* 0x45d9f3b &+ hit.mask &* 17) >> 11
    self.quiet = quiet
    time = quiet ? 42 : impact.age
  }

  func fade(_ until: CGFloat, over: CGFloat) -> CGFloat {
    let v = min(1, max(0, (until - time) / over))
    return v * v * (3 - 2 * v)
  }

  /// Follow the scored model all the way to the socket on early taps.
  /// Anchors, pitch and perspective match FretInstance. Only the launch
  /// parameters cross the CPU/GPU boundary, never individual particles.
  func burst(_ hit: RoundState.Hit) {
    let accent = hit.mask == 16
    let chord = hit.mask.nonzeroBitCount > 1
    let direction = Float(hit.slide)
    let size: Float = accent ? 0.57 : direction != 0 ? 0.67 : chord ? 0.77 : hit.sustain ? 0.78 : 1
    let gain = Float(pose.opacity) * (accent ? 0.46 : chord ? 0.78 : 1)
    for lane in 0..<4 where accent || hit.mask & (1 << lane) != 0 {
      let delay: CGFloat = accent ? (lane == 0 || lane == 3 ? 36 : 5) : 0
      guard time >= delay else { continue }
      let x = 160 + (FretLayout.x(lane) - 160) * pose.scale
      let plane = FretProjection(x: x, y: pose.y, top: top)
      var ink = FretInstance.enamel(lane, powered: hit.blue)
      if !hit.blue {
        if accent { ink = [1, 0.43, 0.05] }
        else if hit.slide != 0 { ink = [1, 0.09, 0.66] }
      }
      ctx.burst(plane, tint: ink, gain: gain, age: Float(time - delay),
        radius: size, drift: direction, seed: seed &+ lane &* 131, star: hit.star)
    }
  }

  func stamp(
    _ shape: FretModel.Kind, _ tint: Ink, x: CGFloat, y: CGFloat = 0,
    width: CGFloat, height: CGFloat, gain: CGFloat,
    axis: SIMD2<Float> = [0, 1]
  ) {
    let opacity = Float(gain * pose.opacity)
    guard opacity > 0.001 else { return }
    let pt = origin.project([Float(x - 160), Float(y), 0])
    var plane = FretProjection(
      x: CGFloat(pt.x), y: CGFloat(pt.y), top: top, width: width, length: height)
    plane.direction = axis
    ctx.mesh(
      FretInstance(
        kind: shape, projection: plane, tint: tint, opacity: opacity, additive: true))
  }

  func glint(_ tint: Ink, x: CGFloat, y: CGFloat = 0, size: CGFloat, gain: CGFloat) {
    stamp(
      .spark, tint, x: x, y: y, width: 1.65 * size, height: 0.34 * size, gain: gain,
      axis: [-0.105, 0.99447])
    stamp(.spark, tint, x: x, y: y, width: 0.22 * size, height: 2 * size, gain: gain * 0.87)
  }

  // Local ballistic traces with a hot head and a wider, cooler falloff.
  // Emitters interleave the two sides. There is no per-frame random state.
  func spray(
    _ tint: Ink, x: CGFloat, y: CGFloat = 0, sign: CGFloat, count: Int,
    travel: CGFloat, bias: CGFloat, delay: CGFloat = 0, variant: Int = 0,
    gain: CGFloat = 1
  ) {
    guard !quiet else { return }
    for i in 0..<count {
      var bits = UInt32(truncatingIfNeeded: seed &+ i &* 193 &+ variant &* 367) &* 2_654_435_761
      bits = (bits ^ (bits >> 16)) &* 0x7feb_352d
      bits ^= bits >> 15
      let start = CGFloat((bits >> 16) & 15)
      let span = 95 + CGFloat((bits >> 24) & 63)
      let t = (time - start - delay) / span
      guard t > 0, t < 1 else { continue }
      let side: CGFloat = i & 1 == 0 ? 1 : -1
      let lateral = 0.25 + 0.72 * CGFloat((bits >> 10) & 255) / 255
      let dx = sign * (lateral + bias)
      let dy = side * (0.50 + CGFloat(bits & 255) / 250)
      let distance = travel * t * (1.82 - 0.82 * t)
      let u = dx * distance
      let v = dy * distance + travel * t * t * 0.22
      let vy = dy + 0.35 * t
      let inv = 1 / max(0.001, (dx * dx + vy * vy).squareRoot())
      let intensity = min(1, t * 8) * (1 - t * t)
      let size = 0.80 + CGFloat((bits >> 20) & 15) / 25
      stamp(
        .spark, tint, x: x + u, y: y + v,
        width: size * (15 - 12 * t), height: size * (4.4 - 1.4 * t),
        gain: gain * intensity * 1.36, axis: [-Float(vy * inv), Float(dx * inv)])
    }
  }

  /// A rake across all four strings. The white pick strike splits into
  /// vibrating filaments, then strikes each string in two outward waves.
  func accent(_ hit: RoundState.Hit, reflections: Bool) {
    let tint: Ink = hit.blue ? [0.05, 0.77, 1] : [1, 0.46, 0.045]
    let hot: Ink = hit.blue ? [0.30, 0.96, 1] : [1, 0.81, 0.19]
    let t = min(1, time / 115)
    let reach = t * (2 - t)
    let flash = fade(105, over: 102)
    let tail = fade(202, over: 115)
    let width = 64 + 110 * reach
    let amplitude = 10 + 26 * reach
    if !quiet {
      stamp(.stringWave, tint, x: 160, width: width, height: amplitude, gain: 0.77 * tail)
      stamp(.stringWave, hot, x: 160, width: width, height: -amplitude, gain: 0.78 * tail)
    }
    stamp(.spark, tint, x: 160, width: 153, height: 54, gain: 0.46 * tail)
    stamp(.spark, hot, x: 160, width: 189, height: 13, gain: 1.15 * flash)
    if !quiet {
      glint(hot, x: 160, size: 37, gain: 1.26 * flash)
    }
    if reflections && !quiet {
      // The local contact is individual to each string, never a stretched
      // socket ring. It remains visible after the initial flash has faded.
      let rim = fade(180, over: 75)
      for lane in 0..<4 {
        let delay: CGFloat = lane == 0 || lane == 3 ? 36 : 5
        let strength = max(0, min(1, (time - delay) / 22)) * rim
        let x = FretLayout.x(lane)
        stamp(.spark, tint, x: x, width: 33, height: 47, gain: strength * 0.86)
        glint(hot, x: x, size: 15 + reach * 7, gain: strength * 0.92)
      }
    }
    for sign: CGFloat in [-1, 1] {
      let x = 160 + sign * (13 + 115 * reach)
      glint(hot, x: x, size: 22 - t * 6, gain: tail)
      spray(
        tint, x: 160 + sign * 11, sign: sign, count: 8, travel: 61,
        bias: 0.31, variant: sign < 0 ? 3 : 7)
      spray(
        hot, x: 160 + sign * 90, sign: sign, count: hit.star ? 7 : 4, travel: 39,
        bias: -0.37, delay: 32, variant: sign < 0 ? 8 : 2)
    }
  }
}

extension ImpactLight {
  /// Only short, type-specific accents go above the shared socket light.
  /// A chord links the sounding strings once. It never multiplies a full
  /// screen flash by the number of fingers.
  func strings(_ hit: RoundState.Hit) {
    guard !quiet, time < 190 else { return }
    let chord = hit.mask.nonzeroBitCount > 1
    let low = hit.mask.trailingZeroBitCount
    let high = Int.bitWidth - 1 - hit.mask.leadingZeroBitCount
    let reach = min(1, time / 126)
    let glow = fade(170, over: 125)
    if chord {
      let left = FretLayout.x(low)
      let right = FretLayout.x(high)
      let middle = (left + right) / 2
      let shine = fade(108, over: 99)
      let ink: Ink = hit.blue ? [0.07, 0.81, 1] : [1, 0.74, 0.35]
      stamp(.spark, ink, x: middle, width: (right - left) * 0.74, height: 7.5, gain: shine * 0.91)
      glint(ink, x: middle, size: 12, gain: shine * 0.75)
    }
    for lane in low...high where hit.mask & (1 << lane) != 0 {
      let x = FretLayout.x(lane)
      let ink = FretInstance.enamel(lane, powered: hit.blue)
      let side: CGFloat = lane < 2 ? -1 : 1
      if hit.slide != 0 {
        let pink: Ink = hit.blue ? [0.35, 0.99, 1] : [1, 0.12, 0.84]
        let direction = CGFloat(hit.slide)
        // A single curved pick trace, with no angular arrowhead.
        let centre = x + direction * (reach - 0.5) * 26
        let lift = 12 + reach * 9
        stamp(
          .arc, pink, x: centre, y: 1 - lift / 2, width: 39 + 11 * reach, height: lift,
          gain: glow * 1.17, axis: [Float(direction) * 0.37, 0.929])
        glint(
          pink, x: centre + 0.37 * direction * lift, y: 1 + lift * 0.429,
          size: 12, gain: glow * 0.85)
        spray(
          pink, x: x, sign: direction, count: 6, travel: 38, bias: 0.12,
          variant: lane, gain: glow)
      } else if hit.sustain {
        // A pair of contours opens on the string, then closes at a cold
        // highlight. This travelling accent is independent of the held cap.
        let distance = 17 + 65 * reach
        let core: Ink = [0.19, 0.89, 1]
        for sign: CGFloat in [-1, 1] {
          stamp(
            .arc, core, x: x, y: -distance / 2, width: distance * 0.55,
            height: sign * (13 + reach * 5), gain: glow * 0.94, axis: [1, 0])
        }
        stamp(.spark, ink, x: x, y: -distance, width: 11, height: 45, gain: glow * 0.84)
        glint(core, x: x, y: -distance, size: 16, gain: glow)
      } else if chord {
        let outward: CGFloat = lane == low ? -1 : 1
        spray(ink, x: x, sign: outward, count: 5, travel: 42, bias: 0.04, variant: lane)
        stamp(
          .spark, ink, x: x, width: 44, height: 10, gain: 0.77 * glow,
          axis: [Float(outward) * 0.49, 0.8717])
      } else if ctx.batch == nil {
        spray(
          ink, x: x, sign: side, count: 4, travel: 35, bias: -0.5,
          variant: lane, gain: glow * 0.84)
      }
      if hit.star {
        let gold: Ink = hit.blue ? [0.54, 1, 1] : [1, 0.76, 0.07]
        glint(gold, x: x - side * (11 + 12 * reach), y: -27 * reach, size: 13, gain: glow)
      }
    }
  }
}
