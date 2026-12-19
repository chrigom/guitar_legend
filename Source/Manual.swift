import SwiftUI

private struct LessonChart: View {
  let lesson: RoadLesson
  @Environment(\.displayScale) private var scale
  @State private var still: CGImage?
  @State private var fallback = false
  var body: some View {
    ZStack {
      Color.black
      if let still {
        Image(decorative: still, scale: 1).resizable()
      } else if fallback {
        Highway(r: lesson.sample)
      }
    }
    .aspectRatio(4 / 3, contentMode: .fit)
    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.13))
    )
    .task(id: lesson) {
      let image = await lesson.shot(scale: max(2, min(4, Int(scale.rounded(.up)))))
      guard !Task.isCancelled else { return }
      still = image
      fallback = image == nil
    }
    .onDisappear { still = nil }
  }
}

private struct LessonArt: View {
  let art: Chapter.Illustration
  var body: some View {
    ZStack {
      switch art {
      case .logo: WordmarkView().padding(12)
      case .highway(let lesson): LessonChart(lesson: lesson)
      case .symbol, .glyph:
        GeometryReader { geo in
          let d = min(geo.size.width, geo.size.height)
          ZStack {
            Canvas { c, size in
              let mid = CGPoint(x: size.width / 2, y: size.height / 2)
              StageInk.halo(c, mid, radius: d * 0.60, opacity: 0.23)
              for i in [0, 1, 2] {
                let r = d * (0.32 + CGFloat(i) * 0.065)
                let circle = Path(
                  ellipseIn: CGRect(x: mid.x - r, y: mid.y - r, width: 2 * r, height: 2 * r))
                c.stroke(
                  circle, with: .color(StageInk.amber.opacity(0.38 - Double(i) * 0.10)),
                  style: StrokeStyle(lineWidth: i == 0 ? 1 : 1.6, dash: i == 2 ? [2, 6] : []))
              }
            }
            if case .symbol(let name) = art {
              Image(systemName: name).resizable().scaledToFit().symbolRenderingMode(.hierarchical)
                .foregroundStyle(StageInk.honey)
                .frame(width: d * 0.37, height: d * 0.37)
                .shadow(color: StageInk.amber.opacity(0.4), radius: 12)
            }
            if case .glyph(let glyph) = art {
              ActionGlyph(glyph: glyph, active: true).frame(width: d * 0.57, height: d * 0.57)
            }
          }
        }
      }
    }.accessibilityHidden(true)
  }
}

struct Guide: View {
  let back: () -> Void
  @Environment(\.screenInsets) private var insets
  @State private var chapter: Int?
  @State private var slide = 0
  @Environment(\.quietStage) private var reduceMotion

  var body: some View {
    GeometryReader { geo in
      let scale = geo.size.width / 320
      let height = max(1, (geo.size.height - MetalHeader.height) / scale)
      let current = chapter.map { Chapter.all[$0] }
      VStack(spacing: 0) {
        MetalHeader(title: current?.pages[slide].title ?? "How to Play", back: goBack)
        ZStack {
          index(scale, height)
            .coveredByMenu(chapter != nil)
          if let current {
            slideshow(current, scale, height)
              .transition(reduceMotion ? .opacity : .move(edge: .trailing))
          }
        }.frame(width: geo.size.width, height: height * scale)
      }
    }.clipped().menuBack(goBack)
  }

  private func goBack() {
    guard chapter != nil else {
      back()
      return
    }
    Sound.shared.play("UI_Back_01")
    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { chapter = nil }
  }
  private func index(_ s: CGFloat, _ h: CGFloat) -> some View {
    ZStack(alignment: .topLeading) {
      ConsoleBackdrop()
      ScrollView {
        VStack(spacing: 0) {
          ForEach(Chapter.all.indices, id: \.self) { i in
            let item = Chapter.all[i]
            Button {
              Sound.shared.play("UI_Check_Box")
              slide = 0
              withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { chapter = i }
            } label: {
              HStack(spacing: 12 * s) {
                ActionGlyph(glyph: item.icon, active: true, ring: false)
                  .frame(width: 33 * s, height: 33 * s).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4 * s) {
                  Text(item.title).font(.stage(.control, scale: s))
                  Text(item.subtitle).font(.stage(.caption, scale: s))
                    .foregroundStyle(Color(rgb: 0xB8BBC5))
                }.lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.stage(.badge, scale: s))
                  .foregroundStyle(StageInk.dim)
              }.padding(.horizontal, 15 * s).frame(
                width: 320 * s, height: max(61, min(80, h / CGFloat(Chapter.all.count))) * s
              )
              .background(StageCell()).contentShape(Rectangle())
            }.accessibilityLabel(item.title).accessibilityHint(item.subtitle)
              .accessibilityHidden(chapter != nil)
          }
        }
      }.frame(height: h * s).accessibilityHidden(chapter != nil)
    }.clipped()
  }

  private func slideshow(_ c: Chapter, _ s: CGFloat, _ h: CGFloat) -> some View {
    // Keep the page controls clear of the lower edge on a home-button
    // phone too. The home indicator already supplies this space elsewhere.
    let clearance = max(0, 32 - insets.bottom)
    let available = max(1, (h * s).rounded(.down) - StageMetrics.header - clearance)
    return VStack(spacing: 0) {
      ScrollView(.horizontal) {
        LazyHStack(spacing: 0) {
          ForEach(c.pages.indices, id: \.self) { n in
            let page = c.pages[n]
            VStack(spacing: 0) {
              Spacer(minLength: 0)
              HStack(spacing: 6 * s) {
                ActionGlyph(glyph: c.icon, active: true, ring: false).frame(
                  width: 21 * s, height: 21 * s)
                Text(c.title.uppercased()).font(.stage(.badge, scale: s)).foregroundStyle(StageInk.honey)
                Spacer(minLength: 0)
                Text(verbatim: "\(n+1) / \(c.pages.count)").font(.stage(.badge, scale: s)).monospacedDigit()
                  .foregroundStyle(StageInk.silver)
              }.frame(height: 28 * s).padding(.bottom, 12 * s)
              LessonArt(art: page.illustration).frame(maxWidth: .infinity)
                .frame(height: min(223 * s, available * 0.51))
              Text(page.body).font(.stage(.body, scale: s)).lineSpacing(
                3 * s
              )
              .multilineTextAlignment(.center).lineLimit(6).minimumScaleFactor(0.78)
              .frame(maxWidth: .infinity).frame(height: min(146 * s, available * 0.36))
              Spacer(minLength: 0)
            }.padding(.horizontal, 20 * s)
              .frame(width: 320 * s, height: available).id(n)
              .accessibilityElement(children: .combine).accessibilityHidden(n != slide)
          }
        }.scrollTargetLayout()
      }.scrollIndicators(.hidden).scrollTargetBehavior(.paging)
        .scrollPosition(
          id: Binding<Int?>(
            get: { slide }, set: { if let v = $0, c.pages.indices.contains(v) { slide = v } })
        )
        .frame(width: 320 * s, height: available)
      controls(c.pages.count).padding(.horizontal, 5)
        .frame(height: StageMetrics.header).padding(.bottom, clearance)
        .background(StageDock(count: 1))
    }.background(ConsoleBackdrop()).clipped().onChange(of: slide) { _, _ in
      Sound.shared.play("UI_Check_Box")
    }
  }

  private func controls(_ count: Int) -> some View {
    HStack(spacing: 0) {
      arrow(-1).disabled(slide == 0)
      Spacer()
      HStack(spacing: 7) {
        ForEach(0..<count, id: \.self) { i in
          Circle().fill(i == slide ? StageInk.honey : Color(white: 0.42))
            .shadow(color: i == slide ? StageInk.amber.opacity(0.6) : .clear, radius: 3)
            .frame(width: 7, height: 7)
        }
      }.accessibilityElement(children: .ignore).accessibilityLabel("Page \(slide+1) of \(count)")
      Spacer()
      arrow(1).disabled(slide == count - 1)
    }
  }
  private func arrow(_ step: Int) -> some View {
    let title = step < 0 ? "‹ BACK" : "NEXT ›"
    return Button(title) {
      withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { slide += step }
    }.buttonStyle(GlyphButtonStyle(glyph: .back, mirrored: step > 0))
      .accessibilityLabel(title)
  }
}

struct StageLights: View {
  @Environment(\.quietStage) var reduceMotion
  let time: Double
  var powered = false
  var body: some View {
    Canvas { context, size in
      let t = reduceMotion ? 0 : time
      let w = size.width
      let h = size.height
      context.blendMode = .plusLighter
      for i in 0..<4 {
        let phase = Double(i) * 2.16
        let base = w * (0.1 + CGFloat(i) * 0.27)
        let end = base + w * 0.52 * sin(t * 0.86 + phase)
        let color: Color = powered ? .cyan : i % 2 == 0 ? .orange : .white
        var beam = Path()
        beam.addLines([
          CGPoint(x: base - w * 0.02, y: 0), CGPoint(x: base + w * 0.02, y: 0),
          CGPoint(x: end + w * 0.16, y: h * 0.9), CGPoint(x: end - w * 0.16, y: h * 0.9),
        ])
        beam.closeSubpath()
        context.fill(
          beam,
          with: .linearGradient(
            Gradient(colors: [color.opacity(0.28 + 0.12 * cos(t * 3 + phase)), .clear]),
            startPoint: CGPoint(x: base, y: 0), endPoint: CGPoint(x: end, y: h * 0.9)))
      }
      for i in 0..<40 {
        let f = Double(i)
        let x = w * (0.5 + 0.48 * sin(f * 19.7 + t * 0.17))
        let y =
          h
          * (1 - (f * 0.381 + t * (0.04 + 0.008 * Double(i % 5))).truncatingRemainder(dividingBy: 1))
        let d = CGFloat(i % 4 + 1)
        context.fill(
          Path(ellipseIn: CGRect(x: x, y: y, width: d, height: d)),
          with: .color((powered ? Color.cyan : gold).opacity(0.25 + 0.2 * sin(f + t * 2))))
      }
    }.allowsHitTesting(false)
  }
}
