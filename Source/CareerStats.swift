import ImageIO
import SwiftUI

// The same keys are used in saved totals, player transfers and round results.
// Translate them only at the point where they become labels.
struct StageStatLine: View {
  let name: String
  let value: String

  private var title: String {
    switch name {
    case "Tap Gems": "Tap Notes"
    case "Strum Gems": "Strum Notes"
    case "Accent Gems": "Accent Notes"
    case "Whammies": "String Bends"
    case "Star Power uses": "Boost Uses"
    default: name
    }
  }

  var body: some View {
    let number = Text(value).monospacedDigit().foregroundStyle(StageInk.amber)
    ViewThatFits(in: .horizontal) {
      HStack(spacing: StageMetrics.gap) {
        Text(title).fixedSize()
        Spacer(minLength: 0)
        number.fixedSize()
      }
      VStack(alignment: .leading, spacing: 4) {
        Text(title)
        number
      }.fixedSize(horizontal: false, vertical: true)
    }
    .stageText(.control)
    .padding(.horizontal, StageMetrics.inset).padding(.vertical, 10)
    .frame(maxWidth: .infinity, minHeight: 49, alignment: .leading)
    .background(StageCell())
  }
}

enum StatsPage: Equatable {
  case index, songs
  case track(String)
  case guitar, bass, general
  var title: String {
    switch self {
    case .index: return "Career Stats"
    case .songs, .track: return "Song Stats"
    case .guitar: return "Guitar Stats"
    case .bass: return "Bass Stats"
    case .general: return "General Stats"
    }
  }
  var parent: StatsPage {
    if case .track = self { return .songs }
    return .index
  }
  var trackID: String? {
    if case .track(let id) = self { return id }
    return nil
  }
}

struct CareerStats: View {
  @Binding var page: StatsPage
  let scale: CGFloat
  @Environment(\.quietStage) var reduceMotion
  @State private var records = [CareerProgress.load(0), CareerProgress.load(1)]
  @State private var byArtist = false
  @State private var query = ""
  @FocusState private var editing: Bool
  @State private var best = [String: LocalBest]()
  @State private var part = 0
  @State private var photo: CGImage?
  private let library = LocalMusic.songs

  var body: some View {
    ZStack {
      ConsoleBackdrop()
      switch page {
      case .index: Screen320 { _ in categories }
      case .songs, .track:
        songList.coveredByMenu(page.trackID != nil)
        if let id = page.trackID, let song = library.first(where: { $0.id == id }) {
          details(song).transition(
            reduceMotion ? .opacity : .move(edge: .trailing))
        }
      case .guitar: instrument(0)
      case .bass: instrument(1)
      case .general: general
      }
    }.animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: page)
      .task {
        guard let url = try? PhotoBooth.url(), FileManager.default.fileExists(atPath: url.path),
          let source = CGImageSourceCreateWithURL(url as CFURL, nil)
        else { return }
        photo = CGImageSourceCreateThumbnailAtIndex(
          source, 0,
          [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 560,
          ] as CFDictionary)
      }
  }
  private func push(_ target: StatsPage) {
    Sound.shared.play("UI_Check_Box")
    page = target
  }
  private var categories: some View {
    GeometryReader { geo in
      let extra = max(0, geo.size.height - 436)
      let y = 103 + extra * 0.52
      ZStack(alignment: .topLeading) {
        StageRule().placed(0, 42, 320, 1)
        Text("\(records[0].plays+records[1].plays) Songs Completed")
          .font(.stage(.control)).padding(.horizontal, 10)
          .placed(12, 13, 296, 22)
        if let photo {
          Image(decorative: photo, scale: 2).resizable().scaledToFit()
            .placed(76, 46, 168, max(42, y - 52))
        } else {
          HStack(spacing: 18) {
            ForEach(0..<2, id: \.self) { i in
              let rank = CareerCatalog.shared.rank(i, records[i].sp)
              HStack(spacing: 5) {
                TuningIcon(bass: i == 1, lit: true).frame(width: 36, height: 43)
                Text("Rank \(rank.number)").foregroundStyle(gold).font(.stage(.secondaryControl))
              }
            }
          }.placed(8, 45, 304, max(42, y - 54))
        }
        StageRule().placed(0, y - 1, 320, 1)
        VStack(spacing: 0) {
          ForEach([StatsPage.songs, .guitar, .bass, .general], id: \.title) { item in
            Button(item.title) { push(item) }.buttonStyle(CategoryStyle(item: item))
          }
        }.placed(0, y, 320, 188)
        StageRule().placed(0, y + 188, 320, 1)
      }
    }.clipped()
  }

  private struct CategoryStyle: ButtonStyle {
    let item: StatsPage
    func makeBody(configuration: Configuration) -> some View {
      HStack(spacing: 14) {
        Group {
          if item == .guitar || item == .bass {
            TuningIcon(bass: item == .bass, lit: configuration.isPressed)
          } else {
            ActionGlyph(
              glyph: item == .songs ? .song : .stats, active: configuration.isPressed, ring: false)
          }
        }.frame(width: 34, height: 34)
        configuration.label.font(.stage(.heading))
          .foregroundStyle(configuration.isPressed ? StageInk.honey : .white)
        Spacer()
        Image(systemName: "chevron.right").foregroundStyle(StageInk.amber).font(
          .stage(.badge))
      }.padding(.horizontal, 16).frame(width: 320, height: 47)
        .background(StageCell(highlighted: configuration.isPressed)).contentShape(Rectangle())
    }
  }
  private func formatted(_ n: Int) -> String {
    n.formatted(.number.locale(Locale(identifier: "en_US")))
  }
  private func line(_ label: String, _ value: String) -> some View {
    StageStatLine(name: label, value: value)
  }
  private func count(_ label: String, _ n: Int?) -> some View {
    line(label, n.map(formatted) ?? "—")
  }
  private func section(_ title: String) -> some View {
    StageSection(title: title)
  }
  private func instrument(_ i: Int) -> some View {
    let record = records[i]
    let rank = CareerCatalog.shared.rank(i, record.sp)
    return VStack(spacing: 0) {
      HStack(spacing: 8) {
        TuningIcon(bass: i == 1, lit: true).frame(width: 36, height: 53)
        VStack(alignment: .leading, spacing: 4) {
          Text(rank.title.uppercased()).font(.stage(.control)).fixedSize(horizontal: false, vertical: true)
          Text("RANK \(rank.number)     \(formatted(record.sp)) SP").font(.stage(.secondaryControl))
            .foregroundStyle(gold)
        }
        Spacer(minLength: 0)
      }.padding(.horizontal, StageMetrics.inset).padding(.vertical, 7)
        .frame(minHeight: 68).background(StageDock(count: 1))
      ScrollView {
        LazyVStack(spacing: 0) {
          count(i == 0 ? "Total Songs Played" : "Total Bass Play Count", record.plays)
          count("Unique Songs Played", record.songs.count)
          count("High Score Total", record.songs.values.reduce(0) { $0 + $1.score })
          count("Stars Earned", record.songs.values.reduce(0) { $0 + $1.stars })
          count("Challenges Completed", record.completed.count)
          count("Notes Played", record.hits)
          count("Slide Notes Played", record.slides)
          count("Strum Notes Played", record.strums)
          count("Accent Notes Played", record.accents)
          count("Held Notes Bent", record.whammies)
          count("Boost Uses", record.activations)
          if let d = record.details {
            if d.sessions < record.plays { section("Last \(d.sessions) performances") }
            count("Tap Notes Played", d.taps)
            count("Tap Chords Played", d.chords)
            count("Hold Notes Held", d.holds)
            count("Missed Notes", d.misses)
            count("Total Score", d.score)
          }
          ForEach(0..<4, id: \.self) { level in
            let summary = record.levelSummary(level, part: i)
            section(levels[level].uppercased())
            count("Times Played", summary.plays)
            line("Avg. Star Rating", summary.averageStars.map { String(format: "%.2f", $0) } ?? "—")
          }
        }
      }
    }
  }
  private var general: some View {
    let keys = [
      "Songs completed", "Notes hit", "Best streak", "Total score", "Tap Gems", "Tap Chords",
      "Strum Gems", "Slide Notes", "Accent Gems", "Holds", "Whammies", "Missed notes", "Wrong taps",
      "Star Power uses",
    ]
    let totals = UserDefaults.standard
    let hits = totals.integer(forKey: "Notes hit")
    let notes = hits + totals.integer(forKey: "Missed notes")
    return ScrollView {
      LazyVStack(spacing: 0) {
        count("Installed Songs", library.count)
        count("Challenges Completed", records[0].completed.count + records[1].completed.count)
        line("% of All Notes Hit", notes == 0 ? "—" : "\(100*hits/notes)%")
        ForEach(keys, id: \.self) { name in count(name, totals.integer(forKey: name)) }
      }
    }
  }
  private var songList: some View {
    let lookup = SongSearch(query)
    let sorted = library.filter { lookup.matches($0) }.sorted { a, b in
      if byArtist && a.artist != b.artist {
        return a.artist.localizedCaseInsensitiveCompare(b.artist) == .orderedAscending
      }
      return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
    }
    return VStack(spacing: 0) {
      if page.trackID == nil {
        SongLookup(scale: scale, query: $query, focus: $editing).padding(.horizontal, 14 * scale)
      } else {
        Color.clear.songFieldHeight(scale)
      }
      if sorted.isEmpty {
        EmptySongSearch(scale: scale, query: query)
      } else {
        ScrollViewReader { reader in
          ScrollView {
            LazyVStack(spacing: 0) {
              ForEach(sorted) { song in
                Button {
                  editing = false
                  part = 0
                  push(.track(song.id))
                } label: {
                  SongIndexLine(song: song, scale: scale) {
                    if let top = best[song.id] {
                      VStack(alignment: .trailing, spacing: 4 * scale) {
                        Text(formatted(top.score)).font(.stage(.secondaryControl, scale: scale)).monospacedDigit()
                          .foregroundStyle(StageInk.honey).minimumScaleFactor(0.7).lineLimit(1)
                        RatingStrip(count: top.stars).frame(width: 68 * scale, height: 14 * scale)
                      }.frame(width: 78 * scale, alignment: .trailing)
                    } else {
                      Image(systemName: "chevron.right").font(
                        .stage(.badge, scale: scale)
                      )
                      .foregroundStyle(StageInk.dim)
                    }
                  }
                }.accessibilityLabel("Stats for " + song.title)
                  .accessibilityValue(song.artist)
                  .id(song.id)
              }
            }
          }.scrollDismissesKeyboard(.immediately)
            .onChange(of: sorted.first?.id) { _, first in
              if let first { reader.scrollTo(first, anchor: .top) }
            }
        }
      }
      if page.trackID != nil {
        Color.clear.frame(height: StageMetrics.songTabs * scale)
      } else if !editing {
        SongTabs(
          titles: ["Song", "Artist"], scale: scale,
          selection: Binding(get: { byArtist ? 1 : 0 }, set: { byArtist = $0 == 1 }))
      }
    }.background(StageInk.deck)
      .task {
        best = Dictionary(uniqueKeysWithValues: LocalBest.ranked(library).map { ($0.id, $0) })
      }
  }
  private func details(_ song: Song) -> some View {
    VStack(spacing: 0) {
      TrackHeader(song: song, cover: 62).frame(minHeight: 78)
        .padding(.vertical, 4)
        .background(ConsoleBackdrop(tone: RecordPrint(song).shade))
      HStack(spacing: 7) {
        ForEach(0..<2, id: \.self) { i in
          let label = i == 0 ? "Guitar" : "Bass"
          Button {
            part = i
            Sound.shared.play("UI_Check_Box")
          } label: {
            HStack(spacing: 8) {
              TuningIcon(bass: i == 1, lit: part == i, iconLabel: label).frame(width: 21, height: 29)
              Text(label).font(.stage(.secondaryControl))
            }.frame(maxWidth: .infinity).frame(height: 44)
              .foregroundStyle(part == i ? StageInk.honey : StageInk.silver)
              .background(SelectionPlate(lit: part == i, radius: 11)).contentShape(Rectangle())
          }.accessibilityLabel(label).accessibilityAddTraits(part == i ? .isSelected : [])
        }
      }.padding(.horizontal, 14).padding(.vertical, 9)
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(0..<4, id: \.self) { level in
            let index = part * 4 + level
            let key = song.id + String(index)
            let score = records[part].charts[key]
            let high = max(score?.score ?? 0, UserDefaults.standard.integer(forKey: key))
            section(levels[level].uppercased())
            count("High Score", high)
            line("Best Accuracy", score.map { "\($0.accuracy)%" } ?? "—")
            count("Best Streak", score?.streak)
            let stars = max(
              score?.stars ?? 0, RoundState.rating(for: high, base: song.scores[index]))
            line("Stars", "\(stars) / 5")
            count("Times Played", score == nil && high == 0 ? 0 : score?.plays)
          }
        }
      }.id(part)
    }
  }
}
