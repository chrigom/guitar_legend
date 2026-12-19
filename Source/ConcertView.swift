import MetalKit
import SwiftUI

private final class FrameDrawer: NSObject, MTKViewDelegate {
  var frame: ConcertFrame
  init(_ frame: ConcertFrame) { self.frame = frame }
  func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
  func draw(in view: MTKView) {
    #if DEBUG
      let begin = FrameProfiler.enabled ? ProcessInfo.processInfo.systemUptime : 0
    #endif
    guard let artist = ArtistMetal.shared, let pass = view.currentRenderPassDescriptor,
      let drawable = view.currentDrawable,
      let command = artist.render(
        pass, style: frame.style, camera: frame.camera, action: frame.action)
    else { return }
    #if DEBUG
      if FrameProfiler.enabled {
        FrameProfiler.shared.add("encode", ProcessInfo.processInfo.systemUptime - begin)
        command.addCompletedHandler { @Sendable buffer in
          FrameProfiler.shared.add("gpu", buffer.gpuEndTime - buffer.gpuStartTime)
        }
        #if !targetEnvironment(simulator)
          drawable.addPresentedHandler { @Sendable frame in
            FrameProfiler.shared.frame("display", frame.presentedTime)
          }
        #endif
      }
    #endif
    command.present(drawable)
    command.commit()
  }
}

#if os(iOS)
  private typealias PlatformView = UIViewRepresentable
#else
  private typealias PlatformView = NSViewRepresentable
#endif

private struct ConcertSurface: PlatformView {
  let frame: ConcertFrame
  func makeCoordinator() -> FrameDrawer { FrameDrawer(frame) }
  private func metalView(_ context: Context) -> MTKView {
    let v = MTKView(frame: .zero, device: ArtistMetal.shared?.device)
    v.colorPixelFormat = .bgra8Unorm
    v.sampleCount = ArtistMetal.shared?.sampleCount ?? 1
    v.depthStencilPixelFormat = .depth32Float
    v.clearColor = MTLClearColorMake(0.007, 0.005, 0.003, 1)
    v.framebufferOnly = true
    v.isPaused = true
    v.enableSetNeedsDisplay = true
    v.delegate = context.coordinator
    return v
  }
  #if os(iOS)
    func makeUIView(context: Context) -> MTKView { metalView(context) }
    func updateUIView(_ uiView: MTKView, context: Context) {
      context.coordinator.frame = frame
      uiView.setNeedsDisplay()
    }
  #else
    func makeNSView(context: Context) -> MTKView { metalView(context) }
    func updateNSView(_ nsView: MTKView, context: Context) {
      context.coordinator.frame = frame
      nsView.needsDisplay = true
    }
  #endif
}

struct LiveConcert: View {
  let frame: ConcertFrame
  var body: some View {
    if ArtistMetal.shared != nil {
      #if RENDER_STILLS
        GeometryReader { g in
          let w = max(1, Int(g.size.width * 2))
          let h = max(1, Int(g.size.height * 2))
          if let shot = ArtistMetal.shared?.image(
            style: frame.style, camera: frame.camera, action: frame.action, width: w, height: h)
          {
            Image(decorative: shot, scale: 2).resizable()
          }
        }
      #else
        ConcertSurface(frame: frame).allowsHitTesting(false).accessibilityHidden(true)
      #endif
    } else {
      AwardBackdrop(top: 0, bottom: 0)
    }
  }
}

struct LobbyStage: View {
  @Environment(\.scenePhase) private var phase
  @Environment(\.quietStage) var reduceMotion
  private let band = Band.shared
  private var gender: String { band.gender }
  let actionTime: Date
  let actionClip: String
  @State var started = Date()
  var body: some View {
    GeometryReader { g in
      let h = g.size.height
      TimelineView(.animation(minimumInterval: 1.0 / (actionClip.isEmpty ? 30 : 60), paused: phase != .active || reduceMotion))
      { clock in
        let now = clock.date
        let time = reduceMotion ? 0 : max(0, now.timeIntervalSince(started))
        let since = now.timeIntervalSince(actionTime)
        let camera = ArtistCamera.lobby(height: Float(h), seconds: Float(time))
        LiveConcert(
          frame: ConcertFrame(style: band.style(), camera: camera, action: movement(time, since))
        )
        .overlay { Lights(height: h, time: time, camera: camera) }
        .overlay(alignment: .top) {
          LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(
            height: max(44, (h - 480) * 0.45)
          ).opacity(0.55)
        }
      }
    }.allowsHitTesting(false)
  }
  func movement(_ time: Double, _ elapsed: Double) -> Performance {
    .lobby(
      gender: gender, clip: actionClip, time: time, elapsed: elapsed, reduceMotion: reduceMotion)
  }

  private struct Lights: View {
    let height: CGFloat
    let time: Double
    let camera: ArtistCamera
    var body: some View {
      Canvas { context, size in
        context.blendMode = .plusLighter
        let zoom = Double(camera.zoom) / 270
        let y = height * 0.5 - 168 * zoom - Double(1.19 - camera.center.z) * 170
        for (i, origin) in [53.0, 191, 298].enumerated() {
          let cx = 160 + (origin - 160) * zoom
          let brightness = 0.9 + cos(time * 2.7 + Double(i) * 2.1) * 0.08
          let p = CGPoint(x: cx, y: y)
          context.fill(
            Path(ellipseIn: CGRect(x: cx - 65, y: y - 65, width: 130, height: 130)),
            with: .radialGradient(
              Gradient(stops: [
                .init(color: .white, location: 0),
                .init(
                  color: Color(red: 1, green: 0.9, blue: 0.57).opacity(brightness), location: 0.12),
                .init(
                  color: Color(red: 0.95, green: 0.68, blue: 0.19).opacity(0.53 * brightness),
                  location: 0.3),
                .init(color: .orange.opacity(0), location: 1),
              ]), center: p, startRadius: 0, endRadius: 65))
        }
      }.allowsHitTesting(false)
    }
  }
}

struct PlayBackdrop: View {
  let game: Session
  let round: RoundState
  let lift: CGFloat
  private let band = Band.shared
  private var gender: String { band.gender }
  @Environment(\.quietStage) var reduceMotion

  var body: some View {
    GeometryReader { geo in
      let k = max(1, geo.size.width) / 320
      let backdrop = FretLayout.Backdrop(geo.size.height / k, lift: lift)
      LiveConcert(frame: performance(shift: backdrop.shift))
        .frame(width: geo.size.width, height: backdrop.height * k)
        .overlay {
          if !reduceMotion {
            StageLights(time: Double(round.lastTime) / 1000, powered: round.powered).opacity(0.6)
          }
        }
        .clipped()
    }
  }
  private func performance(shift: Float) -> ConcertFrame {
    let style = band.style(bass: game.index >= 4)
    var frame = game.show.frame(round, part: game.index, style: style, reduceMotion: reduceMotion)
    frame.camera.verticalShift = shift
    return frame
  }
}
