import SwiftUI

struct StageSection: View {
  let title: String
  var scale: CGFloat = 1
  var leading = false
  var body: some View {
    Text(title).font(.stage(.secondaryControl, scale: scale))
      .foregroundStyle(StageInk.honey).lineLimit(1).minimumScaleFactor(0.73)
      .padding(.horizontal, 16 * scale)
      .frame(maxWidth: .infinity, alignment: leading ? .leading : .center)
      .frame(height: 32 * scale)
      .background(
        LinearGradient(
          colors: [Color(rgb: 0x33231A), Color(rgb: 0x221C19), StageInk.deck],
          startPoint: .leading, endPoint: .trailing)
      )
      .overlay(alignment: .leading) {
        StageInk.amber.opacity(0.53).frame(width: 2 * scale, height: 14 * scale)
      }
  }
}

struct StageCell: View {
  var highlighted = false
  var body: some View {
    Color(rgb: highlighted ? 0x37251A : 0x141519)
      .overlay(alignment: .bottom) {
        Color.white.opacity(0.105).frame(height: 0.65).padding(.leading, 16)
      }.allowsHitTesting(false)
  }
}

struct MedalIcon: View {
  let tier: Int
  var lit = true
  private static let tones: [[Color]] = [
    [Color(rgb: 0xFFD8B8), Color(rgb: 0xEC9656), Color(rgb: 0xA45424)],
    [.white, Color(rgb: 0xCCD8EA), Color(rgb: 0x7E899F)],
    [Color(rgb: 0xFFF4AE), StageInk.amber, Color(rgb: 0xE27A13)],
  ]
  var body: some View {
    Canvas { context, size in
      let scale = min(size.width, size.height) / 48
      context.translateBy(x: (size.width - 48 * scale) * 0.5, y: (size.height - 48 * scale) * 0.5)
      context.scaleBy(x: scale, y: scale)
      let palette =
        lit
        ? Self.tones[(0...2).contains(tier) ? tier : 2]
        : [Color(rgb: 0x53545B), Color(rgb: 0x3B3D43), Color(rgb: 0x2D2E35)]
      let center = CGPoint(x: 24, y: 20)
      if lit { StageInk.halo(context, center, radius: 21, color: palette[1], opacity: 0.52) }
      let ribbon = StageInk.polygon([
        (14, 26), (34, 26), (37, 44), (29, 41), (24, 46), (19, 41), (11, 44),
      ])
      context.fill(ribbon, with: StageInk.band(ribbon.boundingRect, [palette[2], palette[1]]))
      let outer = Path(ellipseIn: CGRect(x: 9, y: 5, width: 30, height: 30))
      context.fill(outer, with: StageInk.band(outer.boundingRect, palette))
      context.stroke(outer, with: .color(StageInk.deck), lineWidth: 1.55)
      context.stroke(
        Path(ellipseIn: CGRect(x: 12, y: 8, width: 24, height: 24)),
        with: .color(StageInk.deck.opacity(0.56)), lineWidth: 1.35)
      let star = StageInk.star(center, 9.3)
      context.fill(star, with: .color(StageInk.deck))
      if lit {
        context.fill(
          StageInk.star(center, 5.75), with: StageInk.band(star.boundingRect, [.white, palette[0]]))
      }
    }.accessibilityHidden(true).allowsHitTesting(false)
  }
}

/// One animated scalar keeps the hot leading edge on the progress fill,
/// even for short values and while a list row is being recycled.
struct ProgressRail: View, Animatable {
  nonisolated var fraction: CGFloat
  nonisolated var animatableData: CGFloat {
    get { fraction }
    set { fraction = newValue }
  }
  var body: some View {
    Canvas { context, size in
      let w = size.width
      let h = size.height
      let track = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: h * 0.34)
      context.fill(track, with: .color(Color(rgb: 0x292A30)))
      context.stroke(track, with: .color(.white.opacity(0.13)), lineWidth: 0.75)
      let edge = w * max(0, min(1, fraction))
      guard edge > 0 else { return }
      // Flatten the tip over the last few points. At 100% the fill and
      // track share exactly the same rounded cap, including both corners.
      let inset = min(edge * 0.38, h * 0.36, w - edge)
      let shape = StageInk.polygon([
        (0, 0), (edge - inset, 0), (edge, h * 0.5), (edge - inset, h), (0, h),
      ])
      var clipped = context
      clipped.clip(to: track)
      clipped.fill(
        shape,
        with: StageInk.band(
          shape.boundingRect,
          [Color(rgb: 0xD87212), StageInk.amber, StageInk.honey], horizontal: true))
      StageInk.halo(
        clipped, CGPoint(x: edge - inset, y: h * 0.5), radius: h * 1.1, color: StageInk.honey,
        opacity: 0.42)
    }.accessibilityHidden(true)
  }
}
