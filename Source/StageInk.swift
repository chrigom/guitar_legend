import SwiftUI

/// Explicit SF Pro sizes keep the stage legible on both iOS and macOS.
/// A Screen320 already scales its contents. Native controls use points.
struct StageType: Sendable {
  let size: CGFloat
  let weight: Font.Weight
  let width: Font.Width
  private init(_ size: CGFloat, _ weight: Font.Weight, width: Font.Width = .standard) {
    self.size = size
    self.weight = weight
    self.width = width
  }

  static let display = Self(28, .bold)
  static let play = Self(24, .bold)
  static let title = Self(22, .bold)
  static let heading = Self(19, .bold)
  static let control = Self(17, .bold)
  static let body = Self(17, .regular)
  static let detail = Self(15, .medium)
  static let secondaryControl = Self(15, .bold)
  static let caption = Self(13, .medium)
  static let badge = Self(13, .bold)
  static let tab = Self(12, .bold, width: .condensed)
}

extension Font {
  #if FONT_SAMPLES
    // Only the standalone comparison tool installs a sample.
    nonisolated(unsafe) private static var sample: ((CGFloat) -> Font)?
    static func sampleMenu(_ font: @escaping (CGFloat) -> Font) { sample = font }
  #endif

  static func stage(_ role: StageType, scale: CGFloat = 1) -> Font {
    #if FONT_SAMPLES
      if let sample, role.weight == .bold { return sample(role.size * scale) }
    #endif
    return .system(size: role.size * scale, weight: role.weight).width(role.width)
  }
}

/// Fixed artwork has room for a single line. Keep the cap height of long
/// labels by using the narrower SF Pro width before reducing the point size.
struct StageFittedText: View {
  let title: String
  let role: StageType
  var body: some View {
    ViewThatFits(in: .horizontal) {
      Text(verbatim: title).font(.stage(role)).fixedSize()
      Text(verbatim: title).font(.stage(role).width(.condensed))
        .lineLimit(1).minimumScaleFactor(0.9)
    }
  }
}

/// Use in flexible rows. Fixed-size game artwork uses the same roles
/// through Font.stage so the frame and the text scale together.
private struct ScaledStageText: ViewModifier {
  let role: StageType
  @ScaledMetric(relativeTo: .body) private var factor: CGFloat = 1
  func body(content: Content) -> some View {
    content.font(.stage(role, scale: factor))
  }
}

extension View {
  func stageText(_ role: StageType) -> some View {
    modifier(ScaledStageText(role: role))
  }

  /// Always keep the visible symbol and its square hit area concentric.
  func stageSquare(_ side: CGFloat = StageMetrics.minimumTarget) -> some View {
    frame(width: side, height: side).contentShape(Rectangle())
  }
}

enum StageMetrics {
  static let inset: CGFloat = 20
  static let gap: CGFloat = 10
  static let controlHeight: CGFloat = 52
  static let minimumTarget: CGFloat = 44
  static let toolbarTarget: CGFloat = 48
  static let header: CGFloat = 56
  static let circle: CGFloat = 42
  static let fieldRadius: CGFloat = 12
  static let songTabs: CGFloat = 57

  static func searchHeight(_ scale: CGFloat) -> CGFloat {
    minimumTarget * max(1, scale)
  }

  static func chartHeight(_ scale: CGFloat) -> CGFloat {
    max(minimumTarget, 36 * scale)
  }
}

extension EnvironmentValues {
  var quietStage: Bool { accessibilityReduceMotion || accessibilityDimFlashingLights }
  var systemSolidControls: Bool { accessibilityReduceTransparency || colorSchemeContrast == .increased }
}

extension View {
  @ViewBuilder func selectionFeedback<T: Equatable>(_ trigger: T) -> some View {
    #if os(iOS)
      sensoryFeedback(.selection, trigger: trigger) { _, _ in
        UserDefaults.standard.object(forKey: "selectionHaptics") as? Bool ?? true
      }
    #else
      self
    #endif
  }
}

extension Color {
  init(rgb: UInt32, alpha: Double = 1) {
    self.init(
      .sRGB, red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
      blue: Double(rgb & 255) / 255, opacity: alpha)
  }
}

/// Drawing vocabulary shared by the SwiftUI menus, score HUD and results.
enum StageInk {
  static let play = Color(rgb: 0xADFA52)
  static let amber = Color(rgb: 0xFFB32A)
  static let honey = Color(rgb: 0xFFE273)
  static let destructive = Color(rgb: 0xFF8079)
  static let silver = Color(rgb: 0xE2E2E5)
  static let dim = Color(rgb: 0x93949B)
  static let deck = Color(rgb: 0x0C0D10)
  static let panel = Color(rgb: 0x24252A)
  static let field = Color(rgb: 0x22232A)
  static let focusedField = Color(rgb: 0x2A2B31)

  static func polygon(_ points: [(CGFloat, CGFloat)], close: Bool = true) -> Path {
    var p = Path()
    for (i, pair) in points.enumerated() {
      let pt = CGPoint(x: pair.0, y: pair.1)
      if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
    }
    if close { p.closeSubpath() }
    return p
  }

  static func band(_ rect: CGRect, _ colors: [Color], horizontal: Bool = false)
    -> GraphicsContext.Shading
  {
    .linearGradient(
      Gradient(colors: colors), startPoint: rect.origin,
      endPoint: CGPoint(
        x: horizontal ? rect.maxX : rect.minX, y: horizontal ? rect.minY : rect.maxY))
  }

  static func halo(
    _ context: GraphicsContext, _ center: CGPoint, radius: CGFloat,
    color: Color = amber, opacity: Double
  ) {
    guard opacity > 0 && radius > 0 else { return }
    let rect = CGRect(
      x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
    context.fill(
      Path(ellipseIn: rect),
      with: .radialGradient(
        Gradient(stops: [
          .init(color: color.opacity(opacity), location: 0),
          .init(color: color.opacity(opacity * 0.52), location: 0.45),
          .init(color: color.opacity(opacity * 0.12), location: 0.75),
          .init(color: color.opacity(0), location: 1),
        ]),
        center: center, startRadius: 0, endRadius: radius))
  }

  static func star(_ center: CGPoint, _ radius: CGFloat, inner: CGFloat = 0.56) -> Path {
    var path = Path()
    for i in 0..<10 {
      let theta = CGFloat(i) * CGFloat.pi / 5
      let length = radius * (i.isMultiple(of: 2) ? 1 : inner)
      let p = CGPoint(
        x: center.x + sin(theta) * length, y: center.y - cos(theta) * length + radius * 0.072)
      if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
    }
    path.closeSubpath()
    return path
  }

  /// The ten fill steps and the final full star are supplied by the score engine.
  static func rating(
    _ g: GraphicsContext, center: CGPoint, radius r: CGFloat,
    fraction: CGFloat, impact: Double = 0, perfect: Bool = false
  ) {
    let full = fraction >= 1
    let amount = max(0, min(1, fraction))
    if full {
      halo(g, center, radius: r * 1.83, color: perfect ? honey : amber, opacity: 0.42)
      halo(g, center, radius: r * 2.15, color: honey, opacity: impact * 0.86)
    }
    let outline = star(center, r)
    let box = outline.boundingRect
    let stroke = StrokeStyle(lineWidth: r * 0.118, lineJoin: .round)
    let small = star(center, r * 0.54)
    g.fill(outline, with: .color(Color(rgb: 0x121215, alpha: 0.92)))
    if !full {
      g.stroke(
        outline, with: band(box, [Color(rgb: 0x82858C), Color(rgb: 0x46474C)]), style: stroke)
      g.fill(small, with: .color(Color(rgb: 0x393A40)))
    }
    guard amount > 0 else { return }
    var c = g
    if !full {
      c.clip(
        to: Path(
          CGRect(
            x: center.x - r * 1.16, y: center.y + r * (1 - 2 * amount), width: 2.32 * r,
            height: r * 2.5)))
    }
    let fill =
      perfect ? [Color.white, honey, amber] : [honey, Color(rgb: 0xFFBC24), Color(rgb: 0xFF8A00)]
    c.stroke(
      outline, with: .color(amber.opacity(0.33)),
      style: StrokeStyle(lineWidth: r * 0.26, lineJoin: .round))
    c.stroke(outline, with: band(box, fill), style: stroke)
    c.fill(outline, with: .color(amber.opacity(0.19)))
    c.fill(small, with: band(small.boundingRect, fill))
    if impact > 0 {
      c.fill(outline, with: .color(.white.opacity(impact * 0.75)))
    }
  }

  static func flare(_ g: GraphicsContext, at center: CGPoint, size: CGFloat, amount: Double) {
    guard amount > 0 else { return }
    var c = g
    c.translateBy(x: center.x, y: center.y)
    c.opacity = amount
    halo(c, .zero, radius: size, color: honey, opacity: 0.8)
    c.fill(
      polygon([
        (0, -size), (size * 0.12, -size * 0.1), (size * 0.8, 0), (size * 0.12, size * 0.1),
        (0, size), (-size * 0.12, size * 0.1), (-size * 0.8, 0), (-size * 0.12, -size * 0.1),
      ]), with: .color(.white))
  }
}

struct RatingStrip: View {
  let count: Int
  var body: some View {
    Canvas { context, size in
      let step = size.width / 5
      for i in 0..<5 {
        StageInk.rating(
          context, center: CGPoint(x: (CGFloat(i) + 0.5) * step, y: size.height / 2),
          radius: min(step, size.height) * 0.397, fraction: i < count ? 1 : 0)
      }
    }.accessibilityElement(children: .ignore).accessibilityLabel("\(count) of 5 stars")
  }
}

struct Headstock: Shape {
  let bass: Bool
  func path(in rect: CGRect) -> Path {
    var p = Path()
    let h = bass ? 2 : 3
    for side: CGFloat in [-1, 1] {
      for i in 0..<h {
        let y = CGFloat(i) * (bass ? 11.6 : 6.7) - 10.4
        p.addRoundedRect(
          in: CGRect(
            x: side * (bass ? 8.5 : 8) - (bass ? 2.8 : 2.2), y: y - 2.25,
            width: bass ? 5.6 : 4.4, height: bass ? 5.4 : 4.35),
          cornerSize: CGSize(width: 1.55, height: 1.55))
      }
    }
    p.move(to: CGPoint(x: 0, y: -18))
    p.addCurve(
      to: CGPoint(x: 7.8, y: -15.3), control1: CGPoint(x: 3, y: -18),
      control2: CGPoint(x: 3, y: -15.4))
    p.addQuadCurve(to: CGPoint(x: 9.2, y: 6), control: CGPoint(x: 5.7, y: -5))
    p.addLines([
      CGPoint(x: 9.2, y: 6), CGPoint(x: 4.7, y: 10.8), CGPoint(x: 4.7, y: 14.5),
      CGPoint(x: 0, y: 18.5), CGPoint(x: -4.7, y: 14.5), CGPoint(x: -4.7, y: 10.8),
      CGPoint(x: -9.2, y: 6),
    ])
    p.addQuadCurve(to: CGPoint(x: -7.8, y: -15.3), control: CGPoint(x: -5.7, y: -5))
    p.addCurve(
      to: CGPoint(x: 0, y: -18), control1: CGPoint(x: -3, y: -15.4),
      control2: CGPoint(x: -3, y: -18))
    p.closeSubpath()
    let scale = min(rect.width / 24, rect.height / 38)
    return p.applying(
      CGAffineTransform(translationX: rect.midX, y: rect.midY).scaledBy(x: scale, y: scale))
  }
}

struct TuningIcon: View {
  let bass: Bool
  let lit: Bool
  var iconLabel: String? = nil
  var body: some View {
    Canvas { context, size in
      let middle = CGPoint(x: size.width / 2, y: size.height / 2)
      let s = min(size.width / 24, size.height / 38)
      let outline = Headstock(bass: bass).path(in: CGRect(origin: .zero, size: size))
      if lit { StageInk.halo(context, middle, radius: 14 * s, opacity: 0.32) }
      let colors =
        lit ? [StageInk.honey, StageInk.amber, Color(rgb: 0xFF8A16)] : [.white, StageInk.dim]
      context.fill(outline, with: StageInk.band(outline.boundingRect, colors))
      var inner = context
      inner.translateBy(x: middle.x, y: middle.y)
      inner.scaleBy(x: s, y: s)
      inner.stroke(
        StageInk.polygon([(-5, -13), (0, -15), (5, -13)], close: false),
        with: .color(.white.opacity(0.72)), style: StrokeStyle(lineWidth: 1, lineCap: .round))
      let hole = StageInk.polygon([(-1.6, 10.6), (1.6, 10.6), (1.6, 13), (0, 14.4), (-1.6, 13)])
      inner.fill(hole, with: .color(StageInk.deck))
      for x: CGFloat in [-1, 1] {
        let count = bass ? 2 : 3
        for i in 0..<count {
          inner.fill(
            Path(
              ellipseIn: CGRect(
                x: x * 4.1 - 0.8, y: CGFloat(i) * (bass ? 11.6 : 6.7) - 10.9,
                width: 1.6, height: 1.6)), with: .color(.black.opacity(0.65)))
        }
      }
    }.accessibilityElement().accessibilityAddTraits(.isImage)
      .accessibilityLabel(iconLabel ?? "").accessibilityHidden(true, isEnabled: iconLabel == nil)
  }
}

/// Simple outlines in a 48-point square. State changes tint a shared
/// silhouette instead of swapping pressed and unpressed bitmap assets.
enum StageGlyph: CaseIterable {
  case retry, rank, stats, song, play, close, pause, inbox, backstage, trophy, community, store,
    back, shuffle, check, star, headphones, intensity, name, category, instrument,
    easy, medium, hard, expert
  static let difficulty: [Self] = [.easy, .medium, .hard, .expert]
  func draw(_ c: GraphicsContext, color: Color) {
    func line(_ p: Path, _ width: CGFloat = 2.6) {
      c.stroke(
        p, with: .color(color),
        style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }
    func shape(_ points: [(CGFloat, CGFloat)], _ width: CGFloat = 2.6) {
      line(StageInk.polygon(points, close: false), width)
    }
    func fill(_ p: Path) { c.fill(p, with: .color(color)) }
    func disc(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
      Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    }
    func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat = 1) -> Path {
      Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r)
    }
    switch self {
    case .retry:
      var p = Path()
      p.addArc(
        center: CGPoint(x: 24, y: 25.5), radius: 10.1, startAngle: .degrees(-147),
        endAngle: .degrees(-450), clockwise: true)
      line(p, 3.0)
      fill(StageInk.polygon([(17, 15.4), (25.5, 9.3), (25.5, 21.5)]))
    case .rank:
      fill(
        StageInk.polygon([
          (24, 10.5), (35.5, 23), (27.5, 23), (27.5, 34),
          (20.5, 34), (20.5, 23), (12.5, 23),
        ]))
    case .stats:
      for i in 0..<3 {
        let h: CGFloat = [11, 23, 17][i]
        fill(bar(13 + CGFloat(i) * 8.5, 35 - h, 5.2, h, 1.3))
      }
    case .song:
      var p = Path()
      p.move(to: CGPoint(x: 23.1, y: 26))
      p.addLine(to: CGPoint(x: 23.1, y: 10))
      p.addCurve(
        to: CGPoint(x: 33.2, y: 24), control1: CGPoint(x: 31, y: 11),
        control2: CGPoint(x: 37, y: 17))
      p.addQuadCurve(to: CGPoint(x: 26.6, y: 17.2), control: CGPoint(x: 33, y: 18))
      p.addLine(to: CGPoint(x: 26.6, y: 29.3))
      p.addCurve(
        to: CGPoint(x: 14, y: 32.7), control1: CGPoint(x: 26.2, y: 37),
        control2: CGPoint(x: 13.9, y: 39))
      p.addQuadCurve(to: CGPoint(x: 23.1, y: 26), control: CGPoint(x: 14, y: 26))
      fill(p)
    case .play:
      fill(StageInk.polygon([(17.5, 12.4), (37, 24), (17.5, 35.6)]))
    case .close:
      shape([(16, 16), (32, 32)], 3.6)
      shape([(32, 16), (16, 32)], 3.6)
    case .pause:
      fill(bar(16, 14, 5, 20))
      fill(bar(27, 14, 5, 20))
    case .inbox:
      line(bar(11, 15, 26, 18, 3), 2.3)
      shape([(12.5, 17), (24, 25.5), (35.5, 17)], 2.3)
    case .backstage:
      line(bar(14, 12, 20, 25, 2.4), 2.1)
      shape([(21, 16.3), (27, 16.3)], 1.8)
      fill(StageInk.star(CGPoint(x: 24, y: 26), 7.3))
      shape([(22, 12), (21, 8.5), (27, 8.5), (26, 12)], 1.9)
    case .trophy:
      var p = Path()
      p.move(to: CGPoint(x: 15, y: 12))
      p.addLine(to: CGPoint(x: 33, y: 12))
      p.addCurve(
        to: CGPoint(x: 15, y: 12), control1: CGPoint(x: 33, y: 34), control2: CGPoint(x: 15, y: 34))
      fill(p)
      shape([(16, 15), (11, 15), (12, 20), (16, 23), (19, 23)], 2)
      shape([(32, 15), (37, 15), (36, 20), (32, 23), (29, 23)], 2)
      shape([(24, 26), (24, 34)], 3.6)
      shape([(18, 35), (30, 35)], 3.4)
    case .store:
      shape([(9, 12), (14, 12), (18, 30), (34, 30), (38, 17), (16, 17)])
      line(Path(CGRect(x: 21, y: 22, width: 10, height: 1)), 1.8)
      fill(disc(20, 36, 2.45))
      fill(disc(32, 36, 2.45))
    case .community:
      for x: CGFloat in [14.5, 33.5] {
        fill(disc(x, 18, 3.4))
        let dx: CGFloat = x < 20 ? -1 : 1
        var p = Path()
        p.move(to: CGPoint(x: x - dx * 1, y: 24))
        p.addQuadCurve(
          to: CGPoint(x: x + dx * 4.5, y: 30), control: CGPoint(x: x + dx * 5.5, y: 23))
        line(p, 2.8)
      }
      fill(disc(24, 18, 4.7))
      var p = Path()
      p.move(to: CGPoint(x: 16.5, y: 34))
      p.addCurve(
        to: CGPoint(x: 31.5, y: 34), control1: CGPoint(x: 16.5, y: 22.3),
        control2: CGPoint(x: 31.5, y: 22.3))
      p.closeSubpath()
      fill(p)
    case .back:
      shape([(22, 14), (12, 24), (22, 34)], 3.4)
      shape([(12, 24), (36, 24)], 3.4)
    case .shuffle:
      shape([(11, 16), (16, 16), (29, 32), (36, 32)])
      shape([(32, 28), (36, 32), (32, 36)])
      shape([(11, 32), (16, 32), (20, 27)])
      shape([(27, 19), (29, 16), (36, 16)])
      shape([(32, 12), (36, 16), (32, 20)])
    case .check:
      shape([(13, 24), (21, 32), (35, 15)], 3.6)
    case .star:
      line(StageInk.star(CGPoint(x: 24, y: 24), 13), 2.6)
    case .headphones:
      var p = Path()
      p.addArc(
        center: CGPoint(x: 24, y: 24), radius: 11.5, startAngle: .degrees(-180), endAngle: .zero,
        clockwise: false)
      line(p)
      fill(bar(11, 23, 6, 11, 2))
      fill(bar(31, 23, 6, 11, 2))
    case .intensity:
      for (i, h) in [9, 16, 26, 19, 10].enumerated() {
        fill(bar(11 + CGFloat(i) * 5.8, 24 - CGFloat(h) / 2, 3, CGFloat(h), 1.5))
      }
    case .name:
      for i in 0..<3 {
        let y: CGFloat = 16 + CGFloat(i) * 8
        shape([(13, y), (i == 2 ? 26 : 35, y)])
      }
    case .category:
      for x: CGFloat in [13, 26] { for y: CGFloat in [13, 26] { line(bar(x, y, 9, 9, 1.4), 2) } }
    case .easy: fill(disc(24, 24, 9.5))
    case .medium: fill(bar(15.5, 15.5, 17, 17, 1.4))
    case .hard:
      fill(StageInk.polygon([(24, 11), (33.4, 24), (24, 37), (14.6, 24)]))
    case .expert:
      for x: CGFloat in [17.3, 30.7] {
        fill(StageInk.polygon([(x, 12), (x + 5.85, 24), (x, 36), (x - 5.85, 24)]))
      }
    case .instrument:
      fill(Headstock(bass: false).path(in: CGRect(x: 13, y: 10, width: 22, height: 28)))
    }
  }
}

struct ActionGlyph: View {
  let glyph: StageGlyph
  var active = false
  var ring = true
  var color: Color? = nil
  var illuminated = true
  // Identify an icon beside a caption so SwiftUI keeps the caption's own
  // bounds. The parent button still owns the full target and spoken action.
  var iconLabel: String? = nil
  var body: some View {
    Canvas { context, size in
      let s = min(size.width, size.height) / 48
      context.translateBy(x: (size.width - 48 * s) / 2, y: (size.height - 48 * s) / 2)
      context.scaleBy(x: s, y: s)
      let accent = color ?? StageInk.amber
      let center = CGPoint(x: 24, y: 24)
      if ring {
        let frame = CGRect(x: 3, y: 3, width: 42, height: 42)
        let path = Path(ellipseIn: frame)
        context.fill(
          path, with: StageInk.band(frame, [Color(rgb: 0x28292F), Color(rgb: 0x101115)]))
        context.stroke(
          path,
          with: StageInk.band(
            frame,
            active ? [StageInk.honey, accent] : [Color(rgb: 0x9B9CA1), Color(rgb: 0x404148)]),
          lineWidth: 1.2)
        var arc = Path()
        arc.addArc(
          center: center, radius: 21, startAngle: .degrees(-122), endAngle: .degrees(-58),
          clockwise: false)
        context.stroke(
          arc, with: .color(active ? .white : accent),
          style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
      }
      if active && illuminated {
        StageInk.halo(context, center, radius: 24, color: accent, opacity: 0.33)
      }
      glyph.draw(context, color: active ? accent : StageInk.silver)
    }.aspectRatio(1, contentMode: .fit)
      .accessibilityElement().accessibilityAddTraits(.isImage)
      .accessibilityLabel(iconLabel ?? "").accessibilityHidden(iconLabel == nil)
  }
}
