import CoreGraphics

extension ImpactLight {
  /// One sweep across the strings. A pair of bright pick edges separates
  /// from the initial glint. Fragments peel away on either side of its wake.
  func swipe(_ hit: RoundState.Hit) {
    guard hit.mask > 0, hit.mask < 16 else { return }
    let low = hit.mask.trailingZeroBitCount
    let high = Int.bitWidth - 1 - hit.mask.leadingZeroBitCount
    guard low < high else { return }
    let start = hit.direction > 0 ? low : high
    let sign: CGFloat = hit.direction > 0 ? 1 : -1
    let span = FretLayout.x(high) - FretLayout.x(low)
    let tint = FretInstance.enamel(start, powered: hit.blue)
    let hot: Ink = hit.star ? (hit.blue ? [0.24, 1, 1] : [1, 0.79, 0.24]) : tint
    let duration: CGFloat = 100 + 15 * CGFloat(high - low - 1)
    let t = quiet ? 0.62 : min(1, time / duration)
    let progress = t * (2 - t)
    let intensity = fade(duration + 82, over: 92)
    guard intensity > 0.001 else { return }
    let tip = 15 + (span - 11) * progress
    let x = FretLayout.x(start) + sign * tip
    let chase = max(0, (t - 0.35) / 0.65)
    let wake = (tip + 17) * (1 - 0.60 * chase * chase * (3 - 2 * chase))
    stamp(.swipeTrail, tint, x: x - sign * 2, width: sign * wake, height: 34, gain: intensity)
    if !quiet {
      let wing = 11 + 21 * progress
      // The leading edge strikes first. Let the wake separate from the
      // chevron before it catches the light, especially on short swipes.
      let opening = min(1, time / 56)
      let wings = intensity * (0.28 + opening * 0.72)
      for side: CGFloat in [-1, 1] {
        let tilt = Float(side * sign)
        stamp(.swipeTrail, tint, x: x - sign * 24, y: side * wing,
              width: sign * (23 + 0.24 * span * progress), height: 14.5, gain: wings * 0.74,
              axis: [-tilt * 0.42, 0.9075])
        stamp(.swipeTrail, hot, x: x - sign * 11, y: side * wing * 0.52,
              width: sign * (17 + progress * 13), height: 10.6, gain: wings * 0.62,
              axis: [-tilt * 0.661, 0.7504])
      }
      // A trailing fan and a handful of faster fragments. Both move with
      // the tip, even across a three-string sweep. No standalone tap flame.
      if let batch = ctx.batch {
        let px = 160 + (x - 160) * pose.scale
        let plane = FretProjection(x: px, y: pose.y, top: top)
        batch.burst(plane, tint: tint, gain: Float(intensity * pose.opacity),
          age: Float(time), radius: Float(0.7 + 0.3*progress), drift: Float(sign),
          seed: seed, star: hit.star, sweep: true)
      } else {
        spray(tint, x: x - sign * 29, sign: -sign, count: 8, travel: 46,
              bias: -0.21, variant: 5, gain: wings)
        spray(hot, x: x + sign * 2, sign: sign, count: hit.star ? 7 : 4, travel: 32,
              bias: -0.48, delay: 9, variant: 6, gain: intensity)
      }
      let launch = fade(74, over: 71)
      let landing = min(1, max(0, (t - 0.63) * 3.8)) * intensity
      let shine = 0.25 * intensity + 0.65 * launch + 0.40 * landing
      stamp(.spark, tint, x: x - sign * 7, width: 43, height: 42, gain: shine * 0.65)
      stamp(.spark, hot, x: x + sign * 1.5, width: 16, height: 6.8, gain: shine)
      stamp(.spark, hot, x: x + sign * 1.5, width: 5, height: 33, gain: shine,
            axis: [Float(sign) * 0.28, 0.96])
      if hit.star {
        stamp(.spark, hot, x: x - sign * 17, y: -wing, width: 15, height: 5.1,
              gain: intensity * 0.83, axis: [Float(sign) * 0.48, 0.8773])
        stamp(.spark, hot, x: x - sign * 17, y: -wing, width: 3.8, height: 21,
              gain: intensity * 0.81, axis: [Float(sign) * 0.48, 0.8773])
      }
    }
    let size: CGFloat = 1.14 - 0.20 * t
    stamp(.swipeTip, tint, x: x - sign * (17 + 3 * t), width: sign * size * 0.74,
          height: size * 0.74, gain: intensity * 0.81)
    stamp(.swipeTip, tint, x: x, width: sign * size, height: size, gain: intensity * 1.12)
  }
}
