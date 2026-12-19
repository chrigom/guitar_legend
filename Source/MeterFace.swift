import SwiftUI

/// Canvas follows the same draw list as Metal. The cached images are
/// needed only when rendering on a Mac or without a Metal highway.
struct MeterFace: View {
  let frame: ScoreFrame
  init(frame: ScoreFrame) { self.frame = frame }

  init(steps: Int, elapsed: Int, gold: Int) {
    frame = ScoreFrame(
      elapsed: CGFloat(elapsed), earned: CGFloat(gold), stars: CGFloat(steps) / 10,
      score: .init(0), accuracy: .init(0), seconds: .init(0))
  }

  private static let tiles: [Image] = {
    guard let sheet = ScoreTile.bitmap()?.makeImage() else { return [] }
    let zoom = CGAffineTransform(scaleX: ScoreTile.scale, y: ScoreTile.scale)
    return ScoreTile.allCases.map { mark in
      let part = sheet.cropping(to: mark.bounds.applying(zoom))!
      let mask = mark == .halo || mark == .flare || mark.rawValue >= ScoreTile.zero.rawValue
      return Image(decorative: part, scale: ScoreTile.scale)
        .renderingMode(mask ? .template : .original)
    }
  }()

  var body: some View {
    let images = Self.tiles
    Canvas(opaque: true) { g, size in
      guard !images.isEmpty else { return }
      g.scaleBy(x: size.width / 320, y: size.height / ScoreFrame.height)
      frame.paint { item in
        var context = g
        var source = context.resolve(images[item.mark.rawValue])
        if item.mark == .halo || item.mark == .flare || item.mark.rawValue >= ScoreTile.zero.rawValue {
          let rgb = item.tint
          source.shading = .color(Color(.sRGB, red: Double(rgb.x), green: Double(rgb.y), blue: Double(rgb.z)))
        }
        let area = item.region
        let box = item.mark.bounds
        context.opacity *= item.opacity
        if item.additive { context.blendMode = .plusLighter }
        if item.right < 1 || item.top > 0 {
          let cut = CGRect(x: item.rect.minX - 1, y: item.rect.minY + item.rect.height * item.top,
                           width: item.rect.width * item.right + 1, height: item.rect.height + 1)
          context.clip(to: Path(cut))
        }
        if area.size == box.size {
          context.draw(source, in: item.rect)
        } else {
          context.clip(to: Path(item.rect), style: FillStyle(antialiased: false))
          let sx = item.rect.width / area.width
          let sy = item.rect.height / area.height
          context.draw(source, in: CGRect(
            x: item.rect.minX - area.minX * sx, y: item.rect.minY - area.minY * sy,
            width: box.width * sx, height: box.height * sy))
        }
      }
    }.allowsHitTesting(false)
  }
}
