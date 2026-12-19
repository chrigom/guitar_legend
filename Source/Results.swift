import SwiftUI

private func resultNumber(_ n: Int) -> String {
  n.formatted(.number.locale(Locale(identifier: "en_US")))
}

struct LevelStrip: View {
  let part: Int, points: Int
  var flash: Double = 0
  var completed = false
  var body: some View {
    let source = CareerCatalog.shared
    let rank = source.rank(part, points)
    let next = source.nextRank(part, points)
    let progress = next.map { CGFloat(points - rank.sp) / CGFloat(max(1, $0.sp - rank.sp)) } ?? 1
    RankPanel(
      bass: part == 1, number: rank.number, next: next?.number, title: rank.title,
      progress: completed ? 1 : progress, flash: flash)
  }
}

struct ResultsScreen: View {
  let game: Session
  let retry: () -> Void, quit: () -> Void
  @Environment(\.quietStage) var reduceMotion
  @State private var detail = 0
  @State private var finished = false
  @State private var began: TimeInterval?
  @State private var counting = false
  @State private var showDock = false
  @Environment(\.screenInsets) private var insets
  @State private var still: CGImage?
  private var summary: RoundSummary { game.summary }
  private var part: Int { game.index / 4 }
  private var immediate: Bool {
    finished || reduceMotion || CommandLine.arguments.contains("--render-stills")
  }

  func portrait() -> CGImage? {
    let style = Band.shared.style(bass: part == 1)
    let win = "win0" + String(game.round.stars)
    var camera = ArtistCamera(light: [0.99, 0.65, 0.34], venue: nil)
    camera.shot = DirectionLibrary.shared?.cameras["all_eog_shot_01"]?.sample(0)
    // The original camera is offset for the 3D slideshow. Move its
    // origin before projection so the left arm reaches the screen edge.
    camera.shot?.origin.x -= 0.036
    var pose = Performance(
      main: PoseSample(
        clip: String(style.gender.prefix(1)) + "_guitarist_" + win, seconds: 0, loops: false))
    pose.add(style.gender + "_expressions_" + win, 0)
    return ArtistMetal.shared?.image(
      style: style, camera: camera, action: pose, width: 1320, height: 1980)
  }
  var body: some View {
    Group {
      if detail != 0 {
        PostDetail(game: game, rank: detail == 1) {
          Sound.shared.play("UI_Back_01")
          detail = 0
        }
      } else {
        let column = ScoreColumn((0..<4).map { raw($0) })
        let award = RankAward(
          before: summary.before, after: summary.after,
          thresholds: CareerCatalog.shared.ranks[part].filter(\.active).map(\.sp))
        let cues = ResultsCount.cues(stars: game.round.stars)
        Screen320 { h in
          // Keep the touch targets mounted through the display-link handoff.
          ZStack {
            if immediate {
              presentation(8, height: h, column: column, award: award)
            } else {
              TimelineView(.animation(minimumInterval: 1.0 / 60)) { _ in
                let time = began.map { max(0, ProcessInfo.processInfo.systemUptime - $0) } ?? 0
                presentation(time, height: h, column: column, award: award)
                  .onChange(of: time) { previous, current in
                    updateSounds(from: previous, to: current, cues: cues)
                  }
              }
            }
            Color.clear.contentShape(Rectangle()).onTapGesture { finished = true }
              .placed(0, 0, 320, h).accessibilityHidden(true)
            if immediate || showDock {
              buttons
                .placed(0, h - 82, 320, 82)
                .transition(.identity)
            }
          }.frame(width: 320, height: h).clipped()
        }
        .background {
          AwardBackdrop(top: insets.top, bottom: insets.bottom)
            .padding(.top, -insets.top).padding(.bottom, -insets.bottom)
        }
      }
    }
    .overlay {
      if detail != 0 { DeviceTrim() }
      #if DEBUG
        if FrameProfiler.enabled { RoundMetrics() }
      #endif
    }
    .menuBack(enabled: detail != 0) {
      Sound.shared.play("UI_Back_01")
      detail = 0
    }
    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: detail)
    .onAppear {
      if still == nil { still = portrait() }
      if began == nil { began = ProcessInfo.processInfo.systemUptime }
    }
    .onChange(of: immediate) { _, done in if done { setCounter(false) } }
    .onDisappear { setCounter(false) }
  }

  private func presentation(
    _ now: Double, height h: CGFloat, column: ScoreColumn, award: RankAward
  ) -> some View {
    ZStack {
      let grid = ScoreGrid(height: h)
      endScene(h, at: now)
      let rank = award.frame(at: now)
      let rise = ResultsCount.ease(now, from: ResultsCount.rankEntrance, duration: 0.39)
      LevelStrip(
        part: part, points: rank.points, flash: rank.flash, completed: rank.completed
      )
      .opacity(rise).placed(0, grid.rankY + 152 * (1 - rise), 320, 69)
      .accessibilityHidden(rise < 1)
      let starsIn = ResultsCount.ease(now, from: 0.14, duration: 0.44)
      StarStrip(
        stars: game.round.stars, perfect: game.round.accuracy == 100 && game.round.stars == 5,
        seconds: now - ResultsCount.firstStar + 1
      ).opacity(starsIn).placed(0, 6 - 20 * (1 - starsIn), 320, 70)
      ForEach(0..<4) { i in
        let arrival = ResultsCount.ease(now, from: ResultsCount.entry(i), duration: 0.30)
        let x = 320 - column.width * arrival
        score(i, at: now, column: column)
          .opacity(min(1, arrival * 2))
          .placed(x, grid.y(i), column.width, 54)
          .accessibilityHidden(arrival < 1)
      }
    }.frame(width: 320, height: h)
  }

  private func setCounter(_ active: Bool) {
    guard counting != active else { return }
    counting = active
    Sound.shared.loop(.counter, on: active)
  }

  private func updateSounds(
    from previous: Double, to current: Double, cues: [(Double, String)]
  ) {
    guard !immediate else { return }
    for (time, sound) in cues where previous < time && current >= time {
      Sound.shared.play(sound)
    }
    let rolling = (0..<4).contains { i in
      current >= ResultsCount.start(i) && ResultsCount.value(raw(i), row: i, at: current) < raw(i)
    }
    let ranking =
      summary.after > summary.before
      && (ResultsCount.meterStart..<ResultsCount.meterEnd).contains(current)
    setCounter(rolling || ranking)
    if current >= ResultsCount.dockStart && !showDock {
      showDock = true
    }
    if current >= ResultsCount.end { finished = true }
  }

  @ViewBuilder private func endScene(_ h: CGFloat, at now: Double) -> some View {
    let extra = h - 480
    let photo = still ?? (CommandLine.arguments.contains("--render-stills") ? portrait() : nil)
    let reveal = ResultsCount.ease(now, from: 0, duration: 0.6)
    if let photo {
      Image(decorative: photo, scale: 1).resizable().scaledToFit()
        .brightness(-0.15).contrast(1.05)
        .shadow(color: .black.opacity(0.52), radius: 3, y: 3)
        .opacity(reveal)
        .placed(-1 - 16 * (1 - reveal), 64 + extra * 0.28, 303, 454.5)
    }
    AwardSparks(time: now, height: h).allowsHitTesting(false)
  }
  private func raw(_ i: Int) -> Int {
    switch i {
    case 0: return game.round.score
    case 1: return game.round.accuracy
    case 2: return summary.notes
    default: return summary.bonus
    }
  }
  private func score(_ i: Int, at now: Double, column: ScoreColumn) -> some View {
    let count = ResultsCount.value(raw(i), row: i, at: now)
    let record = i == 0 ? summary.bestScore : i == 1 && summary.bestAccuracy
    let finish = ResultsCount.start(i) + ResultsCount.duration
    let sheen = ResultsCount.fraction(now, from: finish - 0.12, duration: 0.44)
    let flash = sin(.pi * ResultsCount.fraction(now, from: finish - 0.09, duration: 0.30))
    return ScoreRibbon(
      column: column, row: i, value: count, best: record && now >= finish,
      sweep: sheen, impact: flash
    )
    .shadow(color: .black.opacity(0.58), radius: 2, y: 1.5)
  }
  var buttons: some View {
    ResultsDock(
      retry: retry, rank: { show(1) }, stats: { show(2) }, songs: quit, animate: !immediate)
  }
  func show(_ mode: Int) {
    finished = true
    Sound.shared.play("UI_Check_Box")
    detail = mode
  }
}

#if DEBUG
  // The fret board is removed when play ends. Expose one snapshot to the
  // profiling run without retaining a touch surface under the results.
  private struct RoundMetrics: View {
    @State private var report = ""
    var body: some View {
      Color.clear.frame(width: 1, height: 1).allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("RoundMetrics")
        .accessibilityLabel("Frame timing")
        .accessibilityValue(report)
        .onAppear { report = FrameProfiler.shared.report() }
    }
  }
#endif

private struct PostDetail: View {
  let game: Session
  let rank: Bool
  let back: () -> Void
  var body: some View {
    VStack(spacing: 0) {
      MetalHeader(title: rank ? "Skill Points" : "Song Stats", back: back)
      Screen320 { _ in details }
    }
  }
  private var details: some View {
    let r = game.round
    let part = game.index / 4
    let report = game.summary
    return VStack(spacing: 0) {
      VStack(spacing: 3) {
        Text(game.song.title).font(.stage(.heading)).lineLimit(2)
          .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        Text((part == 0 ? "GUITAR" : "BASS") + "  |  " + levels[game.index % 4].uppercased()).font(
          .stage(.badge)
        ).foregroundStyle(gold)
      }.padding(.horizontal, 14).padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 58)
        .background(StageCell())
      if rank {
        LevelStrip(part: part, points: report.after)
        ScrollView {
          LazyVStack(spacing: 0) {
            row("Notes", report.notes)
            row("Challenges", report.bonus)
            row("Total SP", report.after)
            if let next = CareerCatalog.shared.nextRank(part, report.after) {
              row("SP to next rank", next.sp - report.after)
            }
            ForEach(report.earnedRanks) { rank in
              StageSection(title: rank.title.uppercased())
              ForEach(
                Closet.shared.items.filter {
                  rank.assets.contains($0.key) && $0.gender == Band.shared.gender
                }
              ) { piece in
                HStack {
                  ActionGlyph(glyph: .check, active: true).frame(width: 33, height: 33)
                  Text(piece.title).font(.stage(.control))
                }.padding(6)
              }
            }
            ForEach(report.unlocked) { goal in
              ChallengeRow(goal: goal, earned: true, value: 0)
            }
          }
        }
      } else {
        ScrollView {
          LazyVStack(spacing: 0) {
            row("Score", r.score)
            row("Accuracy", r.accuracy, "%")
            if r.timing.count > 0 {
              TimingReport(timing: r.timing).padding(.horizontal, 20).padding(.vertical, 16)
            }
            row("Best streak", r.best)
            row("Highest multiplier", r.bestMultiplier, "×")
            ForEach(
              Array(r.stats.dropFirst().filter { $0.0 != "Total score" }.enumerated()), id: \.offset
            ) { _, entry in
              row(entry.0, entry.1)
            }
            row("Sustain points", r.sustainPoints)
            row("Boost earned", r.energyEarned, "%")
          }
        }
      }
    }.background(ConsoleBackdrop())
  }
  private func row(_ name: String, _ val: Int, _ unit: String = "") -> some View {
    StageStatLine(name: name, value: resultNumber(val) + unit)
  }
}
