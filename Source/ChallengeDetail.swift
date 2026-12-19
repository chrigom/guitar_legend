import SwiftUI

/// PLAY always uses the next available tier, even on the rewards page.
struct ChallengeDetail: View {
  let group: GoalGroup
  let directory: ChallengeDirectory
  let scale: CGFloat
  @Binding var page: Int
  let play: (Challenge) -> Void
  @Environment(\.quietStage) private var reduced

  private var goal: Challenge { group.current }
  private var progress: CareerProgress { directory.profiles[goal.instrument] }

  @ViewBuilder private func symbol(_ step: Challenge) -> some View {
    if step.tier < 0 {
      ActionGlyph(glyph: .check, active: true)
    } else {
      MedalIcon(tier: step.tier)
    }
  }
  private func criteria(_ step: Challenge) -> some View {
    let earned = progress.completed.contains(step.id)
    return VStack(spacing: 8 * scale) {
      if earned { StageSection(title: "COMPLETE", scale: scale).frame(width: 280 * scale) }
      symbol(step).frame(width: 70 * scale, height: 70 * scale)
      if !step.medal.isEmpty {
        Text(step.medal.uppercased()).font(.stage(.heading, scale: scale))
      }
      Text(step.playInstruction).font(.stage(.body, scale: scale))
        .frame(width: 258 * scale).fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier(earned ? "Complete objective" : "CRITERIA")
      if let requirement = step.requirements.first, step.requirements.count == 1 && !earned {
        let count = progress.progress[step.id] ?? 0
        ProgressRail(fraction: CGFloat(count) / CGFloat(max(1, requirement.goal)))
          .frame(width: 204 * scale, height: 7 * scale).padding(.top, 7 * scale)
        Text(requirement.progressText(count)).font(.stage(.secondaryControl, scale: scale))
          .foregroundStyle(gold)
      }
      if !earned { unlocks(step) }
    }
  }

  @ViewBuilder private func unlocks(_ step: Challenge, compact: Bool = false) -> some View {
    let names = Closet.shared.items.filter {
      step.assets.contains($0.key) && $0.gender == Band.shared.gender
    }
    .map(\.title)
    if !names.isEmpty {
      Text("UNLOCKS").font(.stage(compact ? .badge : .secondaryControl, scale: scale))
        .foregroundStyle(StageInk.amber).padding(.top, (compact ? 3 : 7) * scale)
      Text(names.joined(separator: " • ")).font(
        .stage(compact ? .detail : .body, scale: scale)
      )
      .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func reward(_ step: Challenge) -> some View {
    HStack(spacing: 10 * scale) {
      symbol(step).frame(width: 55 * scale, height: 60 * scale)
      VStack(alignment: .leading, spacing: 3 * scale) {
        HStack(spacing: 4 * scale) {
          Text(step.medal.isEmpty ? "BONUS" : step.medal.uppercased())
            .font(.stage(.control, scale: scale))
          Spacer(minLength: 0)
          Text("\(step.sp) SP").font(.stage(.secondaryControl, scale: scale)).foregroundStyle(StageInk.honey)
            .accessibilityIdentifier("Reward for " + step.medal)
        }.lineLimit(1).minimumScaleFactor(0.75)
        unlocks(step, compact: true)
      }.multilineTextAlignment(.leading)
    }.padding(.horizontal, 12 * scale).padding(.vertical, 12 * scale)
      .frame(minHeight: 94 * scale).background(StageCell())
  }

  private func panel(_ index: Int) -> some View {
    ScrollView {
      VStack(spacing: 7 * scale) {
        if index == 0 {
          if let id = goal.song, let song = directory.songs[id] {
            Text(song.title).font(.stage(.secondaryControl, scale: scale)).foregroundStyle(gold)
              .lineLimit(2).minimumScaleFactor(0.73)
          }
          criteria(goal)
          ForEach(group.stages.reversed()) { step in
            if step.id != goal.id && progress.completed.contains(step.id) { criteria(step) }
          }
        } else {
          ForEach(group.stages) { step in reward(step) }
        }
      }.padding(.vertical, 9 * scale).frame(width: 280 * scale)
        .multilineTextAlignment(.center)
    }.frame(width: 280 * scale).padding(.vertical, 8 * scale)
      .frame(width: 320 * scale)
      .accessibilityHidden(true, isEnabled: page != index)
  }
  private var footer: some View {
    Button("PLAY") { play(goal) }
      .buttonStyle(StartButtonStyle(scale: scale, diameter: 50 * scale, iconLabel: "Play"))
      .accessibilityLabel("PLAY")
      .frame(height: 68 * scale)
      .background(StageDock(count: 1))
  }
  private var tabs: some View {
    HStack(spacing: 0) {
      ForEach(0..<2, id: \.self) { i in
        let title = i == 0 ? "Criteria" : "Rewards"
        Button {
          withAnimation(reduced ? nil : .easeOut(duration: 0.24)) { page = i }
        } label: {
          Text(title.uppercased()).font(.stage(.badge, scale: scale))
            .foregroundStyle(page == i ? StageInk.honey : StageInk.silver)
            .frame(width: 160 * scale, height: max(44, 40 * scale))
            .background(alignment: .bottom) {
              if page == i {
                StageInk.amber.opacity(0.088)
                  .overlay(alignment: .bottom) { StageInk.amber.frame(height: 1.55 * scale) }
              }
            }.contentShape(Rectangle())
        }.accessibilityLabel(title)
          .accessibilityAddTraits(page == i ? .isSelected : [])
      }
    }.background(StageInk.deck)
  }

  var body: some View {
    VStack(spacing: 0) {
      ChallengeSummary(group: group, scale: scale, detailed: true)
      tabs
      ScrollView(.horizontal) {
        HStack(spacing: 0) {
          ForEach(0..<2, id: \.self) { i in panel(i).id(i) }
        }.scrollTargetLayout()
      }.scrollIndicators(.hidden).scrollTargetBehavior(.paging)
        .scrollPosition(
          id: Binding<Int?>(
            get: { page }, set: { if let new = $0, (0..<2).contains(new) { page = new } })
        )
        .frame(width: 320 * scale)
        .accessibilityIdentifier("Challenge pages")
      footer
    }.onChange(of: page) { _, _ in Sound.shared.play("UI_Check_Box") }
  }
}
