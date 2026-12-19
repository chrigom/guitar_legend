import SwiftUI

/// The guitar enters once, independent of calibration or the first chart note.
/// A pick of light runs down each string, then excites the same Metal emitter
/// as a scored hit. Nothing is inserted into the player's round.
struct OpeningSweep {
  private let elapsed: Int

  init?(_ intro: Int?) {
    guard let intro, (2220..<3320).contains(intro) else { return nil }
    elapsed = intro
  }

  static func rise(_ intro: Int?, height: CGFloat, quiet: Bool) -> CGFloat {
    guard let intro, intro < 2420, !quiet else { return 0 }
    let remaining = min(1, CGFloat(2420 - intro) / 420)
    return height * remaining * remaining * remaining
  }

  private func age(_ lane: Int) -> CGFloat {
    CGFloat(elapsed - 2600 - lane * 90)
  }

  func reflection(_ lane: Int) -> Float {
    let t = age(lane)
    let f = Float(max(0, min(1, (t + 65) / 65, (430 - t) / 430)))
    return f * f * (3 - 2 * f)
  }

  func draw(_ ctx: HighwayOutput, top: CGFloat) {
    let line = FretLayout.center
    for lane in 0..<4 {
      let t = age(lane)
      guard t > -380, t < 430 else { continue }
      let x = FretLayout.x(lane)
      let ink = FretInstance.enamel(lane, powered: false)
      let plane = FretProjection(x: x, y: line, top: top)
      // Equal distances in world space accelerate towards the near plane.
      let length = (line - top) * FretProjection.depth / CGFloat(FretProjection.pitch)
      func light(_ distance: CGFloat, _ width: CGFloat, _ height: CGFloat, _ gain: Float) {
        guard gain > 0.001 else { return }
        let point = plane.project([0, -Float(distance), 0])
        let anchor = FretProjection(
          x: CGFloat(point.x), y: CGFloat(point.y), top: top, width: width, length: height)
        ctx.mesh(FretInstance(
          kind: .spark, projection: anchor, tint: ink, opacity: gain, additive: true))
      }
      if t < 90 {
        let fade = Float(min(1, (380 + t) / 85, (90 - t) / 90))
        let head = length * max(0, -t) / 380
        light(head + 48, 15, 150, 0.68 * fade)
        light(head + 31, 3.5, 104, 1.36 * fade)
        light(head, 27, 8, 1.12 * fade)
      }
      let glow = reflection(lane)
      light(0, 62, 52, glow * 0.58)
      light(0, 42, 4, glow * glow)
    }
    for lane in 0..<4 {
      let t = age(lane)
      guard t >= 0, t < 360 else { continue }
      let plane = FretProjection(x: FretLayout.x(lane), y: line, top: top)
      ctx.burst(plane, tint: FretInstance.enamel(lane, powered: false),
        gain: 0.82 * reflection(lane), age: Float(t) * 0.72,
        radius: 0.92, drift: Float(lane) * 0.24 - 0.36, seed: 271 + lane * 131, star: true)
    }
  }
}

struct ResumeCountdown: View {
  let elapsed: Int
  @Environment(\.quietStage) var reduceMotion
  var body: some View {
    Canvas { context, size in
      let scale = size.width / 320
      guard scale > 0 else { return }
      context.scaleBy(x: scale, y: scale)
      let h = size.height / scale
      let t = Double(elapsed % 600) / 600
      context.fill(
        Path(CGRect(x: 0, y: 0, width: 320, height: h)), with: .color(.black.opacity(0.52)))
      context.sprite(
        "countdown", max(1, 3 - elapsed / 600), x: 160, y: h / 2,
        scale: reduceMotion ? 1 : 1 + CGFloat(0.28 * pow(1 - t, 4)), alpha: min(1, (1 - t) * 5))
    }.allowsHitTesting(false)
  }
}
