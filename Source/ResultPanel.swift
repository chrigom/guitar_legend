import SwiftUI

struct StarStrip: View {
  let stars: Int
  let perfect: Bool
  let seconds: Double
  var body: some View {
    Canvas { context, _ in
      // The lights in AwardBackdrop continue up behind the status bar.
      // Let the stars float on that same sky without a hard header seam.
      let shade = CGRect(x: 0, y: 0, width: 320, height: 70)
      context.fill(
        Path(shade),
        with: StageInk.band(
          shade,
          [
            .clear, Color(rgb: 0x070810, alpha: 0.22), Color(rgb: 0x0B0910, alpha: 0.40), .clear,
          ]))
      for flip in [false, true] {
        var c = context
        if flip {
          c.translateBy(x: 320, y: 70)
          c.rotate(by: .degrees(180))
        }
        for i in 0..<3 {
          let x = CGFloat(10 + i * 5)
          c.fill(
            StageInk.polygon([(x, 43), (x + 6, 27), (x + 8.8, 27), (x + 2.8, 43)]),
            with: .color(StageInk.amber.opacity(0.16 + Double(i) * 0.12)))
        }
      }
      for i in 0..<5 {
        let age = seconds - 1 - 0.2 * Double(i)
        let earned = i < stars && age >= 0
        let hit = earned ? sin(.pi * min(1, age / 0.32)) : 0
        let time = age - 0.95
        let bright = perfect && earned && time >= 0
        let center = CGPoint(x: CGFloat(60 + i * 50), y: 35)
        let power = bright ? sin(.pi * min(1, time / 0.35)) : hit
        StageInk.rating(
          context, center: center, radius: 16 * (1 + 0.12 * power), fraction: earned ? 1 : 0,
          impact: power, perfect: bright)
        if power > 0.001 {
          let t = min(1, (bright ? time : age) / 0.38)
          var c = context
          c.opacity = power
          c.stroke(
            Path(
              ellipseIn: CGRect(
                x: center.x - 16 - t * 10, y: center.y - 16 - t * 10,
                width: 32 + 20 * t, height: 32 + 20 * t)),
            with: .color(StageInk.honey.opacity(0.48)), lineWidth: 1 - t * 0.7)
          StageInk.flare(context, at: CGPoint(x: center.x + 10, y: 22), size: 7, amount: power)
        }
      }
    }.frame(width: 320, height: 70)
      .accessibilityElement(children: .ignore).accessibilityLabel("\(stars) of 5 stars")
      .accessibilityIdentifier("ResultsStars")
  }
}

struct RankSeal: View {
  let number: Int
  let lit: Bool
  var body: some View {
    ZStack {
      Canvas { context, size in
        let w = size.width
        let h = size.height
        let path = StageInk.polygon([
          (0, 3), (3, 0), (w - 5, 0), (w - 5, h * 0.52), (w, h * 0.69),
          (w - 5, h * 0.86), (w - 5, h), (0, h), (4, h * 0.74), (0, h * 0.61),
        ])
        let colors =
          lit
          ? [StageInk.honey, StageInk.amber, Color(rgb: 0xFF9415)]
          : [Color(rgb: 0x303138), Color(rgb: 0x1B1C21)]
        context.fill(path, with: StageInk.band(path.boundingRect, colors))
        context.stroke(
          path, with: .color(lit ? StageInk.honey : .white.opacity(0.18)), lineWidth: 0.85)
      }
      Text(String(number)).font(
        .stage(number < 10 ? .title : number < 100 ? .control : .badge)
      )
      .foregroundStyle(lit ? Color(rgb: 0x151210) : Color(rgb: 0xC2C2C6))
      .lineLimit(1).offset(x: -1.6)
    }
    .frame(width: 34, height: 33)
    .shadow(color: lit ? StageInk.amber.opacity(0.27) : .clear, radius: 4)
  }
}

struct RankPanel: View {
  let bass: Bool
  let number: Int
  let next: Int?
  let title: String
  let progress: CGFloat
  let flash: Double
  var body: some View {
    ZStack(alignment: .topLeading) {
      Canvas { context, _ in
        let base = CGRect(x: 0, y: 0, width: 320, height: 69)
        context.fill(
          Path(base),
          with: StageInk.band(
            base,
            [Color(rgb: 0x1A1A1E), Color(rgb: 0x101115), Color(rgb: 0x0C0D10)]))
        context.fill(
          Path(CGRect(x: 0, y: 0, width: 320, height: 0.9)),
          with: StageInk.band(
            base,
            [
              StageInk.amber.opacity(0.05),
              StageInk.honey.opacity(0.85), StageInk.amber.opacity(0.1),
            ], horizontal: true))
        StageInk.halo(context, CGPoint(x: 47, y: 35), radius: 54, opacity: 0.11 + 0.22 * flash)
        let width: CGFloat = next == nil ? 213 : 171
        let x: CGFloat = 89
        let meter = CGRect(x: x, y: 40, width: width, height: 8)
        let rail = Path(roundedRect: meter, cornerRadius: 4)
        context.fill(rail, with: .color(Color(rgb: 0x2F3036)))
        for i in stride(from: 10, through: Int(width) - 6, by: 10) {
          let line = CGRect(x: x + CGFloat(i), y: 40, width: 1, height: 8)
          context.fill(Path(line), with: .color(.black.opacity(0.32)))
        }
        let length = width * min(1, max(0, progress))
        if length > 0 {
          let end = x + length
          var inside = context
          inside.clip(to: rail)
          let fill = CGRect(x: x, y: 40, width: length, height: 8)
          inside.fill(
            Path(fill),
            with: StageInk.band(
              fill,
              [Color(rgb: 0xF7850B), StageInk.amber, StageInk.honey], horizontal: true))
          if next != nil {
            let arrow = StageInk.polygon([
              (end - 5, 40), (end, 40), (end + 4, 44), (end, 48), (end - 5, 48), (end - 1, 44),
            ])
            inside.fill(arrow, with: .color(Color(rgb: 0xFFF9B2)))
          }
          StageInk.halo(
            context, CGPoint(x: min(x + width, end), y: 44), radius: 12,
            color: StageInk.amber, opacity: 0.43 + 0.45 * flash)
        }
      }
      TuningIcon(bass: bass, lit: true).frame(width: 31, height: 45).offset(x: 9, y: 11.5)
      RankSeal(number: number, lit: true).offset(x: 45, y: 18)
      StageFittedText(title: title.uppercased(), role: .badge)
        .foregroundStyle(.white).frame(
          width: next == nil ? 213 : 171, height: 21, alignment: .leading
        )
        .offset(x: 89, y: 14.5)
      if let next { RankSeal(number: next, lit: false).offset(x: 273, y: 18) }
      if flash > 0 {
        Canvas { g, _ in
          StageInk.halo(g, CGPoint(x: 61, y: 34), radius: 38, opacity: flash * 0.88)
          StageInk.flare(g, at: CGPoint(x: 71, y: 20), size: 20, amount: flash)
        }.allowsHitTesting(false)
      }
    }.frame(width: 320, height: 69)
      .accessibilityElement(children: .ignore).accessibilityLabel("\(title), rank \(number)")
      .accessibilityIdentifier("RankPanel")
      .accessibilityValue(Text("\(Int((100*progress).rounded()))%"))
  }
}

struct StageDock: View {
  let count: Int
  var body: some View {
    Canvas { context, size in
      let panel = CGRect(origin: .zero, size: size)
      context.fill(
        Path(panel),
        with: StageInk.band(panel, [Color(rgb: 0x191A20), StageInk.deck, Color(rgb: 0x090A0C)]))
      let rail = CGRect(x: 0, y: 0, width: size.width, height: 0.72)
      context.fill(
        Path(rail),
        with: StageInk.band(
          rail,
          [
            StageInk.amber.opacity(0.18), StageInk.amber.opacity(0.74),
            StageInk.amber.opacity(0.18),
          ], horizontal: true))
      for i in 1..<count {
        let x = CGFloat(i) * size.width / CGFloat(count)
        let separator = CGRect(x: x - 0.32, y: 5, width: 0.64, height: size.height - 10)
        context.fill(
          Path(separator), with: StageInk.band(separator, [.clear, .white.opacity(0.15), .clear]))
      }
    }.background(Color(rgb: 0x090A0C).ignoresSafeArea(edges: .bottom)).allowsHitTesting(false)
  }
}

struct DockButtonStyle: ButtonStyle {
  let glyph: StageGlyph
  var iconLabel: String? = nil
  var size: CGFloat = 47
  var scale: CGFloat = 1
  var accent: Color? = nil
  var showing: Bool = true
  var delay: Double = 0
  @Environment(\.quietStage) private var quiet
  func makeBody(configuration: Configuration) -> some View {
    let pressed = configuration.isPressed
    VStack(spacing: 4 * scale) {
      ActionGlyph(
        glyph: glyph, active: pressed || accent != nil, color: pressed ? nil : accent,
        iconLabel: iconLabel)
        .frame(width: size * scale, height: size * scale)
      configuration.label.font(.stage(.tab, scale: scale))
        .foregroundStyle(pressed ? StageInk.honey : StageInk.silver)
        .lineLimit(1).minimumScaleFactor(0.95)
    }
    .opacity(showing ? 1 : 0.30)
    .offset(y: showing ? 0 : 13)
    .animation(quiet ? nil : .spring(duration: 0.32, bounce: 0.14).delay(delay), value: showing)
    .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
    .scaleEffect(pressed && !quiet ? 0.94 : 1)
    .animation(quiet ? nil : .easeOut(duration: 0.12), value: pressed)
  }
}

struct ResultsDock: View {
  let retry, rank, stats, songs: () -> Void
  var animate = false
  @State private var entered = false
  var body: some View {
    let active = !animate || entered
    HStack(spacing: 0) {
      Button("RETRY", action: retry).buttonStyle(DockButtonStyle(glyph: .retry, showing: active))
      Button("RANK", action: rank).buttonStyle(
        DockButtonStyle(glyph: .rank, showing: active, delay: 0.055))
      Button("STATS", action: stats).buttonStyle(
        DockButtonStyle(glyph: .stats, showing: active, delay: 0.11))
      Button("SONGLIST", action: songs).buttonStyle(
        DockButtonStyle(glyph: .song, showing: active, delay: 0.165))
    }.frame(width: 320, height: 82).background(StageDock(count: 4))
      .onAppear { entered = true }
  }
}
