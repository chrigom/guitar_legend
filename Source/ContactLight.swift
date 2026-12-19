import Foundation

/// The impact on the fret plane is timed independently of the 33 ms
/// flame animation. This rectangle is in socket-local units. The renderer
/// projects the expanding ring onto the socket and keeps its centre fixed.
struct ContactLight {
  let rect: CGRect
  let strength: Double
  let rgb: SIMD3<Float>
  private static let lanes: [SIMD3<Float>] = [
    [0.46, 1, 0.19], [1, 0.26, 0.29], [1, 0.82, 0.15], [0.14, 0.61, 1],
  ]
  init?(hit: RoundState.Hit, lane: Int, time: Double) {
    let t = (time - Double(hit.time)) / 180
    guard hit.direction == 0, hit.mask != 16, (0..<4).contains(lane), t >= 0, t < 1 else {
      return nil
    }
    let x = FretLayout.x(lane)
    let rest = (1 - t) * (1 - t)
    let radius = CGFloat(1 - rest)
    let w: CGFloat = 34 + 36 * radius
    let h = w * FretLayout.socketAspect
    let origin = CGPoint(x: x - w / 2, y: FretLayout.center - h / 2)
    rect = CGRect(origin: origin, size: CGSize(width: w, height: h))
    let tail = min(1, (1 - t) / 0.35)
    let fade = tail * tail * (3 - 2 * tail)
    strength = (hit.star || hit.blue ? 0.985 : 0.92) * (1 - 0.15 * t) * fade * fade
    rgb =
      hit.blue
      ? SIMD3<Float>(0.12, 0.86, 1)
      : Self.lanes[lane]
  }
}
