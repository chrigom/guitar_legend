import SwiftUI

struct WordmarkView: View {
  private static let lettering = Path(Wordmark.contour(Wordmark.all))
  private static let plate = Path(Wordmark.contour(Wordmark.plate))
  var body: some View {
    Canvas { context, size in
      let scale = min(size.width / 900, size.height / 724)
      context.translateBy(x: (size.width - 900 * scale) / 2, y: (size.height - 724 * scale) / 2)
      context.scaleBy(x: scale, y: scale)
      let mark = Self.lettering
      let plate = Self.plate
      let bounds = mark.boundingRect
      func line(_ width: CGFloat, _ ink: GraphicsContext.Shading) {
        context.stroke(plate, with: ink, style: StrokeStyle(lineWidth: width, lineJoin: .round))
      }
      var shadow = context
      shadow.translateBy(x: -5, y: 12)
      shadow.stroke(
        plate, with: .color(.black.opacity(0.58)),
        style: StrokeStyle(lineWidth: 60, lineJoin: .round))
      line(
        56,
        StageInk.band(
          bounds,
          [
            StageInk.amber.opacity(0.86), StageInk.silver.opacity(0.46),
            StageInk.amber.opacity(0.66),
          ]))
      // Strokes straddle the path. Cover the inner half of the rim as
      // well as the plate so the rim never crosses a letter or counter.
      let enamel = GraphicsContext.Shading.color(Color(rgb: 0x07070A))
      context.fill(plate, with: enamel)
      line(49, enamel)
      context.fill(mark, with: .color(.white), style: FillStyle(eoFill: true))
    }.accessibilityElement(children: .ignore).accessibilityLabel("Guitar Legend").allowsHitTesting(
      false)
  }
}
