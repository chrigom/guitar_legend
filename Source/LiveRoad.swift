#if canImport(Metal)
  import SwiftUI
  import Metal
  import QuartzCore

  /// Input and the note highway keep their own cadence and native pixel size.
  /// Only the scenery has a separate resolution budget.
  struct PlayfieldQuality: Equatable, Sendable {
    let maxRate, stageRate: Int
    let conserve: Bool
    private let stageLimit: Int

    init(
      screenRate: Int = 60, lowPower: Bool = false,
      thermal: ProcessInfo.ThermalState = .nominal, quiet: Bool = false
    ) {
      conserve = lowPower || thermal == .serious || thermal == .critical
      let available = screenRate > 0 ? screenRate : 60
      maxRate = conserve ? min(available, 60) : available
      if thermal == .critical {
        stageRate = quiet ? 0 : 20
        stageLimit = 640
      } else if conserve {
        stageRate = quiet ? 0 : 30
        stageLimit = 840
      } else {
        stageRate = quiet ? 0 : 60
        stageLimit = thermal == .fair ? 1080 : 1440
      }
    }

    func stageWidth(_ native: Int) -> Int { min(native, stageLimit) }
    var animateLights: Bool { stageRate > 0 }
  }

  /// The highway is always native resolution. Reuse the stage between fast
  /// refreshes; a 60 Hz camera does not need another skinning pass for every
  /// 120 Hz touch frame. Colour and depth MSAA tiles stay on the GPU.
  @MainActor final class ConcertBuffer {
    let color: MTLTexture
    let backdrop: FretLayout.Backdrop
    private let cameraShift: Float
    private let pass = MTLRenderPassDescriptor()
    private var last: TimeInterval?
    private var frozen = false
    var ready: Bool { last != nil }

    init?(_ artist: ArtistMetal, width: Int, backdrop: FretLayout.Backdrop) {
      self.backdrop = backdrop
      guard width > 0 else { return nil }
      let scale = CGFloat(width) / 320
      let overlap = ScoreFrame.height - ScoreFrame.stageTop(pixelsWide: width)
      let height = max(1, Int(((backdrop.height + overlap) * scale).rounded(.up)))
      // The composited texture starts and ends on pixel boundaries. Keep the
      // camera's original optical centre despite that fractional padding.
      let original = backdrop.height * CGFloat(1 - backdrop.shift)
      cameraShift = 1 - Float((original + 2 * overlap) * scale / CGFloat(height))
      func attachment(_ format: MTLPixelFormat, _ sampled: Bool) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(
          pixelFormat: format, width: width, height: height, mipmapped: false)
        d.sampleCount = sampled ? 1 : artist.sampleCount
        d.textureType = d.sampleCount > 1 ? .type2DMultisample : .type2D
        d.usage = sampled ? [.shaderRead, .renderTarget] : .renderTarget
        #if targetEnvironment(simulator)
          d.storageMode = .private
        #else
          d.storageMode = !sampled && artist.device.supportsFamily(.apple1) ? .memoryless : .private
        #endif
        return artist.device.makeTexture(descriptor: d)
      }
      guard let output = attachment(.bgra8Unorm, true), let depth = attachment(.depth32Float, false)
      else { return nil }
      color = output
      let a = pass.colorAttachments[0]!
      if artist.sampleCount > 1 {
        guard let msaa = attachment(.bgra8Unorm, false) else { return nil }
        a.texture = msaa
        a.resolveTexture = output
        a.storeAction = .multisampleResolve
      } else {
        a.texture = output
        a.storeAction = .store
      }
      a.loadAction = .clear
      a.clearColor = MTLClearColorMake(0.007, 0.005, 0.003, 1)
      pass.depthAttachment.texture = depth
      pass.depthAttachment.loadAction = .clear
      pass.depthAttachment.storeAction = .dontCare
      pass.depthAttachment.clearDepth = 1
    }
    func draw(
      _ artist: ArtistMetal, at timestamp: TimeInterval, rate: Int, frame: () -> ConcertFrame
    ) -> MTLCommandBuffer? {
      // Quiet mode fixes the camera, pose and lighting. Reuse that texture
      // even while the score, strings and notes animate independently.
      if let last, frozen == (rate == 0) {
        if frozen || (timestamp >= last && timestamp - last < 1 / Double(rate) - 0.0015) {
          return nil
        }
      }
      var s = frame()
      s.camera.verticalShift = cameraShift
      guard let command = artist.render(pass, style: s.style, camera: s.camera, action: s.action)
      else { return nil }
      last = timestamp
      frozen = rate == 0
      return command
    }
  }

  #if os(iOS)
    typealias PlatformRoad = UIViewRepresentable
    typealias PlatformRoadView = UIView
  #else
    typealias PlatformRoad = NSViewRepresentable
    typealias PlatformRoadView = NSView
  #endif

  struct LiveRoad: PlatformRoad {
    @Environment(\.colorSchemeContrast) private var contrast
    let game: Session
    let focus: Bool
    let reduceMotion: Bool
    let renderer: RoadRenderer
    let playing: Bool
    let lift: CGFloat
    private func configure(_ view: RoadView) {
      view.fretLift = lift
      view.increasedContrast = contrast == .increased
      view.update(focus: focus, reduceMotion: reduceMotion, playing: playing)
    }
    #if os(iOS)
      func makeUIView(context: Context) -> RoadView { RoadView(game, renderer) }
      func updateUIView(_ view: RoadView, context: Context) { configure(view) }
      static func dismantleUIView(_ view: RoadView, coordinator: ()) { view.stop() }
    #else
      func makeNSView(context: Context) -> RoadView { RoadView(game, renderer) }
      func updateNSView(_ view: RoadView, context: Context) { configure(view) }
      static func dismantleNSView(_ view: RoadView, coordinator: ()) { view.stop() }
    #endif
  }

  // CAMetalLayer predates Sendable. Expose only its blocking swap-chain
  // operation to the worker. The main actor defers resizing while it runs,
  // and the drawable is transferred once, never shared across executors.
  private final class DrawableSource: @unchecked Sendable {
    private let layer: CAMetalLayer
    @MainActor init(_ layer: CAMetalLayer) { self.layer = layer }
    func acquire() -> sending CAMetalDrawable? { layer.nextDrawable() }
  }

  final class RoadView: PlatformRoadView {
    #if os(iOS)
      override class var layerClass: AnyClass { CAMetalLayer.self }
    #endif
    private var screen: CAMetalLayer { layer as! CAMetalLayer }
    private let game: Session, renderer: RoadRenderer
    private let artist: ArtistMetal
    private let style: ArtistStyle
    private var stage: ConcertBuffer?
    private let batch = RoadBatch()
    var fretLift: CGFloat = 0
    var increasedContrast = false
    private var link: CADisplayLink?
    private var presentation = PresentationClock()
    private var request = DrawableRequest()
    private lazy var source = DrawableSource(screen)
    private var surfaceSize = CGSize.zero
    private var deferredResize = false
    private var focus = false, reduceMotion = false
    private var quality = PlayfieldQuality()
    private var configured = false
    init(_ game: Session, _ renderer: RoadRenderer) {
      self.game = game
      self.renderer = renderer
      artist = ArtistMetal.shared!
      style = Band.shared.style(bass: game.index >= 4)
      super.init(frame: .zero)
      #if os(iOS)
        isUserInteractionEnabled = false
      #else
        layer = CAMetalLayer()
        wantsLayer = true
      #endif
      screen.device = artist.device
      screen.pixelFormat = .bgra8Unorm
      screen.isOpaque = true
      screen.framebufferOnly = true
      screen.maximumDrawableCount = 3
      let center = NotificationCenter.default
      center.addObserver(
        self, selector: #selector(powerChanged(_:)), name: .NSProcessInfoPowerStateDidChange,
        object: nil)
      center.addObserver(
        self, selector: #selector(powerChanged(_:)),
        name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
    }
    required init?(coder: NSCoder) { nil }
    #if os(iOS)
      private func requestLayout() { setNeedsLayout() }
      override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stop() } else { requestLayout() }
      }
      override func layoutSubviews() {
        super.layoutSubviews()
        layoutSurface()
      }
    #else
      private func requestLayout() { needsLayout = true }
      override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stop() } else { requestLayout() }
      }
      override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        requestLayout()
      }
      override func layout() {
        super.layout()
        layoutSurface()
      }
    #endif
    func stop() {
      link?.invalidate()
      link = nil
      presentation = PresentationClock()
      request.cancel()
      stage = nil
    }
    private func layoutSurface() {
      guard let window, bounds.width > 0, bounds.height > 0 else { return }
      #if os(iOS)
        let scale = window.windowScene?.screen.scale ?? traitCollection.displayScale
      #else
        let scale = window.backingScaleFactor
      #endif
      let size = CGSize(
        width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
      if surfaceSize != size || link == nil {
        if request.waiting {
          deferredResize = true
          request.cancel()
          return
        }
        surfaceSize = size
        screen.contentsScale = scale
        screen.drawableSize = size
        stage = nil
      }
      if link == nil {
        // A single display link drives the input surface and Metal.
        // On ProMotion hardware the previous Metal link could deliver 120
        // callbacks while the compositor discarded every second drawable.
        #if os(iOS)
          let driver = CADisplayLink(target: self, selector: #selector(displayFrame(_:)))
        #else
          let driver = displayLink(target: self, selector: #selector(displayFrame(_:)))
        #endif
        link = driver
        driver.add(to: .main, forMode: .common)
      }
      refreshPolicy()
    }
    // Power and thermal notifications can arrive on the posting thread.
    @objc nonisolated private func powerChanged(_ notification: Notification) {
      Task { @MainActor [weak self] in self?.refreshPolicy() }
    }

    private func refreshPolicy() {
      let power = ProcessInfo.processInfo
      #if os(iOS)
        let screenRate = window?.windowScene?.screen.maximumFramesPerSecond ?? 60
      #else
        let screenRate = window?.screen?.maximumFramesPerSecond ?? 60
      #endif
      let width = Int(surfaceSize.width)
      let next = PlayfieldQuality(screenRate: screenRate, lowPower: power.isLowPowerModeEnabled,
        thermal: power.thermalState, quiet: reduceMotion)
      if next.stageWidth(width) != quality.stageWidth(width) { stage = nil }
      quality = next
      let top = Float(quality.maxRate)
      link?.preferredFrameRateRange = CAFrameRateRange(
        minimum: min(80, top), maximum: top, preferred: top)
      if link != nil, width > 0, surfaceSize.height > 0 {
        renderer.prepare(batch, width: width, height: Int(surfaceSize.height), conserve: quality.conserve)
      }
      configure(playing: !game.paused && !game.done)
    }

    func update(focus: Bool, reduceMotion: Bool, playing: Bool) {
      if self.focus != focus { stage = nil }
      self.focus = focus
      if self.reduceMotion != reduceMotion {
        self.reduceMotion = reduceMotion
        refreshPolicy()
      } else {
        configure(playing: playing)
      }
    }

    private func configure(playing: Bool) {
      if !playing { request.cancel() }
      link?.isPaused = !playing
      if !focus, playing, link != nil, bounds.width > 0, bounds.height > 0 {
        let logical = 320 * bounds.height / bounds.width - ScoreFrame.height
        let backdrop = FretLayout.Backdrop(logical, lift: fretLift)
        // A paused slider drag must not reallocate the stage at every value.
        if stage?.backdrop != backdrop {
          let w = quality.stageWidth(Int(surfaceSize.width))
          stage = ConcertBuffer(artist, width: w, backdrop: backdrop)
          if stage == nil, w > 840 {
            stage = ConcertBuffer(artist, width: 840, backdrop: backdrop)
          }
        }
      }
      configured = true
    }

    @objc private func displayFrame(_ driver: CADisplayLink) {
      guard configured, !deferredResize, !game.paused, !game.done, bounds.width > 0,
        request.begin(at: driver.targetTimestamp) else { return }
      // Never wait for a drawable on the touch thread. No work is queued
      // on later ticks until the one pending request has been consumed.
      DispatchQueue.global(qos: .userInteractive).async { [source, weak self] in
        #if DEBUG
          let begin = FrameProfiler.enabled ? CACurrentMediaTime() : 0
        #endif
        let drawable = source.acquire()
        #if DEBUG
          if FrameProfiler.enabled {
            FrameProfiler.shared.add("drawableWait", CACurrentMediaTime() - begin)
          }
        #endif
        DispatchQueue.main.async { [weak self] in self?.consume(drawable) }
      }
    }

    private func consume(_ surface: CAMetalDrawable?) {
      let requested = request.finish()
      if deferredResize {
        deferredResize = false
        requestLayout()
        return
      }
      guard let target = requested, let drawable = surface, window != nil,
        link?.isPaused == false, !game.paused, !game.done, bounds.width > 0 else { return }
      let stamp = presentation.predict(target)
      #if !targetEnvironment(simulator)
        if presentation.needsSample {
          drawable.addPresentedHandler { @Sendable [weak self] frame in
            let time = frame.presentedTime
            guard time > 0 else { return }
            DispatchQueue.main.async { [weak self] in
              self?.presentation.observe(target: target, presented: time)
            }
          }
        }
      #endif
      draw(drawable, at: stamp)
    }

    private func draw(_ drawable: CAMetalDrawable, at stamp: TimeInterval) {
      #if DEBUG
        let begin = FrameProfiler.enabled ? CACurrentMediaTime() : 0
      #endif
      game.tick(presentAt: stamp)
      #if DEBUG
        let updated = FrameProfiler.enabled ? CACurrentMediaTime() : 0
      #endif
      guard !game.done, !game.paused else {
        link?.isPaused = true
        return
      }
      let elapsed = game.lead?.elapsed(at: stamp)
      let intro = game.lead?.phase == .intro ? elapsed : nil
      let draw = game.roadTime(at: stamp)
      let r = game.previewRound(at: draw)
      let height = 320 * bounds.height / bounds.width - ScoreFrame.height
      let rise = OpeningSweep.rise(intro, height: height, quiet: reduceMotion)
      let background = stage?.draw(artist, at: stamp, rate: quality.stageRate) {
        game.show.frame(r, part: game.index, style: style, reduceMotion: reduceMotion)
      }
      #if DEBUG
        let encodedStage = FrameProfiler.enabled ? CACurrentMediaTime() : 0
      #endif
      guard let command = background ?? artist.queue.makeCommandBuffer() else { return }
      let behind = stage?.ready == true ? stage?.color : nil
      batch.build(
        r, logicalHeight: height, projected: draw, rise: rise, background: behind != nil,
        lights: quality.animateLights, hidden: (intro ?? 4000) < 2000, lift: fretLift,
        reduceMotion: reduceMotion, increasedContrast: increasedContrast, intro: intro)
      if game.lead?.phase == .resume, let elapsed {
        batch.countdown(elapsed: elapsed, reduceMotion: reduceMotion)
      }
      var score = game.scoreMotion.sample(
        r, durationMS: game.durationMS, at: draw, quiet: reduceMotion)
      score.pausePressed = game.display.pausePressed
      batch.header(score, background: behind)
      renderer.encode(batch, background: behind, target: drawable.texture, command: command,
        conserve: quality.conserve)
      #if DEBUG
        if FrameProfiler.enabled {
          let stats = FrameProfiler.shared
          stats.add("input", updated - begin)
          stats.add("stageCPU", encodedStage - updated)
          stats.add("roadCPU", CACurrentMediaTime() - encodedStage)
          stats.add("refresh", Double(quality.maxRate) / 1000)
          stats.add("encode", CACurrentMediaTime() - begin)
          stats.frame("highway", stamp)
          if background != nil { stats.frame("stage", stamp) }
          command.addCompletedHandler { @Sendable buffer in
            stats.add("gpu", buffer.gpuEndTime - buffer.gpuStartTime)
          }
          #if !targetEnvironment(simulator)
            drawable.addPresentedHandler { @Sendable frame in
              stats.presented(at: frame.presentedTime)
            }
          #endif
        }
      #endif
      command.present(drawable)
      command.commit()

      // Metal draws the entire playfield, including the score. Publish just
      // the changing values needed by the accessible SwiftUI controls.
      game.updateDisplay(at: stamp)
    }
  }
#endif
