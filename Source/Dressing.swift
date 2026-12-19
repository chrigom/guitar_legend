import SwiftUI
import simd

private struct OutfitSlot: Identifiable, Equatable {
  let id, title, region: String
  init(_ id: String, _ title: String, _ region: String = "head") {
    self.id = id
    self.title = title
    self.region = region
  }
  static let all: [Self] = [
    Self("hf_hair", "Hair"), Self("gen_headshape", "Face"), Self("hf_facepaint", "Makeup"),
    Self("gen_skincolor", "Skin"), Self("gen_eyecolor", "Eyes"), Self("hf_accessories", "Glasses"),
    Self("hf_hats", "Hats"), Self("hf_facialhair", "Beard"),
    Self("tf_tops", "Tops", "torso"), Self("lt_bottoms", "Pants", "legs"),
    Self("ff_shoes", "Shoes", "feet"), Self("la_accessories", "Left wrist", "ltarm"),
    Self("ra_accessories", "Right wrist", "rtarm"), Self("is_guitar", "Guitar", "guitar"),
    Self("is_bass", "Bass", "guitar"),
  ]
}

struct DressingRoom: View {
  private let band = Band.shared
  @State private var slot = OutfitSlot.all[0]
  @State private var palette: Int?
  @State private var started = Date()
  @State private var rotate: Float = 0
  @GestureState private var offset: CGFloat = 0
  @Environment(\.quietStage) var reduceMotion
  @Environment(\.scenePhase) var phase
  private let closet = Closet.shared
  private var chosen: String {
    guard let model = ConcertModel.shared else { return "" }
    return band.style().outfit(in: model.catalog)[slot.id] ?? ""
  }
  private var choices: [Closet.Piece] { closet.options(slot.id, gender: band.gender) }
  private var channels: [Int] {
    let item = choices.first { $0.id == chosen }
    let pair = closet.categories[slot.id] ?? []
    return pair.enumerated().compactMap { i, c in
      let available = i == 0 ? item?.primary : item?.secondary
      return c > 0 && available != false ? c : nil
    }
  }
  var body: some View {
    GeometryReader { geo in
      let height = max(90, geo.size.height - 158 - 46 - StageMetrics.minimumTarget)
      VStack(spacing: 0) {
        preview.frame(width: 320, height: height).clipped()
        slots.frame(height: StageMetrics.minimumTarget).selectionFeedback(slot.id)
        editor.frame(height: 158)
        toolbar.frame(height: 46)
      }
    }
    .onChange(of: slot) { _, _ in resetCamera() }
    .onChange(of: band.gender) { _, g in
      if g == "female" && slot.id == "hf_facialhair" { slot = OutfitSlot.all[0] }
      resetCamera()
    }
    .onChange(of: chosen) { _, _ in
      if let palette, !channels.contains(palette) { self.palette = channels.first }
    }
  }
  private func resetCamera() {
    palette = choices.isEmpty ? channels.first : nil
    rotate = 0
    started = Date()
  }

  private var preview: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 60, paused: phase != .active || reduceMotion)) {
      tick in
      let t = reduceMotion ? 1.0 : max(0, tick.date.timeIntervalSince(started))
      let style = band.style(bass: slot.id == "is_bass")
      LiveConcert(frame: portrait(style, t))
    }.contentShape(Rectangle()).gesture(
      DragGesture(minimumDistance: 3)
        .updating($offset) { v, s, _ in s = v.translation.width }
        .onEnded { v in rotate += Float(v.translation.width) * 0.012 }
    ).accessibilityLabel("Rotate musician")
  }
  private func portrait(_ style: ArtistStyle, _ time: Double) -> ConcertFrame {
    let zone = slot.region
    let name = style.gender + "_avatar_"
    var animation = Performance(main: PoseSample(clip: name + zone + "idle", seconds: time))
    let ratio = min(1, time / 0.43)
    let change = name + "bodyto" + zone
    if ratio < 1, let duration = ConcertModel.shared?.catalog.clips[change]?.duration {
      animation = Performance(
        main: PoseSample(clip: change, seconds: duration * ratio, loops: false))
    } else if !reduceMotion {
      animation.expression(style.gender, time: time)
    }
    let track = DirectionLibrary.shared?.cameras["avatar_av_bodyto" + zone + "_in"]
    var camera = ArtistCamera(
      center: [0, 0, 1.05], zoom: 165, pitch: -0.08, distance: 2.1, seconds: Float(time))
    if var shot = track?.sample(Float(ratio)) {
      let turn = simd_quatf(angle: rotate + Float(offset) * 0.012, axis: [0, 0, 1])
      let aim =
        shot.origin + shot.orientation.inverse.act([0, 0, zone == "guitar" ? -1.75 : -0.85])
      shot.origin = aim + turn.act(shot.origin - aim)
      shot.orientation = shot.orientation * turn.inverse
      if zone == "head" {
        shot.origin.z += Float(ratio) * 0.125
        shot.fov = 39
      }
      camera.shot = shot
    }
    return ConcertFrame(style: style, camera: camera, action: animation)
  }

  private func select(_ category: OutfitSlot) {
    slot = category
    Sound.shared.play("UI_Check_Box")
  }

  private var slots: some View {
    let categories = OutfitSlot.all.filter { $0.id != "hf_facialhair" || band.gender == "male" }
    return ScrollViewReader { reader in
      HStack(spacing: 0) {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 0) {
            ForEach(categories) { item in
              Button {
                select(item)
              } label: {
                Text(item.title.uppercased()).font(.stage(.badge)).lineLimit(2)
                  .multilineTextAlignment(.center).padding(.horizontal, 3)
                  .foregroundStyle(slot == item ? gold : StageInk.silver)
                  .containerRelativeFrame(.horizontal, count: 4, spacing: 0)
                  .frame(height: StageMetrics.minimumTarget)
                  .background(StageCell(highlighted: slot == item))
                  .overlay(alignment: .bottom) {
                    if slot == item { StageInk.amber.frame(height: 1.75) }
                  }.contentShape(Rectangle())
              }.accessibilityLabel(item.title).accessibilityAddTraits(slot == item ? .isSelected : [])
                .id(item.id)
            }
          }.scrollTargetLayout()
        }.scrollTargetBehavior(.viewAligned)
        Menu {
          ForEach(categories) { item in
            Button {
              select(item)
              withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                reader.scrollTo(item.id, anchor: .leading)
              }
            } label: {
              if item == slot { Label(item.title, systemImage: "checkmark") }
              else { Text(item.title) }
            }.accessibilityIdentifier("category." + item.id)
          }
        } label: {
          Image(systemName: "square.grid.2x2").font(.stage(.control)).foregroundStyle(StageInk.amber)
            .stageSquare().background(StageCell(highlighted: false))
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).menuOrder(.fixed)
        .accessibilityLabel("All categories").accessibilityValue(slot.title)
      }
      .onChange(of: band.gender) { _, _ in reader.scrollTo(slot.id) }
    }.background(StageInk.deck)
  }
  private var editor: some View {
    HStack(spacing: 0) {
      ZStack {
        StageInk.deck
        if let palette { swatches(palette) } else { pieces }
      }.frame(width: 258)
      VStack(spacing: 4) {
        ForEach(channels, id: \.self) { c in
          Button {
            palette = palette == c && !choices.isEmpty ? nil : c
            Sound.shared.play("UI_Check_Box")
          } label: {
            ZStack {
              Circle().fill(Color(rgb: 0x15161B))
                .overlay(
                  Circle().strokeBorder(
                    palette == c ? StageInk.honey : StageInk.dim.opacity(0.7),
                    lineWidth: palette == c ? 1.8 : 0.9)
                )
                .shadow(color: palette == c ? StageInk.amber.opacity(0.42) : .clear, radius: 5)
                .stageSquare()
              let tint = band.style().dyes[c]
              Circle().fill(
                Color(
                  red: Double(tint.x * 0.55), green: Double(tint.y * 0.55),
                  blue: Double(tint.z * 0.55))
              )
              .frame(width: 31, height: 31).overlay(Circle().stroke(.black, lineWidth: 1))
            }
          }.accessibilityLabel(c == channels.first ? "Primary color" : "Secondary color")
            .accessibilityAddTraits(palette == c ? .isSelected : [])
        }
        if channels.isEmpty {
          Image(systemName: "paintpalette").font(.stage(.title)).foregroundStyle(
            StageInk.dim.opacity(0.45)
          )
          .frame(width: 52, height: 52).accessibilityHidden(true)
        }
      }.frame(width: 62).frame(maxHeight: .infinity)
        .background(Color(rgb: 0x202126))
    }
  }
  private var pieces: some View {
    ScrollViewReader { reader in
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(choices) { piece in
            let active = piece.id == chosen
            Button {
              band.select(piece)
              let sound =
                slot.id == "hf_hair"
                ? "HairCut"
                : slot.id == "hf_facialhair"
                  ? "FaceShave" : slot.id.contains("accessories") ? "Accesory" : "GenFoley"
              Sound.shared.play("AvatarEd_" + sound + "_Select")
            } label: {
              HStack {
                StageFittedText(title: piece.title, role: .control)
                Spacer()
                if active {
                  ActionGlyph(glyph: .check, active: true, ring: false).frame(width: 30, height: 30)
                }
              }.padding(.horizontal, 16).frame(width: 258, height: 47)
                .foregroundStyle(active ? gold : .white)
                .background(StageCell(highlighted: active))
                .contentShape(Rectangle())
            }.accessibilityLabel(Text(verbatim: piece.title))
              .accessibilityAddTraits(active ? .isSelected : []).id(piece.id)
          }
        }
      }.id(slot.id + band.gender)
        .onAppear { reader.scrollTo(chosen, anchor: .center) }
        .onChange(of: slot) { _, _ in reader.scrollTo(chosen, anchor: .center) }
    }
  }

  private func swatches(_ channel: Int) -> some View {
    let colors = closet.palette(channel)
    return ScrollView {
      LazyVGrid(columns: Array(repeating: GridItem(.fixed(StageMetrics.minimumTarget), spacing: 5),
                               count: 5), spacing: 1) {
        ForEach(colors.indices, id: \.self) { i in
          let c = colors[i]
          let chosen = band.current.swatches[channel] == i
          Button {
            band.dye(channel, index: i)
            Sound.shared.play("AvatarEd_GenFoley_Select")
          } label: {
            Circle().fill(
              Color(red: Double(c[0]) / 255, green: Double(c[1]) / 255, blue: Double(c[2]) / 255)
            )
            .overlay(Circle().stroke(chosen ? gold : .gray, lineWidth: chosen ? 3 : 1))
            .frame(width: 34, height: 34).stageSquare()
          }.accessibilityLabel("Color " + String(i + 1)).accessibilityAddTraits(
            chosen ? .isSelected : [])
        }
        Button {
          band.dye(channel, index: nil)
        } label: {
          Text("Auto").font(.stage(.badge)).stageSquare()
        }.accessibilityAddTraits(band.current.swatches[channel] == nil ? .isSelected : [])
      }.padding(.vertical, 6)
    }
  }

  private var toolbar: some View {
    HStack(spacing: 0) {
      forGender("female")
      forGender("male")
      Button {
        band.enhanced.toggle()
        Sound.shared.play("UI_Check_Box")
      } label: {
        Text(band.enhanced ? "HD ON" : "HD OFF").foregroundStyle(band.enhanced ? gold : .white)
          .frame(width: 80, height: 46).contentShape(Rectangle())
      }.accessibilityLabel("Enhanced graphics")
        .accessibilityValue(band.enhanced ? "On" : "Off")
      Button {
        band.current = Costume()
        resetCamera()
        Sound.shared.play("UI_Back_01")
      } label: {
        Text("RESET").foregroundStyle(StageInk.silver)
          .frame(width: 80, height: 46).contentShape(Rectangle())
      }.accessibilityLabel("RESET")
    }.font(.stage(.badge)).background(StageDock(count: 4))
  }
  private func forGender(_ gender: String) -> some View {
    Button {
      band.gender = gender
      Sound.shared.play("AvatarEd_GenFoley_Select")
    } label: {
      Text(gender.uppercased()).foregroundStyle(band.gender == gender ? gold : .white)
        .frame(width: 80, height: 46).contentShape(Rectangle())
    }.accessibilityLabel(gender.capitalized).accessibilityAddTraits(band.gender == gender ? .isSelected : [])
  }
}
