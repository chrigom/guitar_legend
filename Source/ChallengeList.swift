import SwiftUI

struct ChallengeSongs: View {
  let directory: ChallengeDirectory
  let scale: CGFloat
  let active: Bool
  let open: (Song) -> Void
  @State private var sort = 0
  @State private var query = ""
  @FocusState private var editing: Bool

  private var sections: [String: [Song]] {
    let lookup = SongSearch(query)
    let songs = directory.songs.values.filter { lookup.matches($0) }.sorted { a, b in
      if sort == 1 && a.artist != b.artist {
        return a.artist.localizedCaseInsensitiveCompare(b.artist) == .orderedAscending
      }
      return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
    }
    return Dictionary(grouping: songs) { song in
      if sort == 2 { return String(directory.bySong[song.id]?.done ?? 0) }
      let name = (sort == 0 ? song.title : song.artist).trimmingCharacters(
        in: .punctuationCharacters)
      return name.first?.isLetter == true ? String(name.prefix(1)).uppercased() : "#"
    }
  }

  var body: some View {
    let groups = sections
    let order = groups.keys.sorted { a, b in sort == 2 ? (Int(a) ?? 0) > (Int(b) ?? 0) : a < b }
    VStack(spacing: 0) {
      ChallengeProgress(tally: directory.tracks, scale: scale)
      if active {
        SongLookup(scale: scale, query: $query, focus: $editing).padding(.horizontal, 14 * scale)
      } else {
        Color.clear.songFieldHeight(scale)
      }
      if groups.isEmpty {
        EmptySongSearch(scale: scale, query: query)
      } else {
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(order, id: \.self) { key in
              StageSection(title: key, scale: scale, leading: true)
              ForEach(groups[key] ?? []) { song in
                row(song, directory.bySong[song.id] ?? .init())
              }
            }
          }
        }.id(sort).scrollDismissesKeyboard(.immediately)
      }
      if editing {
        EmptyView()
      } else if active {
        SongTabs(titles: ["Song", "Artist", "Progress"], scale: scale, selection: $sort)
      } else {
        Color.clear.frame(height: StageMetrics.songTabs * scale)
      }
    }
  }

  private func row(_ song: Song, _ tally: ChallengeDirectory.Tally) -> some View {
    Button {
      editing = false
      open(song)
    } label: {
      SongIndexLine(song: song, scale: scale) {
        VStack(alignment: .trailing, spacing: 6 * scale) {
          Text(verbatim: "\(tally.done)/\(tally.total)").font(.stage(.badge, scale: scale))
            .monospacedDigit()
            .foregroundStyle(StageInk.honey)
          MedalProgress(tally: tally).frame(width: 60 * scale, height: 8 * scale)
        }
      }
    }.accessibilityLabel("Challenges for " + song.title)
      .accessibilityValue("\(tally.done) of \(tally.total)")
  }
}

private struct ChallengeMedals: View {
  let group: GoalGroup
  let scale: CGFloat
  var body: some View {
    HStack(spacing: -4 * scale) {
      ForEach(group.stages) { stage in
        if stage.tier >= 0 {
          MedalIcon(tier: stage.tier, lit: stage.tier < group.done).frame(
            width: 32 * scale, height: 32 * scale)
        }
      }
    }.accessibilityHidden(true)
  }
}

/// The list and the detail header share a title, an achievement symbol and
/// the same medals. A pending goal has a category icon instead of an empty ring.
struct ChallengeSummary: View {
  let group: GoalGroup
  let scale: CGFloat
  var detailed = false

  private var symbol: StageGlyph {
    if group.complete { return .check }
    switch group.current.requirements.first?.kind {
    case .StarsAchieved, .HighScoreStarsAchieved: return .star
    case .PercentageNotesHit: return .stats
    case .NoteStreak, .Multiplier: return .intensity
    case .StarPowerActivationCounter, .StarPowerEarned, .totalStarPowerActivationCounter: return .rank
    case .PointCounter, .HighScoreTotalAchieved: return .trophy
    case .UniqueSongsCompleted, .SongCompletedCount: return .song
    default: return .instrument
    }
  }
  var body: some View {
    let side = (detailed ? 56 : 42) * scale
    HStack(spacing: 10 * scale) {
      ActionGlyph(glyph: symbol, active: group.complete)
        .stageSquare(side)
      VStack(alignment: .leading, spacing: 2 * scale) {
        Text(group.name).font(.stage(detailed ? .title : .control, scale: scale))
          .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 4 * scale) {
          Text(group.current.sectionTitle).font(.stage(.detail, scale: scale))
            .foregroundStyle(StageInk.silver).fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 0)
          ChallengeMedals(group: group, scale: scale * (detailed ? 1 : 0.88))
        }
      }
    }
    .padding(.horizontal, 14 * scale).padding(.vertical, (detailed ? 12 : 7) * scale)
    .frame(maxWidth: .infinity, minHeight: (detailed ? 87 : 58) * scale)
    .background(StageCell()).contentShape(Rectangle())
  }
}

struct ChallengeGoals: View {
  let directory: ChallengeDirectory
  let track: Song?
  let part: Int?
  let scale: CGFloat
  let active: Bool
  let open: (GoalGroup) -> Void
  let play: () -> Void
  @State private var sort = 0
  private var groups: [GoalGroup] {
    let source = track.map { directory.songGoals[$0.id] ?? [] } ?? directory.general[part ?? 0]
    return source.sorted { a, b in
      switch sort {
      case 1:
        let ratio = a.done * b.stages.count - b.done * a.stages.count
        if ratio != 0 { return ratio > 0 }
      case 2 where a.current.sectionTitle != b.current.sectionTitle:
        return a.current.sectionTitle < b.current.sectionTitle
      case 3 where a.current.instrument != b.current.instrument:
        return a.current.instrument < b.current.instrument
      default: break
      }
      return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
    }
  }

  var body: some View {
    let tally = track.flatMap { directory.bySong[$0.id] } ?? directory.instruments[part ?? 0]
    let title = track?.title ?? (part == 0 ? "GUITAR" : "BASS")
    let tabs = ["Name", "Progress", "Type"] + (track == nil ? [] : ["Instrument"])
    VStack(spacing: 0) {
      ChallengeProgress(tally: tally, scale: scale, title: title)
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(groups) { group in row(group) }
        }
      }.id(sort)
      if !active {
        // Keep exactly the same scroll viewport. The buttons themselves
        // must leave the accessibility tree while the detail page is open.
        Color.clear.frame(height: (track == nil ? 57 : 104) * scale)
      } else {
        if track != nil {
          Button("PLAY", action: play)
            .buttonStyle(StartButtonStyle(type: .control, scale: scale, diameter: 40 * scale, iconLabel: "Play"))
            .accessibilityLabel("PLAY")
            .frame(height: 47 * scale).background(StageDock(count: 1))
        }
        SongTabs(titles: tabs, scale: scale, selection: $sort)
      }
    }
  }

  private func row(_ group: GoalGroup) -> some View {
    Button {
      open(group)
    } label: {
      ChallengeSummary(group: group, scale: scale)
    }.accessibilityLabel("Details for " + group.name)
      .accessibilityValue("\(group.done) of \(group.stages.count)")
  }
}
