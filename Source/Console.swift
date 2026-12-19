import SwiftUI

struct PressStyle: ButtonStyle {
  @Environment(\.quietStage) private var quiet
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .opacity(configuration.isPressed ? 0.76 : 1)
      .scaleEffect(configuration.isPressed && !quiet ? 0.975 : 1)
      .animation(quiet ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
  }
}

struct SongConsole: View {
  let song: Song
  @Binding var part: Int
  @Binding var level: Int
  @AppStorage("focusMode") var focus = false
  let play: () -> Void
  let back: () -> Void
  var requirement: Challenge? = nil
  @State private var guitar = CareerProgress.load(0)
  @State private var bass = CareerProgress.load(1)
  var index: Int { part * 4 + level }
  private var saved: CareerProgress.Score? {
    (part == 0 ? guitar : bass).charts[song.id + String(index)]
  }
  var best: Int {
    max(saved?.score ?? 0, UserDefaults.standard.integer(forKey: song.id + String(index)))
  }
  @Environment(\.quietStage) private var quiet
  private var motion: Animation? { quiet ? nil : .easeInOut(duration: 0.16) }

  private func option<Label: View>(
    _ title: String, active: Bool, allowed: Bool, value: String = "",
    action: @escaping () -> Void, @ViewBuilder label: () -> Label
  ) -> some View {
    Button {
      guard !active else { return }
      Sound.shared.play("UI_Check_Box")
      action()
    } label: {
      label()
        .foregroundStyle(!allowed ? StageInk.dim : active ? StageInk.honey : StageInk.silver)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SelectionPlate(lit: active))
        .contentShape(Rectangle())
        .animation(motion, value: active)
    }.accessibilityLabel(title).accessibilityValue(value)
      .accessibilityAddTraits(active ? .isSelected : [])
      .disabled(!allowed)
  }

  private func instrument(_ i: Int, progress: CareerProgress) -> some View {
    let title = i == 0 ? "Guitar" : "Bass"
    let number = CareerCatalog.shared.rank(i, progress.sp).number
    return option(
      title, active: part == i, allowed: requirement?.instrument != 1 - i,
      value: "Rank \(number)", action: { part = i }
    ) {
      HStack(spacing: 10) {
        TuningIcon(bass: i == 1, lit: part == i, iconLabel: title).frame(width: 31, height: 39)
          .opacity(requirement?.instrument == 1 - i ? 0.5 : 1)
        VStack(alignment: .leading, spacing: 2) {
          Text(title).font(.stage(.control))
          Text("RANK \(number)").font(.stage(.badge))
            .foregroundStyle(requirement?.instrument == 1 - i ? StageInk.dim :
              part == i ? StageInk.honey : StageInk.silver)
        }
      }.frame(width: 94, alignment: .leading)
    }
  }

  private var difficulties: some View {
    HStack(spacing: 6) {
      ForEach(levels.indices, id: \.self) { i in
        option(
          levels[i], active: level == i, allowed: requirement?.applies(to: i) ?? true,
          action: { level = i }
        ) {
          VStack(spacing: 0) {
            ActionGlyph(
              glyph: StageGlyph.difficulty[i], active: level == i, ring: false, iconLabel: levels[i])
              .frame(width: 32, height: 32)
            Text(levels[i]).font(.stage(.badge)).lineLimit(1).minimumScaleFactor(0.9)
          }.padding(.bottom, 4)
        }
      }
    }
  }

  private var record: some View {
    let score = best
    let stars = max(saved?.stars ?? 0, RoundState.rating(for: score, base: song.scores[index]))
    return HStack(spacing: 7) {
      RatingStrip(count: stars).frame(width: 104, height: 23)
      Spacer(minLength: 0)
      Text("BEST").font(.stage(.badge)).foregroundStyle(Color(rgb: 0xABACB7))
      Text(score.formatted(.number.locale(Locale(identifier: "en_US"))))
        .font(.stage(.title)).foregroundStyle(StageInk.amber).monospacedDigit()
        .lineLimit(1).minimumScaleFactor(0.76)
    }
    .accessibilityElement(children: .combine)
  }

  private var footer: some View {
    HStack(spacing: 12) {
      Button {
        focus.toggle()
        Sound.shared.play("UI_Check_Box")
      } label: {
        VStack(spacing: 6) {
          Capsule()
            .fill(focus ? StageInk.amber : Color(rgb: 0x393B43))
            .overlay(alignment: focus ? .trailing : .leading) {
              Circle().fill(focus ? .black : .white).padding(2.5)
            }
            .frame(width: 38, height: 22)
            .animation(motion, value: focus)
          Text("Focus Mode").font(.stage(.secondaryControl)).foregroundStyle(.white)
        }.frame(width: 93, height: 60).contentShape(Rectangle())
      }.accessibilityLabel("Focus Mode").accessibilityValue(focus ? "On" : "Off")
        .accessibilityHint("Hide the concert during play").selectionFeedback(focus)
      Rectangle().fill(.white.opacity(0.15)).frame(width: 0.7, height: 38)
      Button("PLAY", action: play)
        .buttonStyle(StartButtonStyle(type: .play, diameter: 54))
        .frame(height: 64).keyboardShortcut(.defaultAction)
    }.padding(.horizontal, 16).frame(maxHeight: .infinity).background(StageDock(count: 1))
  }

  var body: some View {
    Screen320 { h in
      let extra = max(0, h - 480)
      let mission = requirement == nil ? 0 : min(24, extra * 0.35)
      let more = extra - mission
      let design = RecordPrint(song)
      ZStack {
        ConsoleBackdrop(tone: design.shade)
        if let requirement, mission > 18 {
          StageFittedText(title: requirement.title, role: .secondaryControl)
            .foregroundStyle(StageInk.honey).placed(16, 49, 288, mission)
        }
        TrackHeader(song: song, cover: min(91, 68 + more * 0.16))
          .placed(0, 60 + mission + more * 0.08, 320, 72 + more * 0.19)
        SamplePlayer(song: song).placed(15, 134 + mission + more * 0.27, 289, 44)
        MusicSection(title: "INSTRUMENT").placed(0, 182 + mission + more * 0.37, 320, 18)
        HStack(spacing: 8) {
          instrument(0, progress: guitar)
          instrument(1, progress: bass)
        }.placed(16, 206 + mission + more * 0.4, 288, 50 + more * 0.11)
        MusicSection(title: "DIFFICULTY").placed(0, 266 + mission + more * 0.61, 320, 18)
        difficulties.placed(16, 289 + mission + more * 0.65, 288, 57 + more * 0.1)
        record.placed(16, 351 + mission + more * 0.83, 288, 40)
        let dock = 80 + min(12, more * 0.08)
        footer.placed(0, h - dock, 320, dock)
      }.frame(width: 320, height: h)
    }.overlay(alignment: .top) {
      MetalHeader(title: requirement == nil ? "Quickplay" : "Challenge", back: back,
        favoriteID: song.id)
    }.background(StageInk.deck.ignoresSafeArea()).buttonStyle(PressStyle()).selectionFeedback(index)
  }
}

struct PauseConsole: View {
  let game: Session
  let retry: () -> Void, quit: () -> Void
  var body: some View {
    if game.done {
      ResultsScreen(game: game, retry: retry, quit: quit)
    } else {
      BreakScreen(game: game, retry: retry, quit: quit).transition(.opacity)
    }
  }
}

struct SoundSettings: View {
  @AppStorage("musicGain") var music = 0.38
  @AppStorage("effectsGain") var effects = 0.8
  @State private var examples = GameplayCues.MissStrings()

  private func volume(
    _ title: String, _ value: Binding<Double>, icon: String, edit: @escaping (Bool) -> Void
  ) -> some View {
    VStack(spacing: 5) {
      HStack(spacing: 10) {
        Image(systemName: icon).font(.stage(.control)).foregroundStyle(
          StageInk.amber
        )
        .frame(width: 21).accessibilityHidden(true)
        Text(title).font(.stage(.control)).lineLimit(1).minimumScaleFactor(0.8)
        Spacer()
        Text("\(Int((value.wrappedValue*100).rounded()))%")
          .font(.stage(.control)).monospacedDigit().foregroundStyle(StageInk.honey)
      }
      Slider(value: value, in: 0...1, onEditingChanged: edit)
        .accessibilityLabel(title)
        .onChange(of: value.wrappedValue) { _, _ in Sound.shared.updateVolume() }
    }
  }

  private func soundKey(_ title: LocalizedStringKey, _ symbol: String, action: @escaping () -> Void)
    -> some View
  {
    Button(title, action: action)
      .buttonStyle(StageOptionStyle(icon: symbol, accent: StageInk.honey))
  }

  var body: some View {
    VStack(spacing: 12) {
      volume("Music & song previews", $music, icon: "music.note") { active in
        if active { Sound.shared.background(.menu) }
      }
      volume("Sound effects", $effects, icon: "speaker.wave.2.fill") { active in
        if !active { Sound.shared.play("UI_Check_Box") }
      }
      StageButtonGroup {
        soundKey("TEST SOUND", "waveform") { Sound.shared.play("UI_Play_Game") }
        soundKey("TEST MISS", "guitars") { Sound.shared.play(examples.next()) }
          .accessibilityHint("Hear a different missed string with each tap")
      }
    }
  }
}

/// A grip is independent of audio calibration and persists across songs.
struct FretHeightControl: View {
  var compact = false
  @AppStorage("fretPosition") private var position = FretLayout.normal
  @Environment(\.screenInsets) private var insets
  static func available(_ bottom: CGFloat) -> Bool { bottom > 0 && bottom < 80 }

  private func option(_ title: String, _ amount: Double) -> some View {
    let active = abs(position - amount) < 0.001
    return Button(title) {
      position = amount
      Sound.shared.play("UI_Check_Box")
    }.buttonStyle(
      StageOptionStyle(selected: active) {
        Canvas { g, bounds in
          let rect = CGRect(origin: .zero, size: bounds).insetBy(dx: 0.6, dy: 0.6)
          let edge = Path(roundedRect: rect, cornerSize: CGSize(width: 4, height: 4))
          let accent = active ? StageInk.honey : Color(rgb: 0xA6AAB6)
          g.stroke(edge, with: .color(accent.opacity(0.8)), lineWidth: 1)
          let y = rect.maxY - 4.3 - CGFloat(amount) * 5.8
          g.fill(
            Path(
              roundedRect: CGRect(x: rect.minX + 2, y: y - 1.6, width: rect.width - 4, height: 3.2),
              cornerRadius: 1),
            with: .color(accent))
        }.frame(width: 14, height: 23)
      }
    ).accessibilityAddTraits(active ? .isSelected : [])
      .accessibilityIdentifier("fret." + title.lowercased())
  }

  var body: some View {
    if Self.available(insets.bottom) {
      VStack(spacing: compact ? 9 : 12) {
        HStack {
          Text("Fret height").stageText(.heading)
          Spacer()
          if !compact || ![0, 1, 1.4].contains(position) {
            Text(position == 1 ? "Automatic" : String(Int((position * 100).rounded())) + "%")
              .font(.stage(.secondaryControl)).monospacedDigit().foregroundStyle(StageInk.honey)
          }
        }
        StageButtonGroup {
          option("LOW", 0)
          option("AUTO", FretLayout.normal)
          option("HIGH", FretLayout.range.upperBound)
        }
        if !compact {
          Slider(value: $position, in: FretLayout.range, step: 0.05)
            .accessibilityLabel("Fret height")
            .accessibilityValue(
              Text(position == 1 ? "Automatic" : String(Int((position * 100).rounded())) + "%"))
        }
      }
    }
  }
}
