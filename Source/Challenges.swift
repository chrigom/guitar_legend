import SwiftUI

struct Challenges: View {
  let songs: [Song]
  let level: Int
  @Binding var preview: SongPreview?
  let active: Bool
  let back: () -> Void
  let choose: (Song, Challenge?) -> Void

  @State private var directory: ChallengeDirectory?
  @State private var showSongs = false
  @State private var track: Song?
  @State private var listPart: Int?
  @State private var detail: GoalGroup?
  @State private var detailPage = 0
  @State private var picking: Challenge?
  @State private var answer: ChallengeSuggestion?
  @State private var lastSuggestion: String?
  @Environment(\.quietStage) private var reduced

  private var push: AnyTransition { reduced ? .opacity : .move(edge: .trailing) }
  private var viewingList: Bool { listPart != nil || track != nil }
  private var heading: String {
    if detail != nil { return "Challenge Details" }
    return answer == nil ? String(localized: "Challenges") : String(localized: "Suggested challenge")
  }

  var body: some View {
    GeometryReader { geo in
      let scale = geo.size.width / 320
      if let directory {
        ZStack {
          VStack(spacing: 0) {
            if active && picking == nil {
              MetalHeader(title: heading, back: goBack)
            } else {
              Color.clear.frame(height: MetalHeader.height)
            }
            ZStack {
              if !showSongs && listPart == nil && detail == nil {
                ChallengeHub(
                  directory: directory, answer: answer,
                  ask: { ask(directory) }, accept: { open(answer?.group) }, cancel: goBack,
                  songs: {
                    Sound.shared.play("UI_Check_Box")
                    showSongs = true
                  },
                  instrument: { n in
                    Sound.shared.play("UI_Check_Box")
                    listPart = n
                  }
                )
              }
              if showSongs {
                ChallengeSongs(directory: directory, scale: scale, active: active && !viewingList) {
                  song in
                  Sound.shared.play("UI_Check_Box")
                  track = song
                }.coveredByMenu(viewingList || detail != nil).transition(push)
              }
              if viewingList {
                ChallengeGoals(
                  directory: directory, track: track, part: listPart, scale: scale,
                  active: active && detail == nil,
                  open: open, play: { if let track { choose(track, nil) } }
                )
                .coveredByMenu(detail != nil).transition(push)
              }
              if let detail, active, picking == nil {
                ChallengeDetail(
                  group: detail, directory: directory, scale: scale, page: $detailPage,
                  play: { goal in
                    Sound.shared.play("UI_Check_Box")
                    if let id = goal.song, let song = directory.songs[id] {
                      choose(song, goal)
                    } else {
                      picking = goal
                    }
                  }
                ).transition(push)
              }
            }.clipped()
          }.coveredByMenu(picking != nil)
          if let picking {
            ChallengeSongPicker(
              songs: songs, goal: picking, level: level, active: active,
              choose: { choose($0, picking) },
              back: goBack
            )
            .transition(push)
          }
        }
        .background(StageInk.deck.ignoresSafeArea())
        .animation(reduced ? nil : .easeOut(duration: 0.21), value: track?.id)
        .animation(reduced ? nil : .easeOut(duration: 0.21), value: listPart)
        .animation(reduced ? nil : .easeOut(duration: 0.21), value: showSongs)
        .animation(reduced ? nil : .easeOut(duration: 0.21), value: detail?.id)
        .animation(reduced ? nil : .easeOut(duration: 0.21), value: picking?.id)
        .onChange(of: detail?.current.song ?? track?.id) { _, id in
          preview = id.flatMap { directory.songs[$0]?.preview }
        }
      }
    }.menuBack(enabled: active, goBack)
      .onAppear {
        if directory == nil {
          directory = ChallengeDirectory(
            songs: songs, profiles: [CareerProgress.load(0), .load(1)])
        }
      }
  }

  private func ask(_ directory: ChallengeDirectory) {
    var random = SystemRandomNumberGenerator()
    let next = ChallengeSuggestion.draw(directory, avoiding: lastSuggestion, using: &random)
    Sound.shared.play("UI_Check_Box")
    answer = next
    lastSuggestion = next.group?.id
  }
  private func open(_ group: GoalGroup?) {
    guard let group else { return }
    Sound.shared.play("UI_Check_Box")
    detailPage = 0
    detail = group
  }
  private func goBack() {
    if picking != nil {
      picking = nil
    } else if detail != nil {
      detail = nil
    } else if answer != nil {
      Sound.shared.play("UI_Back_01")
      answer = nil
      return
    } else if track != nil {
      track = nil
    } else if listPart != nil {
      listPart = nil
    } else if showSongs {
      showSongs = false
    } else {
      back()
      return
    }
    Sound.shared.play("UI_Back_01")
  }
}

private struct ChallengeSongPicker: View {
  let songs: [Song], goal: Challenge, level: Int
  let active: Bool
  let choose: (Song) -> Void, back: () -> Void
  @State private var query = ""
  @AppStorage("fav") private var favorites = "|"
  @State private var onlyFav = false
  @State private var sort = 0
  var body: some View {
    let search = SongSearch(query)
    let filtered = songs.filter { s in
      (!onlyFav || favorites.contains("|" + s.id + "|")) && search.matches(s)
    }
    SongList(
      songs: filtered, index: goal.instrument * 4 + goal.preferredLevel(level),
      choose: choose, back: back, query: $query, favorites: $favorites, onlyFav: $onlyFav,
      sort: $sort, requirement: goal, active: active)
  }
}

struct ChallengeRow: View {
  let goal: Challenge
  let earned: Bool
  let value: Int
  var itemNames: String {
    let items = Closet.shared.items.filter {
      goal.assets.contains($0.key) && $0.gender == Band.shared.gender
    }
    return items.map(\.title).joined(separator: " • ")
  }
  var body: some View {
    let main = goal.requirements[0]
    HStack(spacing: 6) {
      MedalIcon(tier: goal.tier, lit: earned).frame(width: 39, height: 39)
      VStack(alignment: .leading, spacing: 3) {
        HStack {
          StageFittedText(title: goal.title, role: .control)
          Spacer(minLength: 4)
          Text("\(goal.sp) SP").foregroundStyle(gold).font(.stage(.badge)).fixedSize()
        }
        Text(goal.playInstruction).font(.stage(.detail)).fixedSize(
          horizontal: false, vertical: true)
        HStack {
          if earned {
            Text(itemNames.isEmpty ? "Completed" : itemNames).lineLimit(2).foregroundStyle(gold)
          }
          Spacer()
          if !earned && goal.requirements.count == 1 {
            Text(main.progressText(value))
          }
        }.font(.stage(.badge)).foregroundStyle(StageInk.silver)
      }
    }.padding(.leading, 11).padding(.trailing, 10).padding(.vertical, 8).frame(minHeight: 77)
      .background(StageCell()).contentShape(Rectangle())
  }
}
