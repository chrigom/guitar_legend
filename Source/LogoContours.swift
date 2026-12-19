import CoreGraphics

/// Original, hand-built lettering shared by the SwiftUI menu and both
/// Icon Composer layers. Coordinates describe straight-sided counters at a
/// nominal cap height of 160. Apply the same oblique cut to both lines.
enum Wordmark {
  private struct Letter {
    let width: Int
    let outlines: [[Int]]
    init(_ width: Int, _ contours: [Int]...) {
      self.width = width
      outlines = contours
    }
  }

  private static let g = Letter(
    116,
    [
      25, 0, 116, 0, 116, 43, 76, 43, 76, 33, 41, 33, 41, 127, 76, 127,
      76, 96, 59, 96, 59, 65, 116, 65, 116, 137, 93, 160, 0, 160, 0, 25,
    ])
  private static let u = Letter(
    112,
    [
      0, 0, 41, 0, 41, 127, 71, 127, 71, 0, 112, 0,
      112, 136, 88, 160, 24, 160, 0, 136,
    ])
  private static let i = Letter(42, [0, 0, 42, 0, 42, 160, 0, 160])
  private static let t = Letter(
    110, [0, 0, 110, 0, 110, 35, 76, 35, 76, 160, 34, 160, 34, 35, 0, 35])
  private static let a = Letter(
    121,
    [25, 0, 97, 0, 121, 160, 80, 160, 76, 128, 45, 128, 41, 160, 0, 160],
    [49, 96, 72, 96, 64, 31, 57, 31])
  private static let r = Letter(
    116,
    [
      0, 0, 92, 0, 115, 23, 115, 79, 94, 99, 123, 160,
      77, 160, 55, 105, 41, 105, 41, 160, 0, 160,
    ], [41, 33, 74, 33, 74, 73, 41, 73])
  private static let l = Letter(93, [0, 0, 42, 0, 42, 125, 93, 125, 93, 160, 0, 160])
  private static let e = Letter(
    99,
    [
      0, 0, 99, 0, 99, 34, 41, 34, 41, 62, 89, 62,
      89, 95, 41, 95, 41, 126, 99, 126, 99, 160, 0, 160,
    ])
  private static let n = Letter(
    120,
    [
      0, 0, 42, 0, 82, 85, 82, 0, 120, 0, 120, 160, 79, 160, 38, 77, 38, 160, 0, 160,
    ])
  private static let d = Letter(
    116,
    [
      0, 0, 91, 0, 116, 25, 116, 135, 91, 160, 0, 160,
    ], [41, 33, 74, 33, 74, 127, 41, 127])

  private static func path(_ coords: [Int], x: Double, y: Double, sx: Double, sy: Double) -> String
  {
    var text = ""
    for k in stride(from: 0, to: coords.count, by: 2) {
      let u = x + Double(coords[k]) * sx
      let v = y + Double(coords[k + 1]) * sy
      let px = (u - 0.145 * (v - 338)).rounded()
      let py = (v - 0.085 * (u - 450)).rounded()
      text += "\(k == 0 ? "M" : "L") \(Int(px)) \(Int(py)) "
    }
    return text + "Z"
  }
  private static func line(_ letters: [Letter], at y: Double, height: Double) -> [String] {
    let spacing = 15
    let span = letters.reduce(0) { $0 + $1.width } + (letters.count - 1) * spacing
    let sx = 710.0 / Double(span)
    var x = 95.0
    return letters.map { letter in
      defer { x += Double(letter.width + spacing) * sx }
      return letter.outlines.map { path($0, x: x, y: y, sx: sx, sy: height / 160) }
        .joined(separator: " ")
    }
  }
  static let glyphs =
    line([g, u, i, t, a, r], at: 119, height: 194)
    + line([l, e, g, e, n, d], at: 330, height: 209)
  // Two tapered guitar strings meet at a lightning-shaped downstroke.
  private static let strings = path(
    [
      95, 556, 493, 556, 462, 586, 796, 556, 414, 634, 452, 589,
    ], x: 0, y: 0, sx: 1, sy: 1)
  static let plate =
    "M 153 147 L 812 91 L 832 117 L 780 476 L 750 511 L 764 527 L 371 637 L 416 589 L 63 586 L 122 179 Z"
  static let all = glyphs.joined(separator: " ") + " " + strings
}

extension Wordmark {
  static func contour(_ text: String) -> CGPath {
    let tokens = text.split(separator: " ")
    let p = CGMutablePath()
    var i = 0
    func point() -> CGPoint {
      defer { i += 2 }
      return CGPoint(x: Double(tokens[i])!, y: Double(tokens[i + 1])!)
    }
    while i < tokens.count {
      let op = tokens[i]
      i += 1
      switch op {
      case "M": p.move(to: point())
      case "L": p.addLine(to: point())
      case "Q":
        let a = point()
        p.addQuadCurve(to: point(), control: a)
      case "C":
        let a = point()
        let b = point()
        p.addCurve(to: point(), control1: a, control2: b)
      case "Z": p.closeSubpath()
      default: fatalError("Path command \(op)")
      }
    }
    return p
  }
}
