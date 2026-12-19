import ImageIO
import MetalKit
import SwiftUI

struct PhotoBooth: View {
  private let band = Band.shared
  @State private var pose = 1
  @State private var zoom = 0.0
  @State private var yaw: Float = 0
  @GestureState private var drag: CGFloat = 0
  @State private var bass = false
  @State private var shot: CGImage?
  @State private var saved = false
  @State private var error = ""
  private var frame: ConcertFrame {
    let clip = band.gender + "_avatar_pose_" + String(format: "%02d", pose)
    let duration = ConcertModel.shared?.catalog.clips[clip]?.duration ?? 0
    let camera = ArtistCamera(
      center: [0, 0, 1.04 + Float(zoom) * 0.45], zoom: 183 + 374 * Float(zoom),
      yaw: yaw + Float(drag) * 0.01,
      pitch: -0.06, distance: 2.6)
    return ConcertFrame(
      style: band.style(bass: bass), camera: camera,
      action: Performance(main: PoseSample(clip: clip, seconds: duration * 0.5, loops: false)))
  }
  static func url() throws -> URL {
    #if DEBUG
      if CommandLine.arguments.contains("--test-wardrobe") {
        return FileManager.default.temporaryDirectory.appendingPathComponent("TestBandPhoto.png")
      }
    #endif
    let dir = try FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
    ).appendingPathComponent("GuitarLegend", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("BandPhoto.png")
  }
  private func next(_ direction: Int) {
    pose = (pose - 1 + direction + 13) % 13 + 1
    Sound.shared.play("Photobooth_Select")
  }
  private func capture() {
    let f = frame
    shot = ArtistMetal.shared?.image(
      style: f.style, camera: f.camera, action: f.action, width: 960, height: 1200)
    error = shot == nil ? "No camera image available" : ""
    saved = false
    Sound.shared.play("Photobooth_Camera_Shot")
  }
  private func accept() {
    guard let shot else { return }
    let bytes = NSMutableData()
    guard let dst = CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil) else {
      error = "Unable to prepare photo"
      return
    }
    CGImageDestinationAddImage(dst, shot, nil)
    guard CGImageDestinationFinalize(dst) else {
      error = "Unable to encode photo"
      return
    }
    do {
      try (bytes as Data).write(to: try Self.url(), options: .atomic)
      Sound.shared.play("UI_Check_Box")
      saved = true
    } catch { self.error = error.localizedDescription }
  }
  private var preview: some View {
    GeometryReader { geo in
      // Match the saved 960 × 1200 frame after the controls take their space.
      let width = min(geo.size.width, geo.size.height * 0.8)
      Group {
        if let shot {
          Image(decorative: shot, scale: 3).resizable()
        } else {
          LiveConcert(frame: frame).contentShape(Rectangle()).gesture(
            DragGesture().updating($drag) { v, s, _ in s = v.translation.width }
              .onEnded { v in yaw += Float(v.translation.width) * 0.01 })
            .accessibilityElement(children: .ignore).accessibilityLabel("Rotate musician")
            .accessibilityAdjustableAction { direction in
              yaw += direction == .increment ? .pi / 12 : -.pi / 12
            }
        }
      }
      .frame(width: width, height: width * 1.25)
      .overlay(Rectangle().strokeBorder(.white.opacity(0.25), lineWidth: 1)).clipped()
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private var poseControls: some View {
    HStack(spacing: 6) {
      Button("Previous pose") { next(-1) }
        .buttonStyle(GlyphButtonStyle(glyph: .back, side: StageMetrics.minimumTarget))
        .accessibilityLabel("Previous pose")
      Text("POSE " + String(pose) + " / 13").font(.stage(.control)).monospacedDigit()
        .frame(maxWidth: .infinity)
      Button("Next pose") { next(1) }
        .buttonStyle(GlyphButtonStyle(glyph: .back, mirrored: true, side: StageMetrics.minimumTarget))
        .accessibilityLabel("Next pose")
      Button { bass.toggle() } label: {
        Text(bass ? "BASS" : "GUITAR").font(.stage(.secondaryControl)).foregroundStyle(gold)
          .frame(width: 76, height: StageMetrics.minimumTarget).contentShape(Rectangle())
      }
    }.padding(.horizontal, 10).selectionFeedback(pose)
  }

  var body: some View {
    VStack(spacing: 6) {
      preview
      if shot == nil {
        poseControls
        Slider(value: $zoom, in: 0...1).tint(StageInk.amber)
          .frame(minHeight: StageMetrics.minimumTarget).padding(.horizontal, StageMetrics.inset)
          .accessibilityLabel("Zoom")
        Button("TAKE PHOTO", systemImage: "camera.fill", action: capture)
          .buttonStyle(StageActionStyle()).padding(.horizontal, 16)
      } else {
        Text(saved ? "Saved to this game" : "Use as your band photo?")
          .foregroundStyle(gold).font(.stage(.control)).padding(.vertical, 8)
        StageButtonGroup {
          Button("RETAKE", systemImage: "camera.rotate") {
            shot = nil
            error = ""
            saved = false
          }.buttonStyle(StageActionStyle(primary: false)).accessibilityLabel("RETAKE")
          if !saved {
            Button("SAVE", action: accept).buttonStyle(StageActionStyle())
          }
        }.padding(.horizontal, 16)
      }
    }
    .padding(.vertical, 12).background(ConsoleBackdrop())
    .alert("Photo unavailable", isPresented: Binding(
      get: { !error.isEmpty }, set: { if !$0 { error = "" } }
    )) { Button("OK") { error = "" } } message: { Text(error) }
  }
}
