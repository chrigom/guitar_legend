import ImageIO
import SwiftUI
import simd

private enum Room: String {
  case lobby = "Backstage"
  case dressing = "Dressing Room"
  case photo = "Photo Booth"
  case career = "Career Stats"
  case credits = "Credits"
}

struct Backstage: View {
  let back: () -> Void
  let guide: () -> Void
  let settings: () -> Void
  @State private var room = Room.lobby
  @State private var stats = StatsPage.index
  private let band = Band.shared
  @Environment(\.quietStage) var reduceMotion
  @Environment(\.scenePhase) var phase
  @State private var epoch = Date()
  var body: some View {
    VStack(spacing: 0) {
      MetalHeader(
        title: room == .career ? stats.title : room.rawValue, back: goBack,
        shuffle: room == .dressing ? { randomize() } : nil)
      if room == .career {
        GeometryReader { geo in
          CareerStats(page: $stats, scale: geo.size.width / 320)
        }
      } else {
        Screen320 { h in
          switch room {
          case .lobby: lobby(height: h)
          case .dressing: DressingRoom()
          case .photo: PhotoBooth()
          case .career: EmptyView()
          case .credits: Credits()
          }
        }
      }
    }.background(StageInk.deck.ignoresSafeArea())
      .menuBack(goBack)
      .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: room)
  }
  private func goBack() {
    if room == .career, stats != .index {
      Sound.shared.play("UI_Back_01")
      stats = stats.parent
    } else if room == .lobby {
      back()
    } else {
      open(.lobby)
    }
  }
  private func open(_ item: Room) {
    Sound.shared.play(item == .lobby ? "UI_Back_01" : "UI_Check_Box")
    room = item
  }
  private func randomize() {
    var look = Costume()
    for slot in Closet.shared.categories.keys {
      if let piece = Closet.shared.options(slot, gender: band.gender).randomElement() {
        look.selected[slot] = piece.id
      }
    }
    for channel in [1, 3, 5, 7, 22, 24] { look.swatches[channel] = Int.random(in: 0...31) }
    band.current = look
    Sound.shared.play("AvatarEd_GenFoley_Select")
  }
  private func lobby(height h: CGFloat) -> some View {
    ZStack(alignment: .topLeading) {
      TimelineView(.animation(minimumInterval: 1.0 / 30, paused: phase != .active || reduceMotion))
      { tick in
        let t = reduceMotion ? 0 : max(0, tick.date.timeIntervalSince(epoch))
        let camera = ArtistCamera(
          center: SIMD3(0.44, 0, 1.04), zoom: min(188, Float(h - 72) / 2.07), pitch: -0.07,
          distance: 2.32, seconds: Float(t))
        let action = Performance(
          main: PoseSample(clip: band.gender + "_avatar_homeidle", seconds: t))
        LiveConcert(frame: ConcertFrame(style: band.style(), camera: camera, action: action))
      }.placed(0, 0, 320, h)
      Button {
        open(.dressing)
      } label: {
        Color.clear.contentShape(Rectangle())
      }
      .buttonStyle(.plain).placed(0, 0, 124, h - 72).accessibilityLabel("Edit guitarist")
      let menuHeight = StageMetrics.controlHeight * 5
      let y = max(16, (h - 67 - menuHeight) / 2)
      let outline = RoundedRectangle(cornerRadius: 18, style: .continuous)
      VStack(spacing: 0) {
        menu("DRESSING ROOM", "tshirt") { open(.dressing) }
        menu("PHOTO BOOTH", "camera") { open(.photo) }
        menu("CAREER STATS", "chart.bar") { open(.career) }
        menu("HELP", "questionmark.circle", guide)
        menu("CREDITS", "person.2") { open(.credits) }
      }.clipShape(outline)
        .stageGlass(outline, interactive: false)
        .placed(124, y, 184, menuHeight)
      StageDock(count: 1).placed(0, h - 67, 320, 67)
      HStack(spacing: 8) {
        Text(band.gender == "female" ? "FEMALE" : "MALE").font(.stage(.secondaryControl))
          .foregroundStyle(gold)
        Spacer()
        Button(action: settings) {
          HStack(spacing: 7) {
            Image(systemName: "slider.horizontal.3").foregroundStyle(gold)
            Text("SETTINGS")
          }.font(.stage(.secondaryControl)).frame(height: StageMetrics.minimumTarget).contentShape(Rectangle())
        }.accessibilityLabel("SETTINGS")
      }.placed(15, h - 56, 290, 44)
    }.clipped().frame(width: 320, height: h)
  }
  private func menu(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View
  {
    Button(title, action: action)
      .buttonStyle(BackstageButton(symbol: symbol, title: title))
      .accessibilityLabel(title)
  }
}

private struct BackstageButton: ButtonStyle {
  let symbol: String
  let title: String
  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: 8) {
      Image(systemName: symbol).font(.stage(.control))
        .frame(width: 22).foregroundStyle(StageInk.amber).accessibilityLabel(title)
      configuration.label.font(.stage(.secondaryControl))
        .foregroundStyle(configuration.isPressed ? StageInk.honey : .white)
        .lineLimit(1).minimumScaleFactor(0.78)
      Spacer(minLength: 0)
    }.padding(.horizontal, 12).frame(width: 184, height: StageMetrics.controlHeight)
      .background(configuration.isPressed ? StageInk.amber.opacity(0.2) : .clear)
      .overlay(alignment: .bottom) {
        Color.white.opacity(0.13).frame(height: 0.65).padding(.horizontal, 12)
      }.contentShape(Rectangle())
  }
}

private struct Credits: View {
  struct Entry: Decodable {
    let name, role, category: String
    let type: Int
  }
  static let entries: [Entry] = {
    guard let data = try? ConcertText.read("Credits") else { return [] }
    return (try? PropertyListDecoder().decode([Entry].self, from: data)) ?? []
  }()
  var body: some View {
    ScrollView {
      LazyVStack(spacing: 7) {
        WordmarkView().frame(width: 180, height: 132)
        Text("Original game credits").font(.stage(.heading)).foregroundStyle(StageInk.honey)
        Text(
          "Music and artwork belong to their respective owners. Credits and license notices refer to the original release."
        )
        .font(.stage(.secondaryControl)).foregroundStyle(StageInk.silver).padding(.bottom, 10)
        StageRule().frame(height: 1)
        ForEach(Self.entries.indices, id: \.self) { i in
          let row = Self.entries[i]
          if !row.category.isEmpty && (i == 0 || Self.entries[i - 1].category != row.category) {
            Text(row.category).font(.stage(.heading)).padding(.top, 18)
          }
          if !row.name.isEmpty { Text(row.name).font(.stage(.control)).padding(.top, 5) }
          if !row.role.isEmpty {
            Text(row.role).font(.stage(.secondaryControl)).foregroundStyle(
              row.type == 0 ? gold : .white.opacity(0.79))
          }
        }
      }.padding(16).multilineTextAlignment(.center)
    }.background(ConsoleBackdrop())
  }
}
