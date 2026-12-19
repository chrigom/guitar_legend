import SwiftUI

/// Shared by the library, challenge browser, career statistics and store.
struct SearchPlate: View {
  let scale: CGFloat
  var editing = false
  var selected = false
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: StageMetrics.fieldRadius * scale, style: .continuous)
    shape.fill(selected ? StageInk.amber.opacity(0.16) : editing ? StageInk.focusedField : StageInk.field)
      .overlay(
        shape.strokeBorder(
          editing || selected ? StageInk.amber.opacity(0.82) : .white.opacity(0.13),
          lineWidth: editing ? 1 : 0.65))
      .padding(.vertical, 4 * scale)
  }
}

/// Use the same height for a field and its placeholder behind a pushed page.
private struct SongFieldHeight: ViewModifier {
  let scale: CGFloat
  @ScaledMetric(relativeTo: .body) private var lineHeight: CGFloat = 21
  func body(content: Content) -> some View {
    content.frame(height: max(StageMetrics.searchHeight(scale), lineHeight + 20))
  }
}

extension View {
  func songFieldHeight(_ scale: CGFloat) -> some View {
    modifier(SongFieldHeight(scale: scale))
  }
}

struct SongLookup: View {
  let scale: CGFloat
  @Binding var query: String
  let focus: FocusState<Bool>.Binding
  var title: LocalizedStringKey = "Search songs"
  var hint: LocalizedStringKey = "Search songs or artists"
  var clearTitle: LocalizedStringKey = "Clear search"
  var submit: SubmitLabel = .done
  @Environment(\.dynamicTypeSize) private var type
  private var editing: Bool { focus.wrappedValue }
  var body: some View {
    HStack(spacing: 7 * scale) {
      Image(systemName: "magnifyingglass").font(.stage(.secondaryControl, scale: scale))
        .foregroundStyle(editing ? StageInk.honey : StageInk.silver).accessibilityHidden(true)
      TextField(
        title, text: $query,
        prompt: Text(type > .large ? "Search" : hint).foregroundStyle(StageInk.silver)
      )
      .textFieldStyle(.plain)
      .stageText(.body)
      .focused(focus)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .contentShape(Rectangle())
      .onTapGesture { focus.wrappedValue = true }
      #if os(iOS)
        .textInputAutocapitalization(.never)
        .keyboardType(.webSearch)
      #endif
      .autocorrectionDisabled().submitLabel(submit).onSubmit { focus.wrappedValue = false }
      .accessibilityLabel(title)
      if !query.isEmpty {
        Button {
          query = ""
          focus.wrappedValue = true
        } label: {
          Image(systemName: "xmark.circle.fill").font(.stage(.body, scale: scale))
            .foregroundStyle(StageInk.silver).stageSquare(StageMetrics.searchHeight(scale))
        }.accessibilityLabel(clearTitle)
      }
    }
    .frame(maxHeight: .infinity)
    .padding(.leading, 11 * scale)
    .padding(.trailing, query.isEmpty ? 10 * scale : 0)
    .background(SearchPlate(scale: scale, editing: editing))
    .background {
      Color.clear.contentShape(Rectangle()).onTapGesture { focus.wrappedValue = true }
        .accessibilityHidden(true)
    }
    .songFieldHeight(scale)
  }
}

struct SearchMessage: View {
  let symbol: String
  let title: String
  let hint: String

  var body: some View {
    VStack(spacing: StageMetrics.gap) {
      Image(systemName: symbol).font(.stage(.display)).foregroundStyle(StageInk.amber)
        .accessibilityHidden(true)
      Text(title).stageText(.heading).accessibilityAddTraits(.isHeader)
      Text(hint).stageText(.detail).foregroundStyle(StageInk.silver)
    }
    .multilineTextAlignment(.center)
    .fixedSize(horizontal: false, vertical: true)
    .frame(maxWidth: .infinity)
    .padding(.vertical, StageMetrics.inset)
  }
}

struct EmptySongSearch: View {
  let scale: CGFloat
  var onlyFav = false
  let query: String

  var body: some View {
    ScrollView {
      SearchMessage(
        symbol: onlyFav ? "heart" : "magnifyingglass",
        title: onlyFav ? (query.isEmpty ? "No favorites yet" : "No matching favorites") : "No songs found",
        hint: onlyFav && query.isEmpty
          ? "Tap the heart on a song’s play screen to save it." : "Try another title or artist."
      ).padding(.horizontal, 30 * scale)
    }
    .defaultScrollAnchor(.center, for: .alignment)
    .scrollBounceBehavior(.basedOnSize)
    .scrollDismissesKeyboard(.interactively)
  }
}

/// A full title and artist stay together at every width, including in the
/// two secondary lists that add progress or a personal score on the right.
struct SongIndexLine<Accessory: View>: View {
  let song: Song
  let scale: CGFloat
  @ViewBuilder let accessory: () -> Accessory
  var body: some View {
    HStack(spacing: 10 * scale) {
      RecordSleeve(song).equatable().frame(width: 42 * scale, height: 42 * scale)
      VStack(alignment: .leading, spacing: 4 * scale) {
        Text(song.title).font(.stage(.control, scale: scale)).lineLimit(3).minimumScaleFactor(0.87)
        Text(song.artist).font(.stage(.caption, scale: scale))
          .foregroundStyle(Color(rgb: 0xBDC0C9)).lineLimit(2).minimumScaleFactor(0.9)
      }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
      accessory()
    }.padding(.horizontal, 14 * scale).padding(.vertical, 9 * scale)
      .frame(maxWidth: .infinity, minHeight: 63 * scale, alignment: .leading)
      .background(StageCell()).contentShape(Rectangle())
  }
}
