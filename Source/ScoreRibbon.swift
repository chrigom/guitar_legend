import CoreText
import SwiftUI

struct ScoreGrid {
  let height: CGFloat
  var rankY: CGFloat { height - 151 }
  func y(_ index: Int) -> CGFloat {
    let first = 88 + max(0, height - 480) * 0.20
    let last = rankY - 62
    return first + CGFloat(index) * (last - first) / 3
  }
}

/// CoreText advances set the spacing. The actual outline, including the
/// comma if present, sets the optical centre of every run independently.
@MainActor
private struct ScoreInk {
  private struct Glyph {
    let path: CGPath
    let advance: CGFloat
  }
  private static let alphabet: [UInt16: Glyph] = {
    let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, 25, nil)!
    var result = [UInt16: Glyph]()
    for code in "0123456789,%ABCDEFGHIJKLMNOPQRSTUVWXYZ".utf16 {
      var character = code
      var glyph: CGGlyph = 0
      var advance = CGSize.zero
      guard CTFontGetGlyphsForCharacters(font, &character, &glyph, 1),
        let path = CTFontCreatePathForGlyph(font, glyph, nil)
      else { continue }
      CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, &advance, 1)
      result[code] = Glyph(path: path, advance: advance.width)
    }
    return result
  }()
  let path: Path
  let width: CGFloat
  let height: CGFloat

  init(_ value: String, size: CGFloat) {
    let run = CGMutablePath()
    var pen: CGFloat = 0
    for code in value.utf16 {
      guard let glyph = Self.alphabet[code] else { continue }
      run.addPath(glyph.path, transform: CGAffineTransform(translationX: pen, y: 0))
      pen += glyph.advance
    }
    let b = run.boundingBoxOfPath
    let scale = size / 25
    width = b.width * scale
    height = b.height * scale
    var transform = CGAffineTransform(
      a: scale, b: 0, c: 0, d: -scale, tx: -b.minX * scale, ty: b.midY * scale)
    path = Path(run.copy(using: &transform) ?? run)
  }

  func at(_ x: CGFloat, _ midY: CGFloat, scale: CGFloat = 1) -> Path {
    path.applying(CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: x, ty: midY))
  }
}

@MainActor
struct ScoreColumn {
  static let titles = ["SCORE", "ACCURACY", "NOTES", "CHALLENGES"]
  fileprivate static let labels = titles.map { ScoreInk($0, size: 11.25) }
  fileprivate static let best = ScoreInk("BEST", size: 9)
  fileprivate static let units: [ScoreInk?] = [
    nil, ScoreInk("%", size: 15), ScoreInk("SP", size: 15), ScoreInk("SP", size: 15),
  ]
  private static let formatter = IntegerFormatStyle<Int>.number.locale(Locale(identifier: "en_US"))
  static func digits(_ value: Int) -> String { value.formatted(formatter) }
  static let gutter: CGFloat = 4
  let width: CGFloat
  let scale: CGFloat

  static func runWidth(_ row: Int, digits: CGFloat) -> CGFloat {
    digits + (units[row].map { $0.width + gutter } ?? 0)
  }

  init(_ totals: [Int]) {
    precondition(totals.count == 4)
    let widest =
      totals.indices.map { index in
        let run = ScoreInk(Self.digits(totals[index]), size: 25)
        return Self.runWidth(index, digits: run.width)
      }.max() ?? 0
    // Keep room for the instrument symbol, the bevel and the two captions.
    // The width depends only on the four final values, never the counter.
    let inset: CGFloat = 50
    let caption = max(Self.labels[1].width + 62, Self.labels[3].width + 32)
    width = min(196, ceil(max(widest + inset, caption)))
    scale = min(1, (width - inset) / max(1, widest))
  }
}

/// Each symbol has a 16-point ink height. The note uses a broad flag
/// and head to give it the same apparent weight as the cup.
private enum ScoreMark {
  static let shapes = (0..<4).map { make($0) }
  private static func make(_ row: Int) -> Path {
    var p = Path()
    switch row {
    case 0:
      for i in 0..<10 {
        let a = Double(i) * .pi / 5
        let r = i.isMultiple(of: 2) ? 8.84 : 4.82
        let pt = CGPoint(x: 8 + sin(a) * r, y: 8.84 - cos(a) * r)
        if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
      }
      p.closeSubpath()
    case 1:
      p.addEllipse(in: CGRect(x: 0, y: 0, width: 16, height: 16))
      p.addEllipse(in: CGRect(x: 2.2, y: 2.2, width: 11.6, height: 11.6))
      p.addEllipse(in: CGRect(x: 5.2, y: 5.2, width: 5.6, height: 5.6))
      for i in 0..<4 {
        let mark = Path(CGRect(x: -0.75, y: -5.76, width: 1.5, height: 1.55))
        p.addPath(
          mark,
          transform: CGAffineTransform(translationX: 8, y: 8)
            .rotated(by: CGFloat(i) * .pi / 2))
      }
    case 2:
      p.move(to: CGPoint(x: 6, y: 0))
      p.addLine(to: CGPoint(x: 9.5, y: 0))
      p.addCurve(
        to: CGPoint(x: 15.5, y: 4.1),
        control1: CGPoint(x: 10, y: 2.3), control2: CGPoint(x: 15, y: 2))
      p.addCurve(
        to: CGPoint(x: 13.5, y: 9.8),
        control1: CGPoint(x: 16.4, y: 6.4), control2: CGPoint(x: 15, y: 8.9))
      p.addQuadCurve(to: CGPoint(x: 9.4, y: 5.7), control: CGPoint(x: 14.3, y: 6))
      p.addLine(to: CGPoint(x: 9.4, y: 11.7))
      p.addCurve(
        to: CGPoint(x: 0, y: 13.5),
        control1: CGPoint(x: 9.4, y: 16.4), control2: CGPoint(x: 0.4, y: 18))
      p.addCurve(
        to: CGPoint(x: 6, y: 9.1),
        control1: CGPoint(x: -0.5, y: 10.1), control2: CGPoint(x: 3.2, y: 8.5))
      p.closeSubpath()
    default:
      p.move(to: CGPoint(x: 3.2, y: 0))
      p.addLine(to: CGPoint(x: 12.8, y: 0))
      p.addLine(to: CGPoint(x: 12.8, y: 1.4))
      p.addLine(to: CGPoint(x: 16.6, y: 1.4))
      p.addQuadCurve(to: CGPoint(x: 11.6, y: 8.5), control: CGPoint(x: 17.4, y: 7.3))
      p.addQuadCurve(to: CGPoint(x: 9.2, y: 10.5), control: CGPoint(x: 10.9, y: 10))
      p.addLine(to: CGPoint(x: 9.2, y: 12.4))
      p.addQuadCurve(to: CGPoint(x: 12, y: 13.9), control: CGPoint(x: 9.4, y: 13.9))
      p.addLine(to: CGPoint(x: 12.8, y: 16))
      p.addLine(to: CGPoint(x: 3.2, y: 16))
      p.addLine(to: CGPoint(x: 4, y: 13.9))
      p.addQuadCurve(to: CGPoint(x: 6.8, y: 12.4), control: CGPoint(x: 6.6, y: 13.9))
      p.addLine(to: CGPoint(x: 6.8, y: 10.5))
      p.addQuadCurve(to: CGPoint(x: 4.4, y: 8.5), control: CGPoint(x: 5.1, y: 10))
      p.addQuadCurve(to: CGPoint(x: -0.6, y: 1.4), control: CGPoint(x: -1.4, y: 7.3))
      p.addLine(to: CGPoint(x: 3.2, y: 1.4))
      p.closeSubpath()
      for sign: CGFloat in [-1, 1] {
        p.move(to: CGPoint(x: 8 + 4.7 * sign, y: 3.1))
        p.addLine(to: CGPoint(x: 8 + 6.8 * sign, y: 3.1))
        p.addQuadCurve(
          to: CGPoint(x: 8 + 4.4 * sign, y: 6.4), control: CGPoint(x: 8 + 6.6 * sign, y: 5.8))
        p.closeSubpath()
      }
      for i in 0..<10 {
        let theta = Double(i) * .pi / 5
        let radius = i.isMultiple(of: 2) ? 3.60 : 1.86
        let point = CGPoint(x: 8 + sin(theta) * radius, y: 4.82 - cos(theta) * radius)
        if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
      }
      p.closeSubpath()
    }
    let b = p.cgPath.boundingBoxOfPath
    let k = 16 / b.height
    let horizontal = k * (row == 2 ? 1.095 : row == 3 ? 0.96 : 1.0)
    return p.applying(
      CGAffineTransform(
        a: horizontal, b: 0, c: 0, d: k, tx: 8 - b.midX * horizontal, ty: -b.minY * k))
  }
}

struct ScoreRibbon: View {
  let column: ScoreColumn
  let row: Int
  let value: Int
  let best: Bool
  var sweep: Double = 1
  var impact: Double = 0

  var body: some View {
    let digits = ScoreColumn.digits(value)
    let number = ScoreInk(digits, size: 25)
    let label = ScoreColumn.labels[row]
    let tag = ScoreColumn.best
    let unit = ScoreColumn.units[row]
    let width = column.width
    let combined = ScoreColumn.runWidth(row, digits: number.width)
    let scale = min(column.scale, (width - 47) / combined)
    let symbol: CGFloat = 21
    let start = (width + 11 - combined * scale - symbol) / 2
    let left: CGFloat = best ? 55 : 19
    ZStack(alignment: .topLeading) {
      Canvas { context, _ in
        func shape(_ points: [(CGFloat, CGFloat)]) -> Path {
          var p = Path()
          p.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
          p.closeSubpath()
          return p
        }
        let base = shape([(11, 0), (width, 0), (width, 54), (20, 54), (0, 33)])
        context.fill(
          base,
          with: .linearGradient(
            Gradient(colors: [Color(white: 0.145), Color(white: 0.052), .black]),
            startPoint: .zero, endPoint: CGPoint(x: 0, y: 36)))
        context.stroke(base, with: .color(.white.opacity(0.25)), lineWidth: 0.6)
        for i in 0..<3 {
          let x = CGFloat(i) * 3.1
          let slash = shape([(x + 12, 1), (x + 13.4, 1), (x + 3, 32), (x + 1.6, 32)])
          context.fill(
            slash, with: .color(i == 0 ? .white.opacity(0.27) : .white.opacity(0.09)))
        }
        let band = shape([(5, 34), (width, 34), (width, 52), (21, 52)])
        context.fill(
          band,
          with: .linearGradient(
            Gradient(colors: [Color(white: 0.77), Color(white: 0.96), .white]),
            startPoint: CGPoint(x: 8, y: 43), endPoint: CGPoint(x: width / 2, y: 43)))
        if sweep > 0 && sweep < 1 {
          var c = context
          c.clip(to: base)
          let x = (width + 64) * sweep - 32
          let shine = shape([(x - 18, 0), (x + 32, 0), (x + 12, 54), (x - 38, 54)])
          c.fill(
            shine,
            with: .linearGradient(
              Gradient(colors: [.clear, Color.yellow.opacity(0.20), .white.opacity(0.32), .clear]),
              startPoint: CGPoint(x: x - 25, y: 17), endPoint: CGPoint(x: x + 17, y: 32)))
        }
        if impact > 0 {
          var c = context
          c.clip(to: base)
          c.stroke(base, with: .color(.yellow.opacity(impact)), lineWidth: 1.7)
        }
        if best {
          context.fill(
            shape([(2, 34), (45, 34), (54, 43), (45, 52), (2, 52), (10, 43)]),
            with: .color(.black))
          let badge = shape([(6, 35), (40, 35), (48, 43), (40, 51), (6, 51), (13, 43)])
          context.fill(
            badge,
            with: .linearGradient(
              Gradient(colors: [
                Color(red: 1, green: 0.93, blue: 0.42), Color(red: 1, green: 0.63, blue: 0.05),
              ]),
              startPoint: CGPoint(x: 28, y: 35), endPoint: CGPoint(x: 28, y: 51)))
          context.fill(
            shape([(42, 35), (44, 35), (52, 43), (44, 51), (42, 51), (50, 43)]),
            with: .color(.white))
          context.fill(tag.at(26.75 - tag.width / 2, 43), with: .color(.black))
        }
        context.fill(
          label.at((width + left - 6 - label.width) / 2, 43), with: .color(.black))
        context.fill(
          ScoreMark.shapes[row].offsetBy(dx: start, dy: 9),
          with: .linearGradient(
            Gradient(colors: [Color(red: 1, green: 0.91, blue: 0.32), .orange]),
            startPoint: CGPoint(x: start, y: 9), endPoint: CGPoint(x: start, y: 25)),
          style: FillStyle(eoFill: true))
        let x = start + symbol
        context.fill(number.at(x, 17, scale: scale), with: .color(.white))
        if let unit {
          let dx = (number.width + ScoreColumn.gutter) * scale
          context.fill(unit.at(x + dx, 17, scale: scale), with: .color(Color(white: 0.86)))
        }
      }
    }
    .frame(width: width, height: 54)
    .environment(\.layoutDirection, .leftToRight)
    .accessibilityRepresentation {
      VStack(spacing: 0) {
        Text(verbatim: digits).frame(height: 34)
        HStack {
          if best { Text("BEST") }
          Text(verbatim: ScoreColumn.titles[row])
        }.frame(height: 18)
      }
    }
  }
}
