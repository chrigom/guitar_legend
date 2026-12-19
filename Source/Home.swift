import SwiftUI

// The original NIBs and sprite origins share a 320-point coordinate system.
// Scale both axes equally. Modern phones get the extra height in the stage.
struct Screen320<Content: View>: View {
  @ViewBuilder let content: (CGFloat) -> Content
  var body: some View {
    GeometryReader { geo in
      let scale = max(1, geo.size.width) / 320
      let height = geo.size.height / scale
      content(height).frame(width: 320, height: height)
        .scaleEffect(scale, anchor: .topLeading)
    }.clipped()
  }
}

extension View {
  func placed(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> some View {
    frame(width: width, height: height).position(x: x + width / 2, y: y + height / 2)
  }
}

struct Home: View {
  @Binding var page: Int
  var headline: String? = nil
  var recent: PlayedChart? = nil
  var replay: (PlayedChart) -> Void = { _ in }
  var settings: () -> Void = {}
  @AppStorage("showLastPlayed") private var showRecent = true
  @Environment(\.locale) private var locale
  @Environment(\.screenInsets) private var insets
  @Environment(\.quietStage) private var reduceMotion
  @State private var actionTime = Date.distantPast
  @State private var actionNumber = 0
  @State private var clip = ""
  private func perform() {
    guard clip.isEmpty, !reduceMotion else { return }
    let gender = Band.shared.gender
    let choices =
      gender == "female"
      ? ["armraise_t", "guitarswing", "singlejump", "slowspin_t", "bored_i"]
      : ["armraise", "bigstrum", "quickjump", "followrhythm", "readytorock"]
    let name = gender + "_mainmenu_" + choices[actionNumber % choices.count]
    guard ConcertModel.shared?.catalog.clips[name] != nil else { return }
    actionTime = Date()
    clip = name
    actionNumber += 1
  }
  var body: some View {
    // The supplied build stores its Russian button captions inside
    // en.lproj. iOS therefore reports an English bundle language even
    // for a Russian phone. Keep the four original home captions.
    let russian =
      locale.language.languageCode?.identifier == "ru"
      || Locale.preferredLanguages.first.map {
        Locale.Language(identifier: $0).languageCode?.identifier == "ru"
      } == true
    GeometryReader { full in
      let scale = max(1, full.size.width) / 320
      let top = insets.top
      let bottom = min(58, insets.bottom)
      Screen320 { h in
        let stageTop = max(94, (top + HomeHeader.height) / scale)
        let stageBottom = h - HomeDeck.height + HomeDeck.logoTop - bottom / scale
        ZStack(alignment: .topLeading) {
          LobbyStage(actionTime: actionTime, actionClip: clip).placed(0, 0, 320, h)
          Button(action: perform) { Color.clear.contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel("Guitarist")
            .placed(65, stageTop, 189, max(0, stageBottom - stageTop))
            .disabled(!clip.isEmpty || reduceMotion)
            .task(id: clip) {
              guard !clip.isEmpty, let duration = ConcertModel.shared?.catalog.clips[clip]?.duration
              else { return }
              let remaining = max(0, duration - Date().timeIntervalSince(actionTime))
              try? await Task.sleep(for: .seconds(remaining))
              if !Task.isCancelled { clip = "" }
            }
        }
      }
      // Draw the lettering and rings at the screen's backing resolution.
      // Scaling the already rendered 320-point canvas blurs their edges.
      HomeDeck(russian: russian, choose: { page = $0 }, scale: scale, extensionHeight: bottom)
        .frame(height: HomeDeck.height * scale + bottom)
        .frame(maxHeight: .infinity, alignment: .bottom)
      LinearGradient(
        colors: [Color(rgb: 0x17171D, alpha: 0.91), StageInk.deck.opacity(0.67), .clear],
        startPoint: .top, endPoint: .bottom
      ).frame(height: top + 74).allowsHitTesting(false)
      HomeHeader(headline: headline, recent: showRecent ? recent : nil, russian: russian,
        open: { page = 8 }, replay: replay, settings: settings)
        .padding(.top, top)
        .selectionFeedback(actionNumber)
    }
    .background(Color.black.ignoresSafeArea())
  }
}

private struct HomeHeader: View {
  private static let inset: CGFloat = 8
  static let height = StageMetrics.toolbarTarget + 2 * inset
  let headline: String?
  let recent: PlayedChart?
  let russian: Bool
  let open: () -> Void
  let replay: (PlayedChart) -> Void
  let settings: () -> Void
  var body: some View {
    HStack(spacing: 8) {
      Button(action: open) {
        key(ActionGlyph(glyph: .inbox, ring: false).frame(width: 38, height: 38))
      }
        .accessibilityIdentifier("Inbox").accessibilityLabel(russian ? "Новости" : "Inbox")
      if let headline, !headline.isEmpty {
        Button(action: open) {
          Text(headline).lineLimit(2).font(.stage(.detail))
            .foregroundStyle(StageInk.honey).multilineTextAlignment(.leading)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: StageMetrics.minimumTarget, alignment: .leading)
            .background(StagePlate(shape: RoundedRectangle(cornerRadius: 16)))
            .contentShape(Rectangle())
        }.accessibilityIdentifier("News")
      } else {
        Spacer(minLength: 0)
      }
      if let recent {
        Button { replay(recent) } label: {
          key(Image(systemName: "clock.arrow.circlepath"))
        }.accessibilityIdentifier("Last played")
          .accessibilityLabel((russian ? "Последняя партия, " : "Last played, ") + recent.song.title)
          .accessibilityValue((recent.index < 4 ? "Guitar" : "Bass") + ", " + levels[recent.index % 4])
          .accessibilityHint("Open this song with the same instrument and difficulty")
      }
      Button(action: settings) { key(Image(systemName: "slider.horizontal.3")) }
        .accessibilityIdentifier("Home settings").accessibilityLabel(russian ? "Настройки" : "Settings")
    }.padding(.horizontal, 12).padding(.vertical, Self.inset)
      .buttonStyle(PressStyle())
  }
  private func key(_ symbol: some View) -> some View {
    symbol.font(.stage(.heading))
      .foregroundStyle(StageInk.silver)
      .frame(width: StageMetrics.circle, height: StageMetrics.circle)
      .stageGlass(Circle()).stageSquare(StageMetrics.toolbarTarget)
      .overlay {
        Circle().trim(from: 0.65, to: 0.85).stroke(StageInk.amber, lineWidth: 1.2)
          .frame(width: StageMetrics.circle, height: StageMetrics.circle).allowsHitTesting(false)
      }
  }
}

private struct HomeDeck: View {
  static let height: CGFloat = 195
  static let logoTop: CGFloat = 18
  let russian: Bool
  let choose: (Int) -> Void
  let scale: CGFloat
  let extensionHeight: CGFloat
  let icons: [StageGlyph] = [.backstage, .trophy, .community, .store]
  let english = ["BACKSTAGE", "CHALLENGES", "COMMUNITY", "STORE"]
  let localized = ["РЕДАКТОР", "ИСПЫТАНИЯ", "СООБЩЕСТВО", "МАГАЗИН"]

  // The logo straddles the original quickplay plate, never the buttons.
  var body: some View {
    let width = 320 * scale
    let plateTop = 40 * scale
    let dockTop = 109 * scale
    let dockHeight = Self.height * scale - dockTop
    let dockInset = (extensionHeight > 0 ? 2 : 16) * scale
    let iconInset = (extensionHeight > 0 ? 0 : 8) * scale
    ZStack(alignment: .topLeading) {
      LinearGradient(
        colors: [.clear, StageInk.deck, StageInk.deck],
        startPoint: .top, endPoint: .bottom
      )
      .placed(0, 3 * scale, width, 86 * scale)
      Canvas { context, size in
        let box = CGRect(origin: .zero, size: size)
        context.fill(
          Path(box),
          with: StageInk.band(
            box,
            [Color(rgb: 0x2F201B), Color(rgb: 0x1C1C20), StageInk.deck], horizontal: true))
        for i in 0..<4 {
          let x = (138 + CGFloat(i * 6)) * scale
          let thickness = 2.4 * scale
          let h = size.height
          let end = x - h * 0.4
          let stripe = StageInk.polygon([(x, 0), (x + thickness, 0), (end + thickness, h), (end, h)])
          context.fill(stripe, with: .color(StageInk.amber.opacity(0.23 - 0.045 * Double(i))))
        }
        let edge = CGRect(x: 0, y: 0, width: size.width, height: 0.9 * scale)
        context.fill(
          Path(edge),
          with: StageInk.band(
            edge,
            [.clear, StageInk.amber.opacity(0.72), .clear], horizontal: true))
      }
      .overlay {
        Button("PLAY") { choose(1) }
          .buttonStyle(StartButtonStyle(lobby: true, scale: scale))
          .accessibilityLabel("QUICKPLAY")
      }
      .placed(0, plateTop, width, dockTop - plateTop)
      HStack(spacing: 0) {
        ForEach(0..<icons.count, id: \.self) { i in
          let label = (russian ? localized : english)[i]
          Button(label) { choose(i + 4) }
            .buttonStyle(DockButtonStyle(glyph: icons[i], iconLabel: label, scale: scale))
            .accessibilityIdentifier(english[i]).accessibilityLabel(label)
        }
      }.frame(height: dockHeight - iconInset - dockInset)
        .padding(.top, iconInset).padding(.bottom, dockInset + extensionHeight)
        .background(StageDock(count: icons.count))
        .placed(0, dockTop, width, dockHeight + extensionHeight)
      WordmarkView().placed(9 * scale, Self.logoTop * scale, 128 * scale, 103 * scale)
    }.frame(width: width)
  }
}
