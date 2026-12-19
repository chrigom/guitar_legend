import Foundation

/// Shared between the SwiftUI layout, CAMetalLayer and the multitouch pad.
/// The drawing and charts use 320-wide coordinates. Device distances use points.
struct FretLayout: Equatable, Sendable {
  static let center: CGFloat = 422
  static let socketAspect: CGFloat = 17.0 / 27.0
  static let maximumLift: CGFloat = 128
  static let normal: Double = 1
  static let range: ClosedRange<Double> = 0...1.4
  static let preferredEdgeDistance: CGFloat = 162
  static let laneSpacing: CGFloat = 70
  static let bindingAxis = 2 * laneSpacing + 9
  // Two intermediate (position, opacity) stops shared by Metal and Canvas.
  static let neckShade = SIMD4<Float>(0.23, 0.28, 0.63, 0.51)
  // Keep the horizon soft, then block the bright stage behind the first
  // fully visible notes. The sides of the venue stay at normal exposure.
  static let contrastNeckShade = SIMD4<Float>(0.12, 0.67, 0.63, 0.77)
  static func x(_ lane: Int) -> CGFloat { 160 + (CGFloat(lane) - 1.5) * laneSpacing }

  /// Draw the stage down to the point where both metal grips have left
  /// the screen. Extend the frustum only below the original camera frame.
  struct Backdrop: Equatable {
    let height: CGFloat
    let shift: Float
    init(_ available: CGFloat, lift: CGFloat) {
      let original = max(1, available - 94)
      height = max(original, available - lift - 18)
      shift = Float((height - original) / height)
    }
  }

  let lift, points, touchInset, touchGap, centerFromEdge: CGFloat

  init(size: CGSize, home: CGFloat, preference: Double) {
    let scale = max(1, size.width) / 320
    let low = (480 - Self.center) * scale
    let available = max(0, size.height - 480 * scale)
    let factor = preference.isFinite ? min(Self.range.upperBound, max(0, preference)) : Self.normal
    // At @3x / 460 ppi, 162 pt places a thumb roughly 29.4 mm from the
    // chassis edge, including the bezel. Home-button devices keep their grip.
    let requested = home > 0 ? max(0, Self.preferredEdgeDistance - low) * factor : 0
    points = min(requested, available, Self.maximumLift * scale)
    lift = points / scale
    centerFromEdge = low + points
    touchInset = max(home, points)
    touchGap = touchInset - points
  }

  static func logicalY(_ y: CGFloat, height: CGFloat, width: CGFloat, gap: CGFloat) -> CGFloat {
    guard width > 0, y < height || (gap == 0 && y == height) else { return 500 }
    return 480 - (height + gap - y) * 320 / width
  }
}
