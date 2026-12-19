import CoreGraphics

/// Same glyphs, crop rectangles and colours for Metal and the Canvas fallback.
struct ScoreQuad {
  typealias Ink = SIMD3<Float>
  let mark: ScoreTile
  let rect: CGRect
  let region: CGRect
  let tint: Ink
  let opacity: CGFloat
  let additive: Bool
  // Coverage is evaluated at the moving boundary, including the fraction
  // of a physical pixel it has crossed since the previous display refresh.
  var right: CGFloat = 1
  var top: CGFloat = 0
}

extension ScoreFrame {
  func paint(_ plot: (ScoreQuad) -> Void) {
    typealias Ink = ScoreQuad.Ink
    let white = Ink(repeating: 1)
    let honey: Ink = [1, 0.90, 0.326]
    let amber: Ink = [1, 0.60, 0.12]
    let accentColor: Ink = powered ? [0.10, 0.88, 1] : amber
    func put(
      _ mark: ScoreTile, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
      _ color: Ink = .one, _ opacity: CGFloat = 1, plus: Bool = false,
      crop: CGRect? = nil, right: CGFloat = 1, top: CGFloat = 0
    ) {
      guard opacity > 0.001 && w > 0 && h > 0 else { return }
      plot(
        ScoreQuad(
          mark: mark, rect: CGRect(x: x, y: y, width: w, height: h),
          region: crop ?? CGRect(origin: .zero, size: mark.bounds.size),
          tint: color, opacity: opacity, additive: plus, right: right, top: top))
    }

    let y = ScoreRow.midY
    let plate = ScoreRow.plate
    put(.top, 0, 0, 320, ScoreRow.height)
    put(.bottom, 0, ScoreRow.height, 320, ScoreFrame.height - ScoreRow.height)
    func centered(_ tile: ScoreTile, at x: CGFloat) {
      let size = tile.bounds.size
      put(tile, x - size.width / 2, y - size.height / 2, size.width, size.height)
    }
    centered(.pause, at: ScoreRow.pause.midX)
    if pausePressed {
      // Reuse the same capsule and its exact edge coverage for press feedback.
      let box = ScoreTile.pause.bounds
      put(.pause, ScoreRow.pause.midX - box.width / 2, y - box.height / 2,
        box.width, box.height, .one, 0.94, plus: true)
    }
    centered(.plate, at: plate.midX)
    // Keep the number steady. A short reflection travels down its bevel.
    let travel = 0.1 + 0.8 * (1 - hit)
    let glintY = plate.minY + plate.height * travel
    let glintX = plate.minX + ScoreRow.bevel * travel + 0.75
    put(.halo, glintX - 10, glintY - 5, 20, 10, accentColor, hit * 0.76, plus: true)
    put(
      .halo, plate.minX, plate.minY, plate.width, plate.height, accentColor, hit * 0.074, plus: true
    )

    for i in 0..<5 {
      let x = ScoreRow.starX(i)
      let fraction = min(1, max(0, stars - CGFloat(i)))
      let burst = accent(i)
      if fraction > 0 {
        // Pulse only the light. The gold and empty outlines stay registered.
        let glow = fraction * fraction
        let width = 38 + 4 * burst
        put(
          .halo, x - width / 2, 0, width, ScoreRow.height, amber, 0.37 * glow + 0.44 * burst,
          plus: true)
      }
      if fraction < 1 { centered(.emptyStar, at: x) }
      if fraction > 0 {
        let size = ScoreTile.goldStar.bounds.size
        let cut = fraction == 1 ? 0 : 0.5 + ScoreRow.span * (0.5 - fraction) / size.height
        put(.goldStar, x - size.width / 2, y - size.height / 2, size.width, size.height, top: cut)
      }
      let gleam = reflection(i)
      if gleam > 0 {
        put(.halo, x - 14, y - 13.5, 28, 27, honey, 0.34 * gleam, plus: true)
        put(.flare, x - 9, y - 11, 12, 12, white, 0.86 * gleam, plus: true)
      }
      if burst > 0 {
        let u = CGFloat(starAge[i] / 290)
        let size = 5 + burst * 11
        put(.halo, x - 12, y - 12, 24, 24, honey, 0.50 * burst, plus: true)
        put(
          .flare, x - size / 2 + 3 + u * 7, y - 5 - size / 2 - u * 3, size, size,
          white, burst, plus: true)
      }
    }

    // Three slices preserve the round end caps as the strip fills. The
    // partial centre and tip both accept sub-point widths, including 228/228.
    func strip(_ mark: ScoreTile, width: CGFloat, rim: CGFloat, length: CGFloat) {
      let src = mark.bounds
      let cap: CGFloat = 3 + rim
      let y = 38 - rim
      let x = 46 - rim
      func piece(_ start: CGFloat, _ span: CGFloat, _ u: CGFloat, _ uw: CGFloat) {
        let filled = min(span, length - start)
        guard filled > 0 else { return }
        let count = min(span, filled + 0.6)
        put(
          mark, x + start, y, count, src.height,
          crop: CGRect(x: u, y: 0, width: uw * count / span, height: src.height),
          right: filled / count)
      }
      piece(0, cap, 0, cap)
      piece(cap, width - 2 * cap, src.midX - src.minX - 0.5, 1)
      piece(width - cap, cap, src.width - cap, cap)
    }
    strip(.track, width: 230, rim: 1, length: 230)
    if elapsed > earned { strip(.silver, width: 228, rim: 0, length: elapsed) }
    if earned > 0 {
      strip(.gold, width: 228, rim: 0, length: earned)
      let brightness = min(1, earned / 5)
      put(.halo, 35 + earned, 32, 20, 22, amber, brightness * (0.34 + 0.29 * hit), plus: true)
      put(.halo, 42.5 + earned, 37, 5, 12, honey, brightness * 0.60, plus: true)
    }
    put(.ticks, 46, 38, 228, 3)
    put(.needle, 40 + elapsed, 35, 12, 11)
    numbers(plot)
  }
}

extension ScoreFrame {
  /// Only changed slots move. Keep all unchanging digits on their fixed
  /// baselines, including the punctuation in a minute transition.
  private func numbers(_ plot: (ScoreQuad) -> Void) {
    typealias Ink = ScoreQuad.Ink
    func places(_ value: Int) -> Int {
      var n = value
      var length = 1
      while n >= 10 {
        n /= 10
        length += 1
      }
      return length
    }
    func glyph(
      _ mark: ScoreTile?, x: CGFloat, y: CGFloat, scale: CGFloat, color: Ink,
      shift: CGFloat = 0
    ) {
      guard let mark, abs(shift) < 1 else { return }
      // Foreshorten each face as it turns away. The whole glyph remains
      // visible even midway through the roll. No clipped horizontal edges.
      let crop = CGRect(x: 0, y: 0, width: 14, height: 16)
      let h = 16 * scale * (1 - 0.94 * abs(shift))
      let rect = CGRect(
        x: x - 7 * scale, y: y + shift * 8.25 * scale - h * 0.5,
        width: 14 * scale, height: h)
      let alpha = 1 - shift * shift
      plot(
        ScoreQuad(
          mark: mark, rect: rect, region: crop, tint: color, opacity: alpha, additive: false))
    }
    func run(
      _ value: Number, x: CGFloat, y: CGFloat, advance: CGFloat, scale: CGFloat,
      ink: Ink, count: Int, fixed: Bool = false, descending: Bool = false
    ) {
      var a = value.from
      var b = value.to
      let sign: CGFloat = !descending && b >= a ? 1 : -1
      for i in 0..<count {
        let old = i == 0 || a > 0 || fixed ? ScoreTile.digit(a % 10) : nil
        let new = i == 0 || b > 0 || fixed ? ScoreTile.digit(b % 10) : nil
        let cx = x - CGFloat(i) * advance
        if new == old {
          glyph(new, x: cx, y: y, scale: scale, color: ink)
        } else {
          glyph(old, x: cx, y: y, scale: scale, color: ink, shift: -value.mix * sign)
          glyph(new, x: cx, y: y, scale: scale, color: ink, shift: (1 - value.mix) * sign)
        }
        a /= 10
        b /= 10
      }
    }
    let digits = places(max(score.from, score.to))
    let scale = min(1, ScoreRow.score.width / (CGFloat(digits) * 9.9))
    let gold = SIMD3<Float>(1, 0.90 + Float(hit) * 0.08, 0.326 + Float(hit) * 0.26)
    run(
      score, x: ScoreRow.score.maxX - 4.45 * scale, y: ScoreRow.midY, advance: 9.9 * scale,
      scale: scale, ink: gold, count: digits)

    let oldCount = places(accuracy.from)
    let newCount = places(accuracy.to)
    func percent(_ value: Int, _ count: Int, shift: CGFloat) {
      let edge = 22 + (CGFloat(count) * 7.8 + 12.5) / 2
      var remaining = value
      for i in 0..<count {
        glyph(
          .digit(remaining % 10), x: edge - 16.4 - CGFloat(i) * 7.8,
          y: 43, scale: 0.875, color: .one, shift: shift)
        remaining /= 10
      }
      glyph(.percent, x: edge - 6, y: 43, scale: 0.875, color: .one, shift: shift)
    }
    if oldCount == newCount {
      let edge = 22 + (CGFloat(newCount) * 7.8 + 12.5) / 2
      run(
        accuracy, x: edge - 16.4, y: 43, advance: 7.8, scale: 0.875,
        ink: .one, count: newCount)
      glyph(.percent, x: edge - 6, y: 43, scale: 0.875, color: .one)
    } else {
      // Keep each width centred independently at 0→100% and 100→99%.
      let sign: CGFloat = oldCount < newCount ? 1 : -1
      percent(accuracy.from, oldCount, shift: -accuracy.mix * sign)
      percent(accuracy.to, newCount, shift: (1 - accuracy.mix) * sign)
    }

    let minutes = Number(seconds.to / 60, from: seconds.from / 60, mix: seconds.mix)
    let part = Number(seconds.to % 60, from: seconds.from % 60, mix: seconds.mix)
    let timerDigits = places(max(minutes.from, minutes.to))
    let timerScale = min(1, 40 / (25.5 + CGFloat(timerDigits) * 7.8))
    let colon = 298 + (CGFloat(timerDigits) * 3.9 - 5.1) * timerScale
    glyph(
      .minus, x: colon - (4.9 + CGFloat(timerDigits) * 7.8) * timerScale,
      y: 43, scale: 0.875 * timerScale, color: .one)
    run(
      minutes, x: colon - 5.9 * timerScale, y: 43, advance: 7.8 * timerScale,
      scale: 0.875 * timerScale, ink: .one, count: timerDigits)
    glyph(.colon, x: colon, y: 43, scale: 0.875 * timerScale, color: .one)
    // 1:00 -> 0:59 rolls all three changing places down together.
    run(
      part, x: colon + 13.7 * timerScale, y: 43, advance: 7.8 * timerScale,
      scale: 0.875 * timerScale, ink: .one, count: 2, fixed: true,
      descending: seconds.to < seconds.from)
  }
}
