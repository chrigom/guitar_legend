import SwiftUI

struct SongList: View {
  let songs: [Song], index: Int
  let choose: (Song) -> Void, back: () -> Void
  @Binding var query: String
  @Binding var favorites: String
  @Binding var onlyFav: Bool
  @Binding var sort: Int
  var requirement: Challenge? = nil
  let active: Bool
  @AppStorage("part") private var instrument = 0
  @AppStorage("level") private var level = 0
  @Environment(\.quietStage) private var quiet
  @FocusState private var editing: Bool
  private func open(_ song: Song) {
    // The list remains mounted to preserve its scroll offset. Explicitly
    // resign focus before covering it so the next screen gets full height.
    editing = false
    choose(song)
  }
  private let tabs = ["Song", "Artist", "Rank", "Intensity"]
  private let intensities = ["Simple", "Moderate", "Tough", "Ridiculous"]
  private func stars(_ s: Song) -> Int {
    let score = UserDefaults.standard.integer(forKey: s.id + String(index))
    return RoundState.rating(for: score, base: s.scores[index])
  }
  private func group(_ s: Song) -> String {
    switch sort {
    case 0, 1:
      let text = (sort == 0 ? s.title : s.artist).trimmingCharacters(in: .punctuationCharacters)
      return text.first?.isLetter == true ? String(text.prefix(1)).uppercased() : "#"
    case 2: return String(stars(s)) + " ★"
    default: return s.intensityLabel(index / 4)
    }
  }
  private var groups: [String: [Song]] {
    Dictionary(
      grouping: songs.sorted { a, b in
        if sort == 1 && a.artist != b.artist {
          return a.artist.localizedCaseInsensitiveCompare(b.artist) == .orderedAscending
        }
        return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
      }, by: group)
  }
  func order(_ a: String, _ b: String) -> Bool {
    switch sort {
    case 2: return a > b
    case 3: return (intensities.firstIndex(of: a) ?? 4) < (intensities.firstIndex(of: b) ?? 4)
    default: return a < b
    }
  }
  private func search(_ scale: CGFloat) -> some View {
    HStack(spacing: 7 * scale) {
      SongLookup(scale: scale, query: $query, focus: $editing)
      Button {
        onlyFav.toggle()
        editing = false
      } label: {
        Image(systemName: onlyFav ? "heart.fill" : "heart")
          .font(.stage(.control, scale: scale))
          .foregroundStyle(onlyFav ? StageInk.honey : StageInk.silver)
          .stageSquare(StageMetrics.searchHeight(scale))
          .background(SearchPlate(scale: scale, selected: onlyFav).padding(.horizontal, 4 * scale))
      }
      .accessibilityLabel("Favorites").accessibilityAddTraits(onlyFav ? .isSelected : [])
      .selectionFeedback(onlyFav)
    }.padding(.leading, 14 * scale).padding(.trailing, 10 * scale).frame(
      minHeight: StageMetrics.searchHeight(scale))
  }
  private func settings(_ scale: CGFloat) -> some View {
    HStack(spacing: 5 * scale) {
      Menu {
        if requirement == nil {
          Picker("Instrument", selection: $instrument) {
            Text("Guitar").tag(0)
            Text("Bass").tag(1)
          }
        }
        Picker("Difficulty", selection: Binding(get: { index % 4 }, set: { level = $0 })) {
          ForEach(levels.indices, id: \.self) { i in
            if requirement?.applies(to: i) ?? true { Text(levels[i]).tag(i) }
          }
        }
      } label: {
        HStack(spacing: 6 * scale) {
          Headstock(bass: index >= 4).fill(StageInk.amber)
            .frame(width: 12 * scale, height: 18 * scale)
          Text(index < 4 ? "Guitar" : "Bass")
          Circle().frame(width: 2.5 * scale, height: 2.5 * scale).foregroundStyle(StageInk.amber)
          Text(levels[index % 4])
          Image(systemName: "chevron.down").font(.stage(.badge, scale: scale))
            .foregroundStyle(StageInk.amber)
        }.font(.stage(.badge, scale: scale)).foregroundStyle(.white)
          .frame(maxHeight: .infinity).contentShape(Rectangle())
      }
      .menuStyle(.button).buttonStyle(.plain)
      .menuIndicator(.hidden)
      .accessibilityLabel("Chart selection").accessibilityValue(
        (index < 4 ? "Guitar" : "Bass") + ", " + levels[index % 4])
      Spacer(minLength: 0)
      Text(songs.count == 1 ? "1 song" : "\(songs.count) songs")
        .font(.stage(.caption, scale: scale))
        .foregroundStyle(StageInk.silver).monospacedDigit()
    }
    .padding(.horizontal, 16 * scale).frame(height: StageMetrics.chartHeight(scale))
  }

  private func sectionName(_ key: String, _ scale: CGFloat) -> some View {
    HStack(spacing: 8 * scale) {
      Text(key).font(.stage(.badge, scale: scale)).foregroundStyle(StageInk.honey)
        .accessibilityAddTraits(.isHeader).accessibilityIdentifier("section." + key)
        .accessibilityHidden(!active)
      LinearGradient(
        colors: [StageInk.amber.opacity(0.36), .clear], startPoint: .leading, endPoint: .trailing
      )
      .frame(height: 0.6)
    }.padding(.horizontal, 15 * scale).frame(height: 24 * scale)
      .background {
        LinearGradient(
          colors: [Color(rgb: 0x312118), Color(rgb: 0x19171C), Color(rgb: 0x121318)],
          startPoint: .leading, endPoint: .trailing)
      }
  }

  var body: some View {
    let sections = groups
    let keys = sections.keys.sorted(by: order)
    GeometryReader { geo in
      let scale = geo.size.width / 320
      VStack(spacing: 0) {
        VStack(spacing: 0) {
          if active {
            MetalHeader(
              title: "Choose Song",
              back: {
                editing = false
                query = ""
                onlyFav = false
                back()
              },
              shuffle: {
                if let s = songs.randomElement() { open(s) }
              },
              search: {
                editing.toggle()
                Sound.shared.play("UI_Check_Box")
              }, canShuffle: !songs.isEmpty
            )
            search(scale)
            settings(scale)
          } else {
            // Keep the viewport, but unmount the toolbar, field and menu.
            // They can retain their own accessibility nodes under Quickplay.
            HeaderPlate().frame(height: MetalHeader.height)
            Color.clear.songFieldHeight(scale)
            Color.clear.frame(height: StageMetrics.chartHeight(scale))
          }
        }.background(
          LinearGradient(
            colors: [StageInk.deck, Color(rgb: 0x16161A), StageInk.deck],
            startPoint: .top, endPoint: .bottom))
        if sections.isEmpty {
          EmptySongSearch(scale: scale, onlyFav: onlyFav, query: query)
        } else {
          ScrollViewReader { reader in
            ScrollView {
              LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                ForEach(keys, id: \.self) { key in
                  Section {
                    ForEach(sections[key] ?? []) { song in row(song, scale) }
                  } header: {
                    sectionName(key, scale).id("index-" + key)
                  }
                }
              }
            }
            .id(sort)
            .scrollDisabled(!active)
            .allowsHitTesting(active)
            .disabled(!active)
            .accessibilityIdentifier("Track list")
            .accessibilityHidden(!active)
            .scrollDismissesKeyboard(.immediately)
            .onChange(of: query) { _, _ in
              if let first = keys.first { reader.scrollTo("index-" + first, anchor: .top) }
            }
          }
        }
        if !editing {
          if active {
            SongTabs(titles: tabs, scale: scale, selection: $sort)
          } else {
            StageDock(count: tabs.count).frame(height: StageMetrics.songTabs * scale)
          }
        }
      }
    }.background(StageInk.deck.ignoresSafeArea()).buttonStyle(PressStyle())
  }

  private func row(_ song: Song, _ scale: CGFloat) -> some View {
    let key = "|" + song.id + "|"
    let marked = favorites.contains(key)
    let rank = stars(song)
    return Button {
      open(song)
    } label: {
      HStack(spacing: 10 * scale) {
        RecordSleeve(song).equatable().frame(width: 43 * scale, height: 43 * scale)
          .overlay(alignment: .bottomTrailing) {
            if marked {
              Image(systemName: "heart.fill")
                .font(.stage(.caption, scale: scale))
                .foregroundStyle(StageInk.honey)
                .frame(width: 17 * scale, height: 17 * scale)
                .background(StageInk.deck, in: Circle())
                .offset(x: 2.5 * scale, y: 2.5 * scale)
            }
          }
        VStack(alignment: .leading, spacing: 4 * scale) {
          HStack(alignment: .firstTextBaseline, spacing: 6 * scale) {
            Text(song.title).font(.stage(.control, scale: scale)).lineLimit(2)
              .minimumScaleFactor(0.83).multilineTextAlignment(.leading)
              .frame(maxWidth: .infinity, alignment: .leading)
            Text(song.durationText)
              .font(.stage(.caption, scale: scale))
              .monospacedDigit().foregroundStyle(Color(rgb: 0xA6A9B4)).fixedSize()
          }
          HStack(spacing: 5 * scale) {
            Text(song.artist).font(.stage(.caption, scale: scale))
              .foregroundStyle(Color(rgb: 0xB1B3BE)).lineLimit(2).minimumScaleFactor(0.9)
              .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            if rank > 0 { RatingStrip(count: rank).frame(width: 72 * scale, height: 15 * scale) }
          }
        }
      }.padding(.horizontal, 14 * scale).padding(.vertical, 9 * scale)
        .frame(maxWidth: .infinity, minHeight: 63 * scale, alignment: .leading)
        .background(StageCell()).contentShape(Rectangle())
    }
    .accessibilityLabel(song.title + ", " + song.artist)
    .accessibilityValue("\(song.durationText), \(rank) of 5 stars" + (marked ? ", favorite" : ""))
    .contextMenu {
      Button(
        marked ? "Remove favorite" : "Add favorite",
        systemImage: marked ? "heart.slash" : "heart"
      ) {
        favorites =
          marked ? favorites.replacingOccurrences(of: key, with: "|") : favorites + song.id + "|"
      }
    }
    // A row with its own context menu can remain exposed to VoiceOver
    // when the scroll view is retained under the song configuration.
    .accessibilityHidden(!active)
  }
}

/// Both song and challenge directories share the same 3- and 4-way switch.
struct SongTabs: View {
  let titles: [String]
  let scale: CGFloat
  @Binding var selection: Int
  private static let symbols: [String: StageGlyph] = [
    "Song": .song, "Artist": .headphones, "Rank": .star, "Intensity": .intensity,
    "Name": .name, "Progress": .stats, "Type": .category, "Instrument": .instrument,
  ]
  var body: some View {
    HStack(spacing: 0) {
      ForEach(titles.indices, id: \.self) { i in
        let tab = titles[i]
        let lit = selection == i
        Button {
          selection = i
          Sound.shared.play("UI_Check_Box")
        } label: {
          VStack(spacing: 0) {
            ActionGlyph(glyph: Self.symbols[tab] ?? .category, active: lit, ring: false, iconLabel: tab)
              .frame(width: 36 * scale, height: 36 * scale)
            Text(tab.uppercased()).font(.stage(.tab, scale: scale)).lineLimit(1)
              .minimumScaleFactor(0.82).foregroundStyle(lit ? StageInk.honey : StageInk.silver)
          }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(alignment: .top) {
              if lit {
                LinearGradient(
                  colors: [StageInk.amber.opacity(0.13), .clear],
                  startPoint: .top, endPoint: .bottom
                )
                .overlay(alignment: .top) { StageInk.amber.frame(height: 1.55 * scale) }
              }
            }.contentShape(Rectangle())
        }.accessibilityLabel(tab).accessibilityAddTraits(lit ? .isSelected : [])
      }
    }.frame(height: StageMetrics.songTabs * scale).background(StageDock(count: titles.count))
  }
}
