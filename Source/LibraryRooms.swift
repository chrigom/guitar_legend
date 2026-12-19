import SwiftUI

private struct AppearanceSettings: View {
  @AppStorage("solidControls") private var solid = false
  @AppStorage("selectionHaptics") private var haptics = true
  @AppStorage("showLastPlayed") private var showRecent = true
  @AppStorage("lastPlayedChart") private var lastPlayed = ""
  @Environment(\.systemSolidControls) private var systemSolid

  private func option(
    _ title: LocalizedStringKey, icon: String, id: String, value: Binding<Bool>,
    systemEnabled: Bool = false
  ) -> some View {
    Toggle(isOn: systemEnabled ? .constant(true) : value) {
      HStack(spacing: 10) {
        Image(systemName: icon).foregroundStyle(StageInk.amber)
          .frame(width: 23).accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
          Text(title).stageText(.body).fixedSize(horizontal: false, vertical: true)
          if systemEnabled {
            Text("Controlled by system settings").stageText(.caption).foregroundStyle(StageInk.silver)
          }
        }
      }
    }.toggleStyle(.switch).tint(StageInk.amber)
      .frame(minHeight: StageMetrics.controlHeight).disabled(systemEnabled)
      .accessibilityIdentifier(id)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Appearance & feedback").font(.stage(.heading)).accessibilityAddTraits(.isHeader)
      VStack(spacing: 2) {
        option("Solid controls", icon: "square.on.square", id: "settings.solid",
          value: $solid, systemEnabled: systemSolid)
        StageRule(color: .white.opacity(0.18))
        option("Last played on Home", icon: "clock.arrow.circlepath", id: "settings.recent", value: $showRecent)
        #if os(iOS)
          StageRule(color: .white.opacity(0.18))
          option("Selection haptics", icon: "hand.tap", id: "settings.haptics", value: $haptics)
        #endif
      }.padding(.horizontal, 15).padding(.vertical, 4)
        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 20))
      if !lastPlayed.isEmpty {
        Button { lastPlayed = "" } label: {
          Label("Clear last played", systemImage: "clock.arrow.circlepath")
            .font(.stage(.control)).frame(minHeight: StageMetrics.minimumTarget).contentShape(Rectangle())
        }
        .foregroundStyle(StageInk.amber).accessibilityIdentifier("settings.clearRecent")
        .accessibilityHint("Removes the shortcut from Home. Scores are kept.")
      }
    }
  }
}

struct MixConsole: View {
  @Binding var offset: Double
  @Environment(\.screenInsets) private var insets

  private func step(_ delta: Double) -> some View {
    Button {
      offset = min(300, max(-300, offset + delta))
    } label: {
      Image(systemName: delta < 0 ? "minus" : "plus")
        .font(.stage(.control)).foregroundStyle(StageInk.honey)
        .stageSquare()
        .background(SelectionPlate(lit: false, radius: 14)).contentShape(Rectangle())
    }
    .accessibilityLabel(delta < 0 ? "Decrease offset" : "Increase offset")
    .accessibilityHint("5 milliseconds")
    .disabled(delta < 0 ? offset <= -300 : offset >= 300)
    .opacity((delta < 0 ? offset <= -300 : offset >= 300) ? 0.42 : 1)
  }

  private var calibration: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack {
        Text("Audio calibration").font(.stage(.heading))
        Spacer()
        Button("RESET") { offset = 0 }
          .font(.stage(.secondaryControl)).foregroundStyle(StageInk.honey)
          .frame(minWidth: 62, minHeight: StageMetrics.minimumTarget)
          .contentShape(Rectangle()).accessibilityLabel("RESET")
      }
      HStack {
        step(-5)
        Spacer()
        Text("\(Int(offset)) ms").font(.stage(.display)).monospacedDigit()
          .accessibilityIdentifier("CalibrationValue")
        Spacer()
        step(5)
      }
      Slider(value: $offset, in: -300...300, step: 5)
        .accessibilityLabel("Audio calibration").accessibilityValue(Text("\(Int(offset)) ms"))
      Text("Increase if notes arrive before the sound.")
        .font(.stage(.detail)).foregroundStyle(Color(rgb: 0xBBBEC7))
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  var body: some View {
    ScrollView {
      VStack(spacing: 18) {
        SoundSettings()
        if FretHeightControl.available(insets.bottom) {
          StageRule(color: .white.opacity(0.23))
          FretHeightControl()
        }
        StageRule(color: .white.opacity(0.23))
        calibration
        StageRule(color: .white.opacity(0.23))
        AppearanceSettings()
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
          as? String
        {
          Text("Guitar Legend  " + version).font(.stage(.caption))
            .foregroundStyle(Color(rgb: 0xA8AAB5)).padding(.top, 5)
        }
      }.padding(StageMetrics.inset)
    }
  }
}

struct LibraryBulletin: View {
  let songs: [Song]
  let stories: [MusicFeed.Story]
  let openLibrary: () -> Void
  let help: () -> Void
  let settings: () -> Void

  private var rack: some View {
    // A repeatable spread from the installed library, even when offline.
    let sorted = songs.sorted { $0.id < $1.id }
    return ZStack {
      ForEach(-2..<3, id: \.self) { i in
        if !sorted.isEmpty {
          let song = sorted[(sorted.count * (i + 2) / 5 + sorted.count / 11) % sorted.count]
          RecordSleeve(song).equatable().frame(width: 105, height: 105)
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.white.opacity(0.09)))
            .shadow(color: .black.opacity(0.54), radius: 7, x: 0, y: 5)
            .rotationEffect(.degrees(Double(i) * 11)).offset(
              x: CGFloat(i) * 40, y: CGFloat(abs(i)) * 9
            )
            .zIndex(-Double(abs(i)))
        }
      }
    }.frame(maxWidth: .infinity).frame(height: 155).accessibilityHidden(true)
  }

  private func entry(
    _ title: String, _ detail: String, _ symbol: String, _ perform: @escaping () -> Void
  ) -> some View {
    Button(action: perform) {
      HStack(spacing: 13) {
        Image(systemName: symbol).font(.stage(.play))
          .foregroundStyle(StageInk.amber).frame(width: 33)
        VStack(alignment: .leading, spacing: 4) {
          Text(title).stageText(.control)
          Text(detail).stageText(.detail).foregroundStyle(StageInk.silver)
        }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
        Image(systemName: "chevron.right").font(.stage(.badge)).foregroundStyle(
          StageInk.dim)
      }.padding(.vertical, 16).padding(.horizontal, 4)
        .frame(maxWidth: .infinity, minHeight: 64).contentShape(Rectangle())
    }.accessibilityLabel(title).accessibilityHint(detail)
  }

  var body: some View {
    ScrollView {
      VStack(spacing: 0) {
        ForEach(stories) { item in
          VStack(alignment: .leading, spacing: 7) {
            Text(item.title).stageText(.title).foregroundStyle(StageInk.honey)
              .fixedSize(horizontal: false, vertical: true)
            Text(item.body).stageText(.body)
              .fixedSize(horizontal: false, vertical: true).lineSpacing(3)
          }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 20)
          StageRule()
        }
        Button(action: openLibrary) {
          VStack(spacing: 4) {
            rack
            HStack(spacing: 7) {
              Text("Song Library").stageText(.play)
              Image(systemName: "chevron.right").font(.stage(.control))
                .foregroundStyle(StageInk.amber)
            }
            Text("\(songs.count) songs available offline").stageText(.body)
              .foregroundStyle(StageInk.silver)
          }.multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity).padding(.top, 9).padding(.bottom, 30).contentShape(
            Rectangle())
        }.accessibilityLabel("Song Library").accessibilityValue(
          "\(songs.count) songs available offline")
        StageRule()
        entry("HOW TO PLAY", "Notes, chords, slides and Boost", "book.pages", help)
        Divider().overlay(.white.opacity(0.11))
        entry("SETTINGS", "Sound, fret height and timing", "slider.horizontal.3", settings)
      }.padding(.horizontal, StageMetrics.inset).padding(.bottom, 16)
    }.background(StageInk.deck)
  }
}

struct LocalScores: View {
  let songs: [Song]
  let active: Bool
  let choose: (LocalBest) -> Void
  let browse: () -> Void
  @State private var records: [LocalBest]?
  private func row(_ position: Int, _ record: LocalBest) -> some View {
    let pointText = record.score.formatted(.number.locale(Locale(identifier: "en_US")))
    let instrument = record.chart < 4 ? "Guitar" : "Bass"
    let difficulty = levels[record.chart % 4]
    return Button {
      choose(record)
    } label: {
      HStack(spacing: 10) {
        Text(String(position)).monospacedDigit().font(.stage(.secondaryControl))
          .foregroundStyle(position <= 3 ? StageInk.honey : StageInk.dim)
          .frame(width: 21)
        RecordSleeve(record.song).equatable().frame(width: 46, height: 46)
        VStack(alignment: .leading, spacing: 3) {
          Text(record.song.title).font(.stage(.control)).lineLimit(2).minimumScaleFactor(0.82)
          Text(record.song.artist).font(.stage(.detail)).foregroundStyle(
            Color(rgb: 0xBABBC5)
          )
          .lineLimit(1).minimumScaleFactor(0.8)
          Text(instrument + "  ·  " + difficulty).font(.stage(.badge))
            .foregroundStyle(Color(rgb: 0xB1B2BD))
        }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
        VStack(alignment: .trailing, spacing: 5) {
          Text(pointText).font(.stage(.heading)).monospacedDigit().foregroundStyle(StageInk.honey)
            .lineLimit(1).minimumScaleFactor(0.72)
          RatingStrip(count: record.stars).frame(width: 80, height: 17)
        }.frame(width: 88, alignment: .trailing)
      }.padding(.vertical, 13).padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 75)
        .background(StageCell()).contentShape(Rectangle())
    }.accessibilityLabel("\(position), \(record.song.title), \(record.song.artist)")
      .accessibilityValue("\(instrument), \(difficulty), \(pointText), \(record.stars) stars")
      .accessibilityIdentifier("record." + record.id)
      .accessibilityHidden(!active)
  }
  var body: some View {
    VStack(spacing: 0) {
      if let records {
        if records.isEmpty {
          Spacer(minLength: 10)
          ActionGlyph(glyph: .trophy, active: true, ring: false).frame(width: 110, height: 110)
          Text("Local high scores").font(.stage(.play))
          Text("Finish a song to record your first score.")
            .stageText(.body).foregroundStyle(Color(rgb: 0xC6C8CE))
            .multilineTextAlignment(.center).padding(.top, 8).padding(.horizontal, 26)
          Spacer(minLength: 16)
        } else {
          HStack(spacing: 10) {
            ActionGlyph(glyph: .trophy, active: true, ring: false).frame(width: 38, height: 38)
            Text("Local high scores").font(.stage(.title))
            Spacer()
            Text("\(records.count)/\(songs.count)").font(.stage(.secondaryControl)).foregroundStyle(
              StageInk.honey)
          }.padding(.vertical, 11).padding(.horizontal, 16)
            .background(StageInk.deck).accessibilityHidden(!active)
          StageRule()
          ScrollView {
            LazyVStack(spacing: 0) {
              ForEach(Array(records.enumerated()), id: \.element.id) { index, record in
                row(index + 1, record)
              }
            }
          }.scrollDisabled(!active).accessibilityHidden(!active)
        }
        if active {
          Button(action: browse) {
            HStack(spacing: 7) {
              ActionGlyph(glyph: .song, active: true, ring: false, iconLabel: "CHOOSE SONG")
                .frame(width: 35, height: 35)
              Text("CHOOSE SONG").font(.stage(.control))
            }.frame(maxWidth: .infinity).frame(height: 60)
              .background(StageDock(count: 1)).contentShape(Rectangle())
          }.accessibilityLabel("CHOOSE SONG")
        } else {
          StageDock(count: 1).frame(height: 60)
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .task { records = LocalBest.ranked(songs) }
  }
}
