import CoreGraphics
import Foundation

/// A single, continuous surface from the top of the fret sockets to the
/// edge of the glass. The outlines are Swift paths, including the bevels.
/// Metal caches one rendering before play. No path tessellation per frame.
enum FretSurface {
  static let top: CGFloat = 380
  static let end = 480 + FretLayout.maximumLift
  static let size = CGSize(width: 320, height: end - top)
  static let scale = 4
  static let width = Int(size.width) * scale
  static let height = (Int(size.height) + 159) * scale
  static let colors: [UInt32] = [0x6CE02E, 0xFF414B, 0xFFD43F, 0x24B7FF]

  static func bitmap() -> CGContext? {
    guard
      let c = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    c.translateBy(x: 0, y: CGFloat(height))
    c.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
    c.saveGState()
    c.clip(to: SurfaceTile.board.bounds)
    c.translateBy(x: 0, y: -top)
    draw(in: c)
    c.restoreGState()
    StageGauges.draw(in: c)
    return c
  }

  private static func color(_ rgb: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
      red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
      blue: CGFloat(rgb & 255) / 255, alpha: alpha)
  }

  static func draw(in c: CGContext) {
    let rgb = CGColorSpaceCreateDeviceRGB()
    func path(_ points: [(CGFloat, CGFloat)]) -> CGPath {
      let p = CGMutablePath()
      p.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
      p.closeSubpath()
      return p
    }
    func stroke(_ p: CGPath, _ ink: UInt32, _ width: CGFloat, _ alpha: CGFloat = 1) {
      c.setStrokeColor(color(ink, alpha))
      c.setLineWidth(width)
      c.addPath(p)
      c.strokePath()
    }
    func gradient(_ p: CGPath, _ inks: [CGColor]) {
      let box = p.boundingBox
      let g = CGGradient(colorsSpace: rgb, colors: inks as CFArray, locations: nil)!
      c.saveGState()
      c.addPath(p)
      c.clip()
      c.drawLinearGradient(
        g, start: box.origin,
        end: CGPoint(x: box.minX, y: box.maxY), options: [])
      c.restoreGState()
    }
    func metal(_ p: CGPath, _ inks: [UInt32]) {
      gradient(p, inks.map { color($0) })
    }
    // Rectify the artwork here. The renderer projects each horizontal row
    // using the live camera. The seams are exactly half a lane from each
    // socket, including below the controls on a tall display.
    func strip(_ l: CGFloat, _ r: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGPath {
      path([(l, a), (r, a), (r, b), (l, b)])
    }
    let base = strip(11, 309, 382, end)
    metal(base, [0x16161A, 0x151519, 0x0C0D10, 0x08090D, 0x08090B])
    c.saveGState()
    c.addPath(base)
    c.clip()
    c.setLineWidth(0.65)
    c.setStrokeColor(color(0xFFFFFF, 0.024))
    for x in stride(from: -140, through: 376, by: 4) {
      c.move(to: CGPoint(x: x, y: 382))
      c.addLine(to: CGPoint(x: CGFloat(x) + 122, y: end))
    }
    c.strokePath()
    for i in -1...1 {
      let x = 160 + CGFloat(i) * FretLayout.laneSpacing
      gradient(strip(x - 0.8, x + 0.9, 449, end), [color(0x030304), color(0x000000, 0.3)])
      gradient(strip(x + 0.9, x + 1.6, 449, end), [color(0xCACACF, 0.3), color(0xFFFFFF, 0)])
    }
    c.restoreGState()
    // The metal side bindings are continuous 3D meshes, including below the pad.
    let chassis = strip(16, 304, 386, 454)
    stroke(chassis, 0x050607, 3)
    metal(chassis, [0x5E6066, 0x101113, 0x414347, 0x191A1E, 0x2A2B31, 0x08090C])
    let deck = strip(19, 301, 395, 449)
    metal(deck, [0x08090B, 0x28282C, 0x302E2E, 0x18181A, 0x09090B])
    stroke(deck, 0x050509, 1)
    metal(strip(17, 303, 387, 391), [0x17181B, 0xB4B5B8, 0x4A494F, 0x09090D])
    metal(strip(17, 303, 451, 454), [0x111113, 0x8B8C90, 0x171719])
    for i in -1...1 {
      let x = 160 + CGFloat(i) * FretLayout.laneSpacing
      let seam = strip(x - 0.58, x + 0.58, 395, 449)
      stroke(seam, 0xE6EBF0, 0.5, 0.25)
      metal(seam, [0x020203, 0x101115, 0x030405])
    }
    for lane in 0..<4 {
      let mid = FretLayout.x(lane)
      let tone = colors[lane]
      gradient(
        strip(mid - 33, mid + 33, 454, 525),
        [color(tone, 0.075), color(tone, 0.021), color(tone, 0)])
    }
  }
}
