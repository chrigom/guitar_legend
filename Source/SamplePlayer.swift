import SwiftUI

/// The same artwork and type hierarchy follows the song through the set list,
/// setup, and pause. Three lines fit the longest song at a readable size.
struct TrackHeader: View {
  let song: Song
  var cover: CGFloat
  var body: some View {
    HStack(spacing: 13) {
      RecordSleeve(song).equatable().frame(width: cover, height: cover)
        .shadow(color: .black.opacity(0.35), radius: 5, y: 3)
      VStack(alignment: .leading, spacing: 4) {
        Text(song.title).font(.stage(.heading)).foregroundStyle(.white)
          .lineLimit(3).minimumScaleFactor(0.83).layoutPriority(1)
        Text(song.artist).font(.stage(.detail))
          .foregroundStyle(Color(rgb: 0xC5C5CE)).lineLimit(2).minimumScaleFactor(0.85)
      }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
    }.padding(.horizontal, 16)
  }
}

/// The geometry depends on the imported levels and the available bounds.
/// Playback moves the gradient stop, with no live audio analysis.
struct PreviewEnvelope: Shape {
  let peaks: Data?
  func path(in rect: CGRect) -> Path {
    var result = Path()
    guard let peaks, !peaks.isEmpty else {
      result.addRoundedRect(
        in: CGRect(
          x: rect.minX, y: rect.midY - 0.75,
          width: rect.width, height: 1.5),
        cornerSize: CGSize(width: 0.75, height: 0.75))
      return result
    }
    let step = rect.width / CGFloat(peaks.count)
    let width = step * 0.66
    let rounding = CGSize(width: width / 2, height: width / 2)
    for (i, peak) in peaks.enumerated() {
      let height = min(rect.height, max(width, CGFloat(peak) * rect.height / 255))
      let center = rect.minX + step * (CGFloat(i) + 0.5)
      result.addRoundedRect(
        in: CGRect(x: center - width / 2, y: rect.midY - height / 2, width: width, height: height),
        cornerSize: rounding)
    }
    return result
  }
}

struct SamplePlayer: View {
  let song: Song
  @State private var paused = false
  @Environment(\.quietStage) private var quiet
  @Environment(\.scenePhase) private var phase

  private var waveform: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 10, paused: paused || quiet || phase != .active))
    { _ in
      let x = Sound.shared.previewPosition(song.preview)
      PreviewEnvelope(peaks: song.previewPeaks).fill(
        LinearGradient(
          stops: [
            .init(color: StageInk.amber, location: 0),
            .init(color: StageInk.honey, location: x),
            .init(color: Color(rgb: 0xA8AAB5), location: x),
            .init(color: Color(rgb: 0x777A87), location: 1),
          ], startPoint: .leading, endPoint: .trailing))
    }.frame(height: 25)
  }

  var body: some View {
    Button {
      Sound.shared.pausePreview(!paused, song: song.preview)
      paused = Sound.shared.previewPaused
    } label: {
      HStack(spacing: 10) {
        ActionGlyph(glyph: paused ? .play : .pause, active: true, iconLabel: paused ? "Play" : "Pause")
          .frame(width: 35, height: 35)
        waveform
        Text(song.durationText).font(.stage(.badge)).monospacedDigit()
          .foregroundStyle(StageInk.silver).fixedSize()
      }.frame(maxHeight: .infinity).contentShape(Rectangle())
    }
    .onAppear { paused = Sound.shared.previewPaused }
    .accessibilityLabel("Song preview").accessibilityValue(paused ? "Paused" : "Playing")
    .accessibilityHint(paused ? "Resume the excerpt" : "Pause the excerpt")
  }
}

/// The accent is shared by the preview, instrument and difficulty controls.
struct SelectionPlate: View {
  let lit: Bool
  var radius: CGFloat = 12
  var body: some View {
    let plate = RoundedRectangle(cornerRadius: radius, style: .continuous)
    // Keep the bevel above the secondary caption, including on short phones.
    plate.fill(
      LinearGradient(
        colors: lit
          ? [Color(rgb: 0x493019), Color(rgb: 0x251C15)]
          : [StageInk.field, Color(rgb: 0x17181E)],
        startPoint: .top, endPoint: .center)
    )
    .overlay(
      plate.strokeBorder(
        LinearGradient(
          colors: lit
            ? [StageInk.honey, StageInk.amber.opacity(0.75)]
            : [.white.opacity(0.19), .white.opacity(0.07)],
          startPoint: .top, endPoint: .bottom),
        lineWidth: lit ? 1.1 : 0.7)
    )
    .allowsHitTesting(false)
  }
}

struct MusicSection: View {
  let title: String
  var body: some View {
    HStack(spacing: 10) {
      Text(title).font(.stage(.badge)).tracking(0.8).fixedSize().accessibilityAddTraits(.isHeader)
      LinearGradient(
        colors: [.white.opacity(0.22), .white.opacity(0.035)],
        startPoint: .leading, endPoint: .trailing
      ).frame(height: 0.6)
    }.padding(.horizontal, 16)
  }
}
