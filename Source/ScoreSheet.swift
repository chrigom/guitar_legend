import CoreText
import SwiftUI

/// Visible edges in the 320-unit coordinate system. The atlas rectangles
/// have different amounts of clear space and never determine the alignment.
enum ScoreRow {
  static let height: CGFloat = 30
  static let midY = height / 2
  static let inset: CGFloat = 4
  static let side: CGFloat = 6
  static let span = height - 2 * inset
  static let pause = CGRect(x: side, y: inset, width: 44, height: span)
  static let plate = CGRect(x: 320 - side - 104, y: inset, width: 104, height: span)
  static let bevel: CGFloat = 5
  static let score = CGRect(
    x: plate.midX + bevel / 2 - 42, y: inset, width: 84, height: span)
  // The widest points of the stars sit just above the middle of the
  // bevel. Centre the five stars between the two outlines at that height.
  static let midX = (pause.maxX + plate.minX + bevel * 0.4) / 2
  static let spacing: CGFloat = 27
  static let line: CGFloat = 1.3
  static let radius = (span - line) / (1 + cos(CGFloat.pi / 5))

  static func starX(_ slot: Int) -> CGFloat { midX + CGFloat(slot - 2) * spacing }
}

/// The fixed shapes are rasterized from paths once before playback. The
/// header uses 320 × 48 logical points at 4x including its numeric alphabet.
enum ScoreTile: Int, CaseIterable {
  case top, bottom, plate, emptyStar, goldStar, halo, flare, needle, track, silver, gold, pause,
    ticks
  case zero, one, two, three, four, five, six, seven, eight, nine, minus, colon, percent

  static func digit(_ value: Int) -> ScoreTile {
    ScoreTile(rawValue: zero.rawValue + value)!
  }

  var bounds: CGRect {
    switch self {
    case .top: return CGRect(x: 0, y: 0, width: 4, height: 30)
    case .bottom: return CGRect(x: 4, y: 0, width: 4, height: 27)
    case .plate: return CGRect(x: 9, y: 0, width: 107, height: 29)
    case .emptyStar, .goldStar, .halo, .flare:
      return CGRect(x: 117 + 28 * (rawValue - Self.emptyStar.rawValue), y: 0, width: 26, height: 27)
    case .needle: return CGRect(x: 229, y: 0, width: 12, height: 11)
    case .track: return CGRect(x: 243, y: 0, width: 16, height: 12)
    case .silver: return CGRect(x: 261, y: 0, width: 14, height: 10)
    case .gold: return CGRect(x: 277, y: 0, width: 14, height: 10)
    case .pause: return CGRect(x: 229, y: 14, width: 46, height: 28)
    case .ticks: return CGRect(x: 0, y: 45, width: 228, height: 3)
    default:
      return CGRect(x: 9 + (rawValue - Self.zero.rawValue) * 14, y: 29, width: 14, height: 16)
    }
  }

  static let scale: CGFloat = 4
  static func bitmap() -> CGContext? {
    guard
      let c = CGContext(
        data: nil, width: Int(320 * scale), height: Int(48 * scale), bitsPerComponent: 8,
        bytesPerRow: Int(320 * scale) * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    c.translateBy(x: 0, y: CGFloat(c.height))
    c.scaleBy(x: scale, y: -scale)
    let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, 16, nil)!
    let alphabet = Array("0123456789-:%".utf16)
    for mark in allCases {
      c.saveGState()
      c.clip(to: mark.bounds)
      c.translateBy(x: mark.bounds.minX, y: mark.bounds.minY)
      mark.draw(in: c, font: font, alphabet: alphabet)
      c.restoreGState()
    }
    return c
  }

  private func draw(in c: CGContext, font: CTFont, alphabet: [UInt16]) {
    let box = CGRect(origin: .zero, size: bounds.size)
    let mid = CGPoint(x: box.midX, y: box.midY)
    let rgb = CGColorSpaceCreateDeviceRGB()
    func ink(_ value: UInt32, _ a: CGFloat = 1) -> CGColor {
      CGColor(
        red: CGFloat(value >> 16) / 255, green: CGFloat((value >> 8) & 255) / 255,
        blue: CGFloat(value & 255) / 255, alpha: a)
    }
    func fill(_ shape: CGPath, _ color: CGColor) {
      c.setFillColor(color)
      c.addPath(shape)
      c.fillPath()
    }
    func stroke(_ shape: CGPath, _ color: CGColor, _ width: CGFloat) {
      c.setStrokeColor(color)
      c.setLineWidth(width)
      c.setLineJoin(.round)
      c.addPath(shape)
      c.strokePath()
    }
    func band(_ shape: CGPath, _ colors: [CGColor]) {
      let rect = shape.boundingBox
      let g = CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: nil)!
      c.saveGState()
      c.addPath(shape)
      c.clip()
      c.drawLinearGradient(
        g, start: rect.origin, end: CGPoint(x: rect.minX, y: rect.maxY), options: [])
      c.restoreGState()
    }
    func round(_ rect: CGRect, _ r: CGFloat) -> CGPath {
      CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
    }
    let white = ink(0xFFFFFF)
    let honey = ink(0xFFE273)
    let amber = ink(0xFFB32A)
    switch self {
    case .top:
      band(CGPath(rect: box, transform: nil), [ink(0x0C0D10), ink(0x17181D)])
    case .bottom:
      band(CGPath(rect: box, transform: nil), [ink(0x17181D), ink(0x0B0B10)])
      c.setFillColor(ink(0xFFFFFF, 0.13))
      // Leave a texel before the separator so subpixel coverage of this
      // row cannot brighten the outer margins of the row above.
      c.fill(CGRect(x: 0, y: 0.25, width: 4, height: 0.5))
      c.setFillColor(ink(0xFFB32A, 0.33))
      c.fill(CGRect(x: 0, y: 26.2, width: 4, height: 0.8))
    case .plate:
      // Clip the rim to the silhouette. Stroking the sloped edge on
      // its centre otherwise makes the upper corner protrude.
      let left = mid.x - ScoreRow.plate.width / 2
      let right = mid.x + ScoreRow.plate.width / 2
      let top = mid.y - ScoreRow.span / 2
      let bottom = mid.y + ScoreRow.span / 2
      let foot = left + ScoreRow.bevel
      let badge = StageInk.polygon([(left, top), (right, top), (right, bottom), (foot, bottom)])
        .cgPath
      c.addPath(badge)
      c.clip()
      band(badge, [ink(0x07080A), ink(0x0C0D10), ink(0x050608)])
      stroke(badge, ink(0xFFFFFF, 0.16), 1.5)
      let edge = StageInk.polygon([
        (left, top), (left + 1.5, top), (foot + 1.5, bottom), (foot, bottom),
      ]).cgPath
      fill(edge, ink(0xFFB32A, 0.90))
    case .emptyStar, .goldStar:
      // A five-point star is taller above its radial origin. Centre its
      // actual outline, without altering the stars on the other screens.
      func star(_ radius: CGFloat) -> CGPath {
        let path = StageInk.star(.zero, radius).cgPath
        let box = path.boundingBoxOfPath
        var transform = CGAffineTransform(translationX: mid.x - box.midX, y: mid.y - box.midY)
        return path.copy(using: &transform)!
      }
      let outer = star(ScoreRow.radius)
      let inner = star(ScoreRow.radius * 0.54)
      fill(outer, ink(0x121215))
      if self == .emptyStar {
        stroke(outer, ink(0x666970), ScoreRow.line)
        fill(inner, ink(0x383940))
      } else {
        stroke(outer, ink(0xFFB32A, 0.29), 2.65)
        fill(outer, ink(0xFFB32A, 0.21))
        let ridge = outer.copy(
          strokingWithWidth: ScoreRow.line, lineCap: .round, lineJoin: .round, miterLimit: 1)
        let colors = [honey, ink(0xFFBC24), ink(0xFF8A00)]
        band(ridge, colors)
        band(inner, colors)
      }
    case .halo:
      let colors = [white, ink(0xFFFFFF, 0.70), ink(0xFFFFFF, 0.15), ink(0xFFFFFF, 0)]
      let g = CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: nil)!
      c.drawRadialGradient(
        g, startCenter: mid, startRadius: 0, endCenter: mid, endRadius: 13, options: [])
    case .flare:
      let glint = StageInk.polygon([
        (13, 0.5), (14.85, 11.65), (26, 13.5), (14.85, 15.35), (13, 26.5),
        (11.15, 15.35), (0, 13.5), (11.15, 11.65),
      ]).cgPath
      fill(glint, white)
    case .needle:
      let arrow = StageInk.polygon([(2.2, 1), (9.8, 1), (6, 8)]).cgPath
      stroke(arrow, ink(0, 0.88), 1.3)
      fill(arrow, white)
    case .track:
      let shape = round(box.insetBy(dx: 1, dy: 1), 2)
      band(shape, [ink(0), ink(0x22232A)])
      stroke(shape, ink(0xFFFFFF, 0.20), 0.8)
    case .silver, .gold:
      let colors = self == .gold ? [honey, amber, ink(0xE47810)] : [ink(0x93949B), ink(0x43464E)]
      band(round(box, 2), colors)
    case .pause:
      let button = CGRect(
        x: mid.x - ScoreRow.pause.width / 2, y: mid.y - ScoreRow.span / 2,
        width: ScoreRow.pause.width, height: ScoreRow.span)
      let capsule = round(button.insetBy(dx: 0.375, dy: 0.375), ScoreRow.span / 2 - 0.375)
      band(capsule, [ink(0xFFB32A, 0.22), ink(0xFFB32A, 0.055)])
      stroke(capsule, ink(0xFFB32A, 0.48), 0.75)
      for x: CGFloat in [mid.x - 5, mid.x + 1.75] {
        let bar = round(CGRect(x: x, y: mid.y - 6, width: 3.25, height: 12), 0.58)
        c.setShadow(offset: .zero, blur: 20, color: ink(0xFFBD41, 0.87))
        fill(bar, honey)
      }
    case .ticks:
      c.setFillColor(ink(0xFFFFFF, 0.36))
      for x in 1..<12 { c.fill(CGRect(x: CGFloat(x * 19), y: 0, width: 0.65, height: 2.55)) }
    default:
      var code = alphabet[rawValue - Self.zero.rawValue]
      var glyph: CGGlyph = 0
      guard CTFontGetGlyphsForCharacters(font, &code, &glyph, 1),
        let path = CTFontCreatePathForGlyph(font, glyph, nil)
      else { return }
      let b = path.boundingBoxOfPath
      // SF Pro's percent sign is wider than a digit. Reserve two texels
      // on either edge for bilinear sampling without changing the slots.
      let margin = 4 / Self.scale
      let fit = min(1, (box.width - margin) / b.width, (box.height - margin) / b.height)
      c.translateBy(x: mid.x - b.midX * fit, y: mid.y + b.midY * fit)
      c.scaleBy(x: fit, y: -fit)
      fill(path, white)
    }
  }
}
