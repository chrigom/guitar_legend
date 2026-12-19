import SwiftUI

/// The jacket belongs to the track, the disk and its grooves are paths.
struct OnDeck: View {
  let song: Song
  let size: CGFloat
  @Environment(\.quietStage) private var quiet
  @State private var visible = false
  var body: some View {
    let print = RecordPrint(song)
    let opened = visible || quiet
    ZStack {
      Canvas { context, bounds in
        let radius = bounds.width / 2
        let center = CGPoint(x: radius, y: radius)
        func disc(_ factor: CGFloat) -> Path {
          let r = radius * factor
          return Path(ellipseIn: CGRect(x: radius - r, y: radius - r, width: 2 * r, height: 2 * r))
        }
        let vinyl = disc(0.99)
        let ink = Color(rgb: 0x090A0C)
        let face = Color(rgb: 0x34363E)
        let colors = [
          ink, face, Color(rgb: 0x565962), face, ink, ink, face, Color(rgb: 0x474950), face, ink,
          ink,
        ]
        context.fill(
          vinyl,
          with: .conicGradient(Gradient(colors: colors), center: center, angle: .degrees(-95)))
        context.stroke(vinyl, with: .color(.white.opacity(0.26)), lineWidth: 0.6)
        for i in 0..<18 {
          let factor = 0.93 - CGFloat(i) * 0.03
          context.stroke(
            disc(factor), with: .color(.black.opacity(0.72)),
            lineWidth: i.isMultiple(of: 5) ? 1 : 0.45)
        }
        context.fill(disc(0.34), with: .color(print.shade))
        context.stroke(disc(0.30), with: .color(print.accent), lineWidth: 0.7)
        context.fill(disc(0.19), with: .color(print.accent))
        context.fill(disc(0.054), with: .color(ink))
      }.frame(width: size * 0.94, height: size * 0.94)
        .rotationEffect(.degrees(opened ? 0 : -36))
        .offset(x: opened ? size * 0.345 : -size * 0.27)
      RecordSleeve(song).equatable().frame(width: size, height: size)
        .shadow(color: .black.opacity(0.68), radius: 6, x: 4, y: 3)
        .offset(x: -size * 0.31)
    }
    .frame(width: size * 1.72, height: size)
    .accessibilityHidden(true).allowsHitTesting(false)
    .onAppear {
      withAnimation(quiet ? nil : .easeOut(duration: 0.35)) { visible = true }
    }
  }
}

struct PlaybackPosition: View {
  let current: Int
  let duration: Int
  private func time(_ value: Int) -> String {
    String(format: "%d:%02d", value / 60000, value / 1000 % 60)
  }
  var body: some View {
    let elapsed = min(max(0, current), max(0, duration))
    let t = CGFloat(elapsed) / CGFloat(max(1, duration))
    HStack(spacing: 10) {
      Text(time(elapsed)).foregroundStyle(.white)
      GeometryReader { area in
        let x = area.size.width * t
        ZStack(alignment: .leading) {
          Capsule().fill(Color(rgb: 0x383942))
          Capsule().fill(
            LinearGradient(
              colors: [StageInk.amber, StageInk.honey], startPoint: .leading, endPoint: .trailing)
          )
          .frame(width: x)
          Circle().fill(StageInk.honey).frame(width: 8, height: 8)
            .shadow(color: StageInk.amber.opacity(0.56), radius: 4).offset(x: x - 4)
        }.frame(height: 4).position(x: area.size.width * 0.5, y: area.size.height * 0.5)
      }.frame(height: 16).accessibilityHidden(true)
      Text(time(duration)).foregroundStyle(Color(rgb: 0xBBBEC7))
    }
    .font(.stage(.badge)).monospacedDigit()
    .accessibilityElement(children: .combine)
    .accessibilityLabel(time(elapsed) + " / " + time(duration))
    .accessibilityIdentifier("PlaybackPosition")
  }
}

/// No per-note log or profile is required. The summary exists for this run
/// and is identical in the pause view and the post-show report.
struct TimingReport: View {
  let timing: TapTiming
  var body: some View {
    if let mean = timing.mean {
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Text("Tap timing").font(.stage(.control))
          Spacer(minLength: 4)
          Text(mean == 0 ? String(localized: "On the beat")
            : mean < 0 ? String(localized: "\(abs(mean)) ms early")
            : String(localized: "\(mean) ms late"))
            .stageText(.secondaryControl).foregroundStyle(StageInk.silver)
            .monospacedDigit().accessibilityIdentifier("Mean timing")
        }
        let amounts = [timing.early, timing.centered, timing.late]
        let colors = [StageInk.silver, StageInk.play, StageInk.amber]
        GeometryReader { geo in
          HStack(spacing: 0) {
            ForEach(0..<3) { i in
              colors[i].frame(width: geo.size.width * CGFloat(amounts[i]) / CGFloat(timing.count))
            }
          }.clipShape(Capsule())
        }.frame(height: 7).accessibilityHidden(true)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          count("Early", timing.early, colors[0])
          Spacer(minLength: 0)
          count("±\(TapTiming.tolerance) ms", timing.centered, colors[1])
          Spacer(minLength: 0)
          count("Late", timing.late, colors[2])
        }
      }
      .accessibilityElement(children: .combine)
      .accessibilityHint("Average and counts for successful single taps only")
      .accessibilityIdentifier("Tap timing")
    }
  }

  private func count(_ title: LocalizedStringKey, _ count: Int, _ color: Color) -> some View {
    VStack(spacing: 2) {
      Text(title).stageText(.detail).foregroundStyle(StageInk.silver)
      Text(count, format: .number).font(.stage(.control).monospacedDigit()).foregroundStyle(color)
    }
  }
}

struct BreakScreen: View {
  let game: Session
  let retry, quit: () -> Void
  @AppStorage("focusMode") private var focus = false

  private func key(_ title: String, _ glyph: StageGlyph, _ action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) {
      HStack(spacing: 5) {
        ActionGlyph(glyph: glyph, ring: false, iconLabel: title).frame(width: 28, height: 28)
        Text(title).font(.stage(.control))
      }.frame(maxWidth: .infinity).frame(height: StageMetrics.controlHeight)
        .foregroundStyle(StageInk.silver).contentShape(Rectangle())
    }.accessibilityLabel(title)
  }
  private var controls: some View {
    VStack(spacing: 0) {
      Button("RESUME") { game.prepare(.resume) }
        .buttonStyle(StartButtonStyle()).frame(height: 68)
        .keyboardShortcut(.defaultAction)
      StageRule(color: .white.opacity(0.18))
      HStack(spacing: 0) {
        key("RESTART", .retry, retry)
        Rectangle().fill(.white.opacity(0.13)).frame(width: 0.7, height: 17)
        key("QUIT", .close, quit)
      }
    }.padding(.horizontal, 18).padding(.bottom, 14)
      .background(StageDock(count: 1))
  }
  private func status(height: CGFloat) -> some View {
    let song = game.song
    let hasTiming = game.round.timing.count > 0
    let compact = height < 360
    let cover = compact ? max(48, height * 0.20) : min(183, height * (hasTiming ? 0.19 : 0.28))
    return VStack(spacing: compact ? 4 : 6) {
      Spacer(minLength: 0)
      OnDeck(song: song, size: cover)
      Spacer(minLength: compact ? 4 : 12)
      Text(song.title).stageText(.title)
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
      Text(song.artist).stageText(.body).foregroundStyle(Color(rgb: 0xCACBD4)).multilineTextAlignment(.center)
      HStack(spacing: 7) {
        Text(game.index < 4 ? "Guitar" : "Bass")
        Circle().fill(.white.opacity(0.45)).frame(width: 3, height: 3)
        Text(LocalizedStringKey(levels[game.index % 4]))
      }.stageText(.secondaryControl).foregroundStyle(StageInk.amber)
      PlaybackPosition(current: game.round.lastTime, duration: game.durationMS)
        .frame(minHeight: compact ? 26 : 36)
      if hasTiming {
        TimingReport(timing: game.round.timing).padding(.vertical, 8)
      }
      Spacer(minLength: 4)
      FretHeightControl(compact: true)
      Button("Focus Mode") { focus.toggle() }
        .buttonStyle(StageOptionStyle(icon: "scope", selected: focus))
        .accessibilityIdentifier("pause.focus").accessibilityLabel("Focus Mode")
        .accessibilityValue(focus ? "On" : "Off")
        .accessibilityAddTraits(focus ? .isSelected : [])
        .selectionFeedback(focus)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 4)
      Spacer(minLength: 0)
    }.padding(.horizontal, StageMetrics.inset).padding(.vertical, compact ? 6 : 12)
      .frame(minHeight: height)
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 7) {
        ActionGlyph(glyph: .pause, active: true, ring: false).frame(width: 30, height: 30)
        Text("PAUSED").font(.stage(.title)).tracking(1.3).accessibilityAddTraits(.isHeader)
          #if DEBUG
            // Pausing removes the interactive playfield and its clock from accessibility.
            .accessibilityValue(game.display.diagnostic ?? "")
          #endif
      }.frame(maxWidth: .infinity).frame(height: MetalHeader.height)
        .background(HeaderPlate())
      TransportViewport { status(height: $0) }
      controls
    }
    .background(ConsoleBackdrop(tone: RecordPrint(game.song).shade).ignoresSafeArea())
    .buttonStyle(PressStyle())
  }
}
