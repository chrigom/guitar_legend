import SwiftUI

struct MedalProgress: View {
  let tally: ChallengeDirectory.Tally
  var large = false
  @State private var entered = false
  @Environment(\.quietStage) var reduced
  var body: some View {
    let fraction = CGFloat(tally.fraction)
    ProgressRail(fraction: entered || reduced || !large ? fraction : 0)
      .animation(reduced || !large ? nil : .easeOut(duration: 0.6), value: entered)
      .onAppear { if large { entered = true } }
  }
}

struct ChallengeProgress: View {
  let tally: ChallengeDirectory.Tally
  let scale: CGFloat
  var title = "OVERALL PROGRESS"
  var body: some View {
    VStack(spacing: 3 * scale) {
      Text(title).font(.stage(.control, scale: scale))
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
      HStack(spacing: StageMetrics.gap * scale) {
        MedalProgress(tally: tally, large: true).frame(height: 9 * scale)
        Text(verbatim: "\(tally.done)/\(tally.total)").font(.stage(.secondaryControl, scale: scale))
          .monospacedDigit().foregroundStyle(StageInk.amber).fixedSize()
      }
    }.padding(.horizontal, 14 * scale).padding(.vertical, 7 * scale)
      .background(StageDock(count: 1)).accessibilityElement(children: .combine)
  }
}

/// The arcs and the list share the same order and colours. They show three
/// real completion fractions. Nothing redraws once the entrance has settled.
private struct ChallengeDial: View {
  let tallies: [ChallengeDirectory.Tally]
  let colors: [Color]
  @Environment(\.quietStage) private var quiet
  @State private var entered = false

  var body: some View {
    GeometryReader { geo in
      let side = min(geo.size.width, geo.size.height)
      ZStack {
        ForEach(0..<3) { i in
          let radius = side * (0.46 - 0.075 * CGFloat(i))
          let stroke = StrokeStyle(lineWidth: side * 0.043, lineCap: .round)
          let fill = CGFloat(tallies[i].fraction)
          ZStack {
            Circle().trim(from: 0.015, to: 0.985)
              .stroke(colors[i].opacity(0.18), style: stroke)
            Circle().trim(from: 0.015, to: 0.015 + (entered || quiet ? 0.97 * fill : 0))
              .stroke(colors[i], style: stroke)
              .animation(quiet ? nil : .easeOut(duration: 0.45).delay(Double(i) * 0.06), value: entered)
            Circle().fill(colors[i]).frame(width: side * 0.044, height: side * 0.044)
              .offset(x: radius).rotationEffect(.degrees(5.4))
          }.frame(width: radius * 2, height: radius * 2).rotationEffect(.degrees(-90))
        }
        ActionGlyph(glyph: .trophy, active: true, ring: false)
          .frame(width: side * 0.46, height: side * 0.46)
      }.frame(width: geo.size.width, height: geo.size.height)
    }.accessibilityHidden(true).onAppear { entered = true }
  }
}

struct ChallengeHub: View {
  let directory: ChallengeDirectory
  let answer: ChallengeSuggestion?
  let ask: () -> Void
  let accept: () -> Void
  let cancel: () -> Void
  let songs: () -> Void
  let instrument: (Int) -> Void
  @Environment(\.quietStage) private var quiet
  private let colors = [StageInk.amber, StageInk.honey, StageInk.silver]
  private var tallies: [ChallengeDirectory.Tally] { [directory.tracks] + directory.instruments }

  private func row(_ title: String, _ i: Int, action: @escaping () -> Void) -> some View {
    let tally = tallies[i]
    return Button(action: action) {
      HStack(spacing: 14) {
        Group {
          if i == 0 { Image(systemName: "music.note.list").stageText(.title) }
          else { Headstock(bass: i == 2).frame(width: 19, height: 29) }
        }.frame(width: 28).foregroundStyle(colors[i])
        Text(LocalizedStringKey(title)).font(.stage(.heading))
        Spacer(minLength: 0)
        Text(verbatim: "\(tally.done) / \(tally.total)")
          .font(.stage(.secondaryControl).monospacedDigit()).foregroundStyle(StageInk.silver)
        Image(systemName: "chevron.forward").font(.stage(.secondaryControl))
          .foregroundStyle(StageInk.silver)
      }.frame(minHeight: 60).contentShape(Rectangle())
    }
    .accessibilityLabel(LocalizedStringKey(title)).accessibilityValue("\(tally.done) of \(tally.total)")
  }

  private func index(_ height: CGFloat) -> some View {
    let size = max(124, min(242, height * 0.32))
    return VStack(spacing: 8) {
      Spacer(minLength: 0)
      ChallengeDial(tallies: tallies, colors: colors).frame(height: size)
      Text("\(directory.overall.done) of \(directory.overall.total) complete")
        .font(.stage(.title)).monospacedDigit()
        .multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
      Spacer(minLength: 14)
      Button("SUGGEST A CHALLENGE", action: ask)
        .buttonStyle(StartButtonStyle(glyph: .shuffle, type: .heading))
        .frame(height: 56).accessibilityIdentifier("Suggest challenge")
      Spacer(minLength: 16)
      VStack(spacing: 0) {
        row("Songs", 0, action: songs).accessibilityIdentifier("By Song")
        StageRule()
        row("Guitar", 1) { instrument(0) }
        StageRule()
        row("Bass", 2) { instrument(1) }
      }.padding(.horizontal, 18)
        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
      Spacer(minLength: 0)
    }
  }

  @ViewBuilder private func message(_ answer: ChallengeSuggestion) -> some View {
    VStack(spacing: 15) {
      Spacer(minLength: 0)
      if let group = answer.group {
        let goal = group.current
        if let song = answer.song {
          OnDeck(song: song, size: 130)
          Text(song.title).font(.stage(.title))
          Text(song.artist).foregroundStyle(StageInk.silver)
        } else {
          Headstock(bass: goal.instrument == 1).frame(width: 69, height: 100).foregroundStyle(StageInk.honey)
        }
        VStack(spacing: 10) {
          HStack(spacing: 7) {
            Text(goal.instrument == 0 ? "Guitar" : "Bass")
            Circle().frame(width: 3, height: 3).accessibilityHidden(true)
            switch answer.reason {
            case .newArrangement: Text("New arrangement")
            case .nextMedal: Text("Next medal")
            default: Text("\(goal.sp) SP")
            }
          }.font(.stage(.secondaryControl)).foregroundStyle(StageInk.amber)
          Text(group.name).font(.stage(.title))
          Text(goal.playInstruction).stageText(.body).foregroundStyle(StageInk.silver)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("Suggested goal")
            .accessibilityLabel([answer.song?.title, goal.title, goal.playInstruction].compactMap { $0 }.joined(separator: ", "))
        }.padding(20).frame(maxWidth: .infinity)
          .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 15))
        Spacer(minLength: 10)
        Button("VIEW CHALLENGE", action: accept)
          .buttonStyle(StartButtonStyle(type: .heading))
          .frame(height: 56).accessibilityIdentifier("Accept suggestion")
      } else {
        Image(systemName: "checkmark.circle").stageText(.display).foregroundStyle(StageInk.play)
        Text(answer.reason == .empty ? "Download a song to start." : "All challenges complete")
          .font(.stage(.title))
      }
      StageButtonGroup {
        Button("Close", action: cancel).accessibilityIdentifier("Cancel suggestion")
        if answer.group != nil {
          Button(action: ask) { Label("Another", systemImage: "shuffle") }
            .accessibilityIdentifier("Another suggestion")
        }
      }.buttonStyle(StageActionStyle(primary: false))
      Spacer(minLength: 0)
    }.multilineTextAlignment(.center)
  }

  var body: some View {
    GeometryReader { geo in
      ScrollView {
        Group {
          if let answer {
            message(answer).id(answer.group?.id).transition(.opacity)
          } else {
            index(geo.size.height).transition(.opacity)
          }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .frame(minHeight: geo.size.height)
      }
      .scrollBounceBehavior(.basedOnSize)
      .background(ConsoleBackdrop().ignoresSafeArea())
      .animation(quiet ? nil : .easeOut(duration: 0.2), value: answer?.group?.id)
      .selectionFeedback(answer?.group?.id)
    }
  }
}
