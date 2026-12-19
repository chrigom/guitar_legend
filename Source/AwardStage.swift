import SwiftUI

/// A single backing from the sensor housing to the bottom gesture area.
/// The rig, beams and crowd are independent of the animated counters.
struct AwardBackdrop: View {
  let top, bottom: CGFloat
  var body: some View {
    Canvas(opaque: true) { g, size in
      let scale = max(1, size.width) / 320
      let inset = top / scale
      let h = size.height / scale
      let stage = h - inset - bottom / scale
      let floor = inset + stage - 72
      let frame = CGRect(x: 0, y: 0, width: 320, height: h)
      let origin = CGPoint(x: 91, y: inset + 0.46 * stage)
      g.scaleBy(x: scale, y: scale)
      let screen = Path(frame)
      g.fill(
        screen,
        with: StageInk.band(
          frame,
          [
            Color(rgb: 0x090B14), Color(rgb: 0x222033), Color(rgb: 0x5C2A21),
            Color(rgb: 0x221621), StageInk.deck,
          ]))
      StageInk.halo(
        g, CGPoint(x: 310, y: inset + 91), radius: 224,
        color: Color(rgb: 0x367EEB), opacity: 0.66)
      StageInk.halo(
        g, CGPoint(x: 270, y: inset + 210), radius: 192,
        color: Color(rgb: 0x9545A7), opacity: 0.37)
      g.fill(
        screen,
        with: .radialGradient(
          Gradient(stops: [
            .init(color: Color(rgb: 0xFFFADE), location: 0),
            .init(color: Color(rgb: 0xFFCA49), location: 0.20),
            .init(color: Color(rgb: 0xEC6416), location: 0.42),
            .init(color: Color(rgb: 0xAA2821, alpha: 0.55), location: 0.68),
            .init(color: .clear, location: 1),
          ]), center: origin, startRadius: 2, endRadius: 247))
      // Deliberately unequal fan widths evoke the painted venue artwork.
      for i in 0..<38 {
        let angle = Double(i) * .pi / 19
        let spread = Double((i * 13) % 17 + 3) * 0.007
        let radius: Double = 220 + Double(i * 83 % 143)
        let tip = CGPoint(x: origin.x + radius * cos(angle), y: origin.y + radius * sin(angle))
        let path = StageInk.polygon([
          (origin.x, origin.y), (tip.x, tip.y),
          (origin.x + radius * cos(angle + spread), origin.y + radius * sin(angle + spread)),
        ])
        let color = i.isMultiple(of: 3) ? StageInk.honey : .white
        g.fill(
          path,
          with: .linearGradient(
            Gradient(colors: [color.opacity(i.isMultiple(of: 3) ? 0.35 : 0.18), .clear]),
            startPoint: origin, endPoint: tip))
      }
      for (x, y, target, tone): (CGFloat, CGFloat, CGFloat, Color) in [
        (27, inset + 98, 137, .orange), (122, inset + 83, 7, StageInk.honey),
        (242, inset + 91, 120, Color(rgb: 0x86A2FF)), (320, inset + 108, 167, .white),
      ] {
        let beam = StageInk.polygon([
          (x - 2, y), (x + 2, y), (target + 94, floor), (target - 95, floor),
        ])
        g.fill(
          beam,
          with: .linearGradient(
            Gradient(colors: [tone.opacity(0.52), tone.opacity(0.20), .clear]),
            startPoint: CGPoint(x: x, y: y), endPoint: CGPoint(x: target, y: floor)))
      }
      // Dual angled lighting bars. Light pools overlap, but the emitting
      // filaments stay sharp regardless of display scale.
      for side in 0...1 {
        var c = g
        let warm = side == 0
        let tone = warm ? StageInk.honey : Color(rgb: 0xB4CEFF)
        c.translateBy(x: warm ? -18 : 172, y: inset + (warm ? 104 : 79))
        c.rotate(by: .degrees(warm ? -9 : 9))
        let rail = CGRect(x: 0, y: -7, width: 166, height: 14)
        c.fill(
          Path(rail),
          with: StageInk.band(
            rail,
            [Color(rgb: 0x100C16, alpha: 0.85), Color(rgb: 0x100C16, alpha: 0.32)]))
        for i in 0..<12 {
          let point = CGPoint(x: CGFloat(i) * 13.6 + 7, y: 0)
          let a = Double((5 * i + side) % 7) * 0.06 + 0.56
          StageInk.halo(c, point, radius: 13, color: tone, opacity: a)
          StageInk.halo(c, point, radius: 5.3, color: .white, opacity: a)
          c.fill(
            Path(ellipseIn: CGRect(x: point.x - 2.2, y: -2.2, width: 4.4, height: 4.4)),
            with: .color(.white.opacity(a * 1.1)))
          if i == 4 || i == 10 {
            StageInk.halo(c, point, radius: 43, color: tone, opacity: 0.60)
            StageInk.flare(c, at: point, size: 10, amount: 0.85)
          }
        }
      }
      StageInk.halo(g, origin, radius: 115, color: Color(rgb: 0xFFEFAC), opacity: 0.78)
      StageInk.halo(
        g, CGPoint(x: 109, y: origin.y + 21), radius: 72,
        color: .white, opacity: 0.97)
      Self.crowd(g, floor: floor)
      // No panel edge at safeAreaInsets.top. The falloff ends behind the
      // lighting rig below the stars, keeping the clock readable.
      g.fill(
        screen,
        with: .linearGradient(
          Gradient(stops: [
            .init(color: Color(rgb: 0x080910, alpha: 0.94), location: 0),
            .init(color: Color(rgb: 0x0C0D17, alpha: 0.82), location: 0.49),
            .init(color: Color(rgb: 0x100C16, alpha: 0.46), location: 0.72),
            .init(color: .clear, location: 1),
          ]), startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: inset + 97)))
      g.fill(
        screen,
        with: .linearGradient(
          Gradient(colors: [
            .clear, Color(rgb: 0x0C0A0E, alpha: 0.44), Color(rgb: 0x090A0C),
          ]), startPoint: CGPoint(x: 0, y: floor - 99),
          endPoint: CGPoint(x: 0, y: h - bottom / scale)))
    }.allowsHitTesting(false).accessibilityHidden(true)
  }

  private static func crowd(_ g: GraphicsContext, floor: CGFloat) {
    for row in 0...1 {
      let ink = Color(rgb: row == 0 ? 0x401927 : 0x130F1C, alpha: row == 0 ? 0.39 : 0.85)
      var audience = Path()
      for i in 0..<26 {
        let x = CGFloat(i * 13 - 5 + row * 6)
        let y = floor - CGFloat(76 - row * 30 + (i * 37 + row * 19) % 29)
        let r = CGFloat(4 + (i * 3 + row) % 4)
        audience.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r + 1))
        audience.addRoundedRect(
          in: CGRect(x: x - 1.6 * r, y: y + r * 0.7, width: 3.2 * r, height: 136),
          cornerSize: CGSize(width: 7, height: 7))
        let dx: CGFloat = i.isMultiple(of: 2) ? 1 : -1
        if i % 3 == row {
          let hand = CGPoint(x: x + dx * (11 + CGFloat(i % 5)), y: y - 19 - CGFloat(i * 7 % 14))
          let arm = StageInk.polygon([
            (x + dx * 2, y + 7), (x + dx * 10, y - 2), (hand.x - dx * 1.6, hand.y + 1),
            (hand.x + dx * 2.5, hand.y), (x + dx * 15, y + 2), (x + dx * 6, y + 17),
          ])
          g.fill(arm, with: .color(ink))
          audience.addRoundedRect(
            in: CGRect(x: hand.x - 3, y: hand.y - 3, width: 6, height: 6),
            cornerSize: CGSize(width: 2, height: 2))
          if i.isMultiple(of: 2) {
            for sign: CGFloat in [-1, 1] {
              let a = CGPoint(x: hand.x + sign * 2, y: hand.y)
              let b = CGPoint(x: hand.x + sign * 3.4, y: hand.y - 6)
              g.stroke(
                StageInk.polygon([(a.x, a.y), (b.x, b.y)], close: false),
                with: .color(ink), style: StrokeStyle(lineWidth: 1.55, lineCap: .round))
            }
          }
        }
      }
      g.fill(audience, with: .color(ink))
    }
  }
}

/// Flecks drift up in the light as the result is revealed. At the end
/// nothing remains scheduled on the display link.
struct AwardSparks: View {
  let time: Double
  let height: CGFloat
  var body: some View {
    Canvas { context, _ in
      guard time > 0 && time < ResultsCount.end else { return }
      let amount = min(1, time * 3, (ResultsCount.end - time) * 2)
      for i in 1...42 {
        let f = (Double(i * 67 % 113) / 113 + time * (0.12 + Double(i % 5) * 0.024))
          .truncatingRemainder(dividingBy: 1)
        let x = CGFloat(i * 71 % 320) + 10 * sin(Double(i) + time * 1.8)
        let y = height - 90 - f * (height - 184)
        let opacity = amount * pow(sin(.pi * f), 2)
        var g = context
        g.translateBy(x: x, y: y)
        g.rotate(by: .degrees(12 + 30 * sin(Double(i) + time)))
        if i.isMultiple(of: 4) {
          StageInk.halo(g, .zero, radius: 5, opacity: opacity * 0.54)
        }
        let fleck = CGRect(x: -0.65, y: -1, width: 1.3, height: CGFloat(i % 3 + 1))
        g.fill(Path(ellipseIn: fleck), with: .color(StageInk.honey.opacity(opacity * 0.92)))
      }
    }.accessibilityHidden(true)
  }
}
