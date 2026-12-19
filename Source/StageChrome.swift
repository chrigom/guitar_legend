import SwiftUI

/// A stable reading surface above bright, moving stage lights.
struct StagePlate<Outline: Shape>: View {
  let shape: Outline
  @Environment(\.colorSchemeContrast) private var contrast
  var body: some View {
    shape.fill(StageInk.panel)
      .overlay(shape.stroke(.white.opacity(contrast == .increased ? 0.62 : 0.2), lineWidth: 1))
      .allowsHitTesting(false)
  }
}

/// The stage remains opaque. Only buttons above it need to sample their backdrop.
private struct StageGlass<Outline: Shape>: ViewModifier {
  let shape: Outline
  let interactive: Bool
  @AppStorage("solidControls") private var solid = false
  @Environment(\.systemSolidControls) private var systemSolid
  @Environment(\.quietStage) private var quiet

  @ViewBuilder func body(content: Content) -> some View {
    if solid || systemSolid {
      content.background(StagePlate(shape: shape))
    } else if #available(iOS 26, macOS 26, *) {
      content.glassEffect(
        .regular.tint(StageInk.deck.opacity(interactive ? 0.52 : 0.78))
          .interactive(interactive && !quiet), in: shape)
    } else {
      content.background(.regularMaterial, in: shape)
        .background(StageInk.deck.opacity(0.62), in: shape)
        .overlay(shape.stroke(.white.opacity(0.16), lineWidth: 0.75).allowsHitTesting(false))
    }
  }
}

extension View {
  func stageGlass(_ shape: some Shape, interactive: Bool = true) -> some View {
    modifier(StageGlass(shape: shape, interactive: interactive))
  }
}

/// Keep transport actions pinned and scroll the body only if space runs out.
/// AppKit's scroll view cannot be rasterized by the offscreen ImageRenderer.
struct TransportViewport<Content: View>: View {
  @ViewBuilder var content: (CGFloat) -> Content
  var body: some View {
    GeometryReader { geo in
      #if RENDER_STILLS
        content(geo.size.height)
          .fixedSize(horizontal: false, vertical: true)
          .frame(height: geo.size.height, alignment: .top).clipped()
      #else
        ScrollView { content(geo.size.height) }.scrollBounceBehavior(.basedOnSize)
      #endif
    }
  }
}

/// A single, static draw pass for the dark panels behind the controls.
struct ConsoleBackdrop: View {
  var tone = Color(rgb: 0xFA681D)
  var body: some View {
    Canvas(opaque: true) { g, size in
      let w = size.width
      let h = size.height
      let bounds = CGRect(origin: .zero, size: size)
      g.fill(
        Path(bounds),
        with: StageInk.band(
          bounds,
          [
            StageInk.deck, Color(rgb: 0x141519), Color(rgb: 0x101115), StageInk.deck,
          ]))
      let depth = min(w * 0.6, h * 0.36)
      let wash = CGRect(x: 0, y: 0, width: w, height: depth)
      StageInk.halo(
        g, CGPoint(x: w * 0.17, y: depth * 0.45), radius: depth * 1.15,
        color: tone, opacity: 0.23)
      for i in 0..<4 {
        let x = w - CGFloat(i) * 13
        g.fill(
          StageInk.polygon([(x, 0), (x + 4, 0), (x - 118, depth), (x - 122, depth)]),
          with: StageInk.band(wash, [.white.opacity(0.055), .clear]))
      }
    }.allowsHitTesting(false)
  }
}

/// One crisp hairline that fades at its ends, irrespective of display scale.
struct StageRule: View {
  var color = StageInk.amber
  var body: some View {
    LinearGradient(colors: [.clear, color, .clear], startPoint: .leading, endPoint: .trailing)
      .frame(height: 0.82).allowsHitTesting(false)
  }
}

struct HeaderPlate: View {
  var body: some View {
    Canvas(opaque: true) { c, size in
      let w = size.width
      let h = size.height
      let rect = CGRect(origin: .zero, size: size)
      // Meet the colour behind the clock exactly. A low, warm stage light
      // sits below the type, leaving the space around navigation quiet.
      c.fill(Path(rect), with: StageInk.band(rect, [StageInk.deck, Color(rgb: 0x141519)]))
      var light = c
      light.scaleBy(x: 1, y: 0.27)
      StageInk.halo(
        light, CGPoint(x: w * 0.5, y: h * 4.35), radius: w * 0.43,
        color: Color(rgb: 0xFF7428), opacity: 0.24)
      let edge = CGRect(x: 0, y: h - 0.7, width: w, height: 0.7)
      c.fill(
        Path(edge),
        with: StageInk.band(
          edge,
          [
            .white.opacity(0.06), StageInk.amber.opacity(0.3), StageInk.amber.opacity(0.96),
            StageInk.amber.opacity(0.3), .white.opacity(0.06),
          ], horizontal: true))
    }.background(StageInk.deck.ignoresSafeArea(edges: .top)).allowsHitTesting(false)
  }
}

struct HeaderKey: View {
  var body: some View {
    Color.clear.frame(width: StageMetrics.circle, height: StageMetrics.circle)
      .stageGlass(Circle()).allowsHitTesting(false)
  }
}

/// One visual treatment for account and store actions. Music transport
/// uses StartButtonStyle, including the PLAY action on a downloaded track.
struct StageActionStyle: ButtonStyle {
  var primary = true
  @Environment(\.isEnabled) private var enabled
  @Environment(\.quietStage) private var quiet
  func makeBody(configuration: Configuration) -> some View {
    let plate = RoundedRectangle(cornerRadius: StageMetrics.fieldRadius, style: .continuous)
    configuration.label.stageText(.control)
      .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 12).padding(.vertical, 10)
      .frame(maxWidth: .infinity, minHeight: StageMetrics.controlHeight)
      .foregroundStyle(enabled ? (primary ? StageInk.deck : StageInk.silver) : StageInk.dim)
      .background(primary && enabled ? StageInk.amber : StageInk.panel, in: plate)
      .overlay(plate.strokeBorder(.white.opacity(0.15)))
      .contentShape(Rectangle())
      .opacity(configuration.isPressed ? 0.78 : 1)
      .scaleEffect(configuration.isPressed && !quiet ? 0.98 : 1)
      .animation(quiet ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
  }
}

/// Keep adjacent options the same height and move them into separate
/// rows when a larger Dynamic Type size no longer fits side by side.
struct StageButtonGroup<Content: View>: View {
  @ViewBuilder let content: () -> Content
  @ScaledMetric(relativeTo: .body) private var rowWidth: CGFloat = 276
  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: StageMetrics.gap) { content() }
        .frame(minWidth: rowWidth, idealWidth: rowWidth, maxWidth: .infinity)
        .fixedSize(horizontal: false, vertical: true)
      VStack(spacing: StageMetrics.gap) { content() }
    }
  }
}

struct StageOptionStyle<Icon: View>: ButtonStyle {
  let icon: Icon
  let selected: Bool
  let accent: Color
  @Environment(\.quietStage) private var quiet
  init(selected: Bool = false, accent: Color = StageInk.silver, @ViewBuilder icon: () -> Icon) {
    self.icon = icon()
    self.selected = selected
    self.accent = accent
  }
  init(icon: String, selected: Bool = false, accent: Color = StageInk.silver) where Icon == Image {
    self.init(selected: selected, accent: accent) {
      Image(systemName: selected ? "checkmark.circle.fill" : icon)
    }
  }
  func makeBody(configuration: Configuration) -> some View {
    let symbol = icon.accessibilityHidden(true)
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 8) { symbol; configuration.label }.fixedSize()
      VStack(spacing: 4) {
        symbol
        configuration.label.fixedSize(horizontal: false, vertical: true)
      }
    }
    .stageText(.control).multilineTextAlignment(.center)
    .foregroundStyle(selected ? StageInk.honey : accent)
    .padding(.horizontal, 10).padding(.vertical, 10)
    .frame(maxWidth: .infinity, minHeight: StageMetrics.controlHeight, maxHeight: .infinity)
    .background(SelectionPlate(lit: selected)).contentShape(Rectangle())
    .opacity(configuration.isPressed ? 0.78 : 1)
    .scaleEffect(configuration.isPressed && !quiet ? 0.98 : 1)
    .animation(quiet ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    .animation(quiet ? nil : .easeOut(duration: 0.15), value: selected)
  }
}

struct GlyphButtonStyle: ButtonStyle {
  let glyph: StageGlyph
  var mirrored = false
  var side = StageMetrics.header
  @Environment(\.quietStage) private var quiet
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    ActionGlyph(glyph: glyph, active: configuration.isPressed, ring: false)
      .frame(width: 40, height: 40).scaleEffect(x: mirrored ? -1 : 1, y: 1)
      .stageSquare(side).background(HeaderKey())
      .opacity(enabled ? 1 : 0.4)
      .scaleEffect(configuration.isPressed && !quiet ? 0.965 : 1)
      .animation(quiet ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
  }
}

struct StartButtonStyle: ButtonStyle {
  var lobby = false
  var glyph: StageGlyph = .play
  var type: StageType = .title
  var scale: CGFloat = 1
  var diameter: CGFloat = 50
  var iconLabel: String? = nil
  @Environment(\.quietStage) private var quiet
  func makeBody(configuration: Configuration) -> some View {
    let pressed = configuration.isPressed
    let side = lobby ? 54 * scale : diameter
    HStack(spacing: lobby ? 0 : side * 0.2) {
      configuration.label.font(.stage(lobby ? .play : type, scale: scale))
        .lineLimit(1).minimumScaleFactor(0.78)
        .foregroundStyle(pressed ? StageInk.play : .white)
        .frame(width: lobby ? 68 * scale : nil)
      ActionGlyph(
        glyph: glyph, active: true, color: pressed ? .white : StageInk.play,
        illuminated: lobby || (pressed && !quiet), iconLabel: iconLabel
      )
      .frame(width: side, height: side)
      .scaleEffect(pressed && !quiet ? 0.94 : 1)
      .animation(quiet ? nil : .easeOut(duration: 0.12), value: pressed)
    }
    .padding(.trailing, lobby ? 12 * scale : 0)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: lobby ? .trailing : .center)
    .contentShape(Rectangle())
  }
}

/// Sized in screen points on every route, independent of the 320-point stage.
struct MetalHeader: View {
  static let height = StageMetrics.header
  let title: String
  let back: () -> Void
  var shuffle: (() -> Void)?
  var search: (() -> Void)?
  var canShuffle = true
  var favoriteID: String? = nil
  private var heading: some View {
    Text(LocalizedStringKey(title)).font(.stage(.title)).lineLimit(1).minimumScaleFactor(0.7)
      .accessibilityAddTraits(.isHeader)
  }
  var body: some View {
    HStack(spacing: 0) {
      Button("Back", action: back).buttonStyle(GlyphButtonStyle(glyph: .back))
        .accessibilityIdentifier("Back").accessibilityLabel("Back")
        .keyboardShortcut(.cancelAction)
      if let search {
        Button(action: search) {
          heading.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }.accessibilityIdentifier(title).accessibilityLabel(LocalizedStringKey(title)).accessibilityHint("Search songs")
      } else {
        heading.frame(maxWidth: .infinity)
      }
      if let shuffle {
        Button("Shuffle", action: shuffle).buttonStyle(GlyphButtonStyle(glyph: .shuffle))
          .accessibilityIdentifier("Shuffle").accessibilityLabel("Shuffle")
          .disabled(!canShuffle)
      } else if let favoriteID {
        SongFavorite(id: favoriteID).stageSquare(Self.height).background(HeaderKey())
      } else {
        Color.clear.frame(width: Self.height, height: Self.height)
      }
    }.padding(.horizontal, 5).frame(height: Self.height).foregroundStyle(.white).background(HeaderPlate())
  }
}
