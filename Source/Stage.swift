import SwiftUI

struct Stage: View {
  let game: Session
  @AppStorage("focusMode") var focus = false
  @AppStorage("fretPosition") private var position = FretLayout.normal
  let retry: () -> Void, quit: () -> Void
  @Environment(\.scenePhase) var phase
  @Environment(\.screenInsets) private var insets
  private var bottom: CGFloat {
    insets.bottom > 0 && insets.bottom < 80 ? insets.bottom : 0
  }
  @Environment(\.quietStage) var reduceMotion
  @ViewBuilder private func controls(_ canActivate: Bool, _ fret: FretLayout) -> some View {
    #if os(iOS)
      Controls(game: game, bottom: fret.touchGap).padding(.bottom, fret.touchInset)
    #else
      Controls(game: game)
    #endif
    if canActivate {
      Screen320 { h in
        Button {
          game.activate()
        } label: {
          Color.clear.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Boost").placed(0, h - 164 - fret.lift, 320, 72)
      }
    }
  }
  private func fallback(_ fret: FretLayout) -> some View {
    TimelineView(.animation(paused: game.paused || game.done)) { timeline in
      let lead = game.lead
      let elapsed = lead?.elapsed ?? 4000
      let intro = lead?.phase == .intro ? elapsed : nil
      let draw = game.roadTime(at: ProcessInfo.processInfo.systemUptime)
      let r = game.previewRound(at: draw)
      VStack(spacing: 0) {
        ScoreBar(game: game, r: game.round, frame: game.scoreMotion.sample(
          r, durationMS: game.durationMS, at: draw, quiet: reduceMotion))
        ZStack {
          if !focus { PlayBackdrop(game: game, round: r, lift: fret.lift) }
          Highway(r: r, projected: draw, lift: fret.lift, intro: intro)
            .opacity(intro == nil || elapsed >= 2000 ? 1 : 0)
          if lead?.phase == .resume { ResumeCountdown(elapsed: elapsed) }
          controls(lead == nil && r.meter.ready, fret)
        }.clipped()
      }.onChange(of: timeline.date) { _, _ in game.tick() }
    }
  }
  @ViewBuilder private func playfield(_ fret: FretLayout) -> some View {
    let playing = !game.paused && !game.done
    #if !RENDER_STILLS
      if let renderer = RoadRenderer.shared {
        ZStack(alignment: .top) {
          // Keep the Metal surface warm during a pause, but remove every
          // live control (including UIKit's fret board) from the hierarchy.
          LiveRoad(
            game: game, focus: focus, reduceMotion: reduceMotion, renderer: renderer,
            playing: playing, lift: fret.lift
          )
          .allowsHitTesting(false).accessibilityHidden(true)
          if playing {
            VStack(spacing: 0) {
              ScoreBar(game: game, metal: true)
              ZStack { controls(game.display.ready, fret) }
                .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
            }
          }
        }.clipped()
      } else if playing {
        fallback(fret)
      }
    #else
      if playing { fallback(fret) }
    #endif
  }
  var body: some View {
    ZStack {
      Color.black.ignoresSafeArea()
      // The layer covers the glass. Only controls and the strike plane move.
      GeometryReader { geo in
        let fret = FretLayout(size: geo.size, home: bottom, preference: position)
        playfield(fret)
      }.padding(.bottom, -bottom)
      if game.paused || game.done {
        Color.black.opacity(0.92).ignoresSafeArea()
        // Gameplay controls are already unmounted. A modal trait here would
        // make each independent result (stars, rank) appear as an alert.
        PauseConsole(game: game, retry: retry, quit: quit)
      }
    }
    .overlay {
      if !game.done && !game.paused { DeviceTrim(paintBottom: false) }
    }
    #if os(iOS)
      .onChange(of: !game.paused && !game.done, initial: true) { _, playing in
        UIApplication.shared.isIdleTimerDisabled = playing
      }
      .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    #endif
    .onChange(of: phase) { _, p in if p != .active && !game.done { game.pause() } }
  }
}
#if os(iOS)
  struct Controls: UIViewRepresentable {
    let game: Session
    let bottom: CGFloat
    func makeUIView(context: Context) -> Pad {
      let v = Pad()
      v.game = game
      v.bottom = bottom
      v.isMultipleTouchEnabled = true
      #if DEBUG
        if CommandLine.arguments.contains("--touch-clock") {
          v.isAccessibilityElement = true
          v.accessibilityIdentifier = "FretBoard"
          v.accessibilityLabel = "Fret board"
        }
      #endif
      return v
    }
    func updateUIView(_ v: Pad, context: Context) { v.bottom = bottom }
  }
  final class Pad: UIView {
    weak var game: Session?
    var bottom: CGFloat = 0
    #if DEBUG
      override var accessibilityValue: String? {
        get {
          if FrameProfiler.enabled { return FrameProfiler.shared.report() }
          if CommandLine.arguments.contains("--meter-probe"), let r = game?.round {
            return [r.meter.units, r.powered ? 1 : 0, r.activationCount, r.multiplier, r.lastTime]
              .map(String.init).joined(separator: ",")
          }
          if CommandLine.arguments.contains("--tone-probe") {
            guard let active = game?.player.filterActive else { return "fallback" }
            return active ? "filtered" : "clear"
          }
          return super.accessibilityValue
        }
        set { super.accessibilityValue = newValue }
      }
    #endif
    private func send(_ set: Set<UITouch>, phase: FretPad<ObjectIdentifier>.Phase, event: UIEvent?)
    {
      guard let game, bounds.width > 0 else { return }
      let scale = 320 / bounds.width
      func logicalY(_ point: CGPoint) -> CGFloat {
        FretLayout.logicalY(point.y, height: bounds.height, width: bounds.width, gap: bottom)
      }
      var samples: [(ObjectIdentifier, UITouch)] = []
      var simultaneous = 0
      for touch in set {
        let id = ObjectIdentifier(touch)
        if phase == .began && set.count > 1 {
          let point = touch.location(in: self)
          simultaneous |= FretPad<ObjectIdentifier>.coverage(
            x: point.x * scale, y: logicalY(point))
        }
        if phase == .moved, let points = event?.coalescedTouches(for: touch), !points.isEmpty {
          for sample in points { samples.append((id, sample)) }
        } else {
          samples.append((id, touch))
        }
      }
      for (id, sample) in samples.sorted(by: { $0.1.timestamp < $1.1.timestamp }) {
        let point = sample.location(in: self)
        game.touch(
          id, phase, x: point.x * scale, y: logicalY(point),
          timestamp: sample.timestamp, simultaneous: simultaneous)
      }
    }
    override func touchesBegan(_ set: Set<UITouch>, with event: UIEvent?) {
      send(set, phase: .began, event: event)
    }
    override func touchesMoved(_ set: Set<UITouch>, with event: UIEvent?) {
      send(set, phase: .moved, event: event)
    }
    override func touchesEnded(_ set: Set<UITouch>, with event: UIEvent?) {
      send(set, phase: .ended, event: event)
    }
    override func touchesCancelled(_ set: Set<UITouch>, with event: UIEvent?) {
      send(set, phase: .cancelled, event: event)
    }
  }
#else
  struct Controls: View {
    let game: Session
    @FocusState var active: Bool
    var body: some View {
      Color.clear.contentShape(Rectangle()).focusable().focused($active).focusEffectDisabled()
        .onAppear { active = true }.onChange(of: game.paused) { _, paused in active = !paused }
        .onKeyPress(phases: [
          .down, .up,
        ]) { key in
          if key.key == .space && key.phase == .down {
            game.activate()
            return .handled
          }
          if let i = Array("dfjk").firstIndex(of: key.characters.first ?? " ") {
            if key.phase == .up { game.releaseKey(i) } else { game.input(i, 0) }
            return .handled
          }
          if key.phase == .down && (key.key == .leftArrow || key.key == .rightArrow),
            !game.round.held.isEmpty || game.round.cursor < game.round.notes.count
          {
            game.input(
              game.round.held.keys.first ?? game.round.notes[game.round.cursor].trailingLane,
              key.key == .leftArrow ? -1 : 1)
            return .handled
          }
          return .ignored
        }
    }
  }
#endif

private struct PauseButtonStyle: ButtonStyle {
  let display: PlayDisplay
  func makeBody(configuration: Configuration) -> some View {
    // Keep button semantics and pointer cancellation in SwiftUI. The
    // visible press state is part of the same pass as the score.
    Color.clear.frame(width: 56, height: 44)
      .contentShape(Rectangle())
      .onChange(of: configuration.isPressed) { _, down in display.pausePressed = down }
      .onDisappear { display.pausePressed = false }
  }
}

struct ScoreBar: View {
  let game: Session
  private let preview: PlayDisplay.Score?
  private let frame: ScoreFrame?
  private let metal: Bool
  init(game: Session, r: RoundState? = nil, frame: ScoreFrame? = nil, metal: Bool = false) {
    self.game = game
    self.metal = metal
    self.frame = frame
    preview = r.map { PlayDisplay.Score($0, durationMS: game.durationMS) }
  }
  private func previewFrame(_ score: PlayDisplay.Score) -> ScoreFrame {
    let meter = score.meter
    var value = frame ?? ScoreFrame(
      elapsed: CGFloat(meter.elapsed), earned: CGFloat(meter.gold),
      stars: CGFloat(score.stars) / 10, score: .init(score.value),
      accuracy: .init(score.accuracy), seconds: .init(meter.remaining))
    value.pausePressed = game.display.pausePressed
    return value
  }
  var body: some View {
    let score = preview ?? game.display.score
    let meter = score.meter
    Screen320 { _ in
      ZStack(alignment: .topLeading) {
        if !metal {
          MeterFace(frame: previewFrame(score)).accessibilityHidden(true)
        }
        // Keep real accessibility values and pause gestures in SwiftUI.
        // The animated glyphs have no separate accessibility identity.
        // The rating belongs to the five stars. A full-size accessibility
        // frame overlaps the neighbouring pause button and the readouts.
        Color.clear.frame(width: 140, height: 28).position(x: ScoreRow.midX, y: ScoreRow.midY)
          .allowsHitTesting(false)
          .accessibilityElement(children: .ignore).accessibilityLabel("Stars")
          .accessibilityValue("\(score.stars / 10) of 5")
        Text(String(score.value)).font(.stage(.control)).tracking(1)
          .foregroundStyle(.clear).allowsHitTesting(false)
          .lineLimit(1).minimumScaleFactor(0.82)
          .frame(width: ScoreRow.score.width, height: ScoreRow.score.height, alignment: .trailing)
          .position(x: ScoreRow.score.midX, y: ScoreRow.midY)
          .accessibilityIdentifier("Score")
          #if DEBUG
            .accessibilityValue(game.display.diagnostic ?? String(score.value))
          #endif
        Text("\(score.accuracy)%").font(.stage(.secondaryControl))
          .foregroundStyle(.clear).allowsHitTesting(false).lineLimit(1).minimumScaleFactor(0.78)
          .frame(width: 41).position(x: 22, y: 43).accessibilityIdentifier("Accuracy")
        Text(meter.countdown).font(.stage(.secondaryControl))
          .foregroundStyle(.clear).allowsHitTesting(false).lineLimit(1).minimumScaleFactor(0.78)
          .frame(width: 41).position(x: 298, y: 43).accessibilityIdentifier("Time left")
        Button("pause") { game.pause() }.buttonStyle(PauseButtonStyle(display: game.display))
          .accessibilityLabel("pause").placed(0, 0, 56, 44)
      }
    }.aspectRatio(320.0 / ScoreFrame.height, contentMode: .fit)
  }
}
