import AVFoundation
import Foundation
import Synchronization

// Only the song is filtered on a missed note. The crowd, whammy and
// feedback voices have an independent mixer.
protocol SongPlayback: AnyObject {
  var isPlaying: Bool { get }
  func positionSample() -> (playing: Bool, seconds: TimeInterval)
  var duration: TimeInterval { get }
  var currentTime: TimeInterval { get set }
  var deviceCurrentTime: TimeInterval { get }
  var volume: Float { get set }
  @discardableResult func prepareToPlay() -> Bool
  @discardableResult func play() -> Bool
  @discardableResult func play(atTime time: TimeInterval) -> Bool
  func pause()
  func stop()
  func setFiltered(_ enabled: Bool)
}

// A route that cannot start the engine can still play the prepared music stream.
extension AVAudioPlayer: SongPlayback {
  func setFiltered(_ enabled: Bool) {}
  func positionSample() -> (playing: Bool, seconds: TimeInterval) {
    (isPlaying, currentTime)
  }
}

final class TrackPlayer: SongPlayback {
  private let file: AVAudioFile
  private let engine: AVAudioEngine
  private let node = AVAudioPlayerNode()
  private let filter: AVAudioUnitEQ
  private let rate: Double
  let duration: TimeInterval
  private var offset: AVAudioFramePosition = 0
  private var queued = false
  private var launched = false
  private var frozen: TimeInterval = 0
  // Core Audio can reset the node's sample time before announcing an
  // output change. Keep the last observed position for that transition.
  // AudioCursor drains its reader before any seek, pause or restart.
  private let positionLock = NSLock()
  private var lastRendered: TimeInterval = 0
  private var expected: TimeInterval = 0
  private var renderStart: AVAudioFramePosition = 0
  private var graphRate = 0.0
  // A hard bypass jumps in phase and freezes the EQ's delay lines.
  // Keep the dry and filtered branches sample-aligned and let Core Audio
  // ramp complementary input gains on its own sample clock.
  private struct Blend {
    let dry, wet: AUParameter
    let schedule: AUScheduleParameterBlock
    let frames: AUAudioFrameCount

    init(_ unit: borrowing AUAudioUnit, rate: Double) throws {
      guard let tree = unit.parameterTree,
        let a = tree.parameter(
          withID: kMultiChannelMixerParam_Volume, scope: kAudioUnitScope_Input, element: 0),
        let b = tree.parameter(
          withID: kMultiChannelMixerParam_Volume, scope: kAudioUnitScope_Input, element: 1),
        a.flags.contains(.flag_CanRamp), b.flags.contains(.flag_CanRamp)
      else { throw Failure.format }
      dry = a
      wet = b
      schedule = unit.scheduleParameterBlock
      frames = AUAudioFrameCount((0.008 * rate).rounded())
    }

    func apply(_ enabled: Bool, moving: Bool) {
      let mix: Float = enabled ? 1 : 0
      if moving {
        schedule(AUEventSampleTimeImmediate, frames, dry.address, 1 - mix)
        schedule(AUEventSampleTimeImmediate, frames, wet.address, mix)
      } else {
        dry.value = 1 - mix
        wet.value = mix
      }
    }
  }
  private var blend: Blend?
  private var filtered = false
  #if DEBUG
    // Sample the applied audio unit itself, independently of the score.
    var filterActive: Bool { (blend?.wet.value ?? 0) > 0.5 }
  #endif

  enum Failure: Error { case format, start }

  init(url: URL, bass: Bool, engine: AVAudioEngine = AVAudioEngine()) throws {
    self.engine = engine
    file = try AVAudioFile(forReading: url)
    rate = file.processingFormat.sampleRate
    guard rate > 0, file.length > 0, file.length <= Int64(UInt32.max),
      file.processingFormat.channelCount > 0
    else { throw Failure.format }
    duration = Double(file.length) / rate
    // 0xa3c58–0xa3c90. Guitar uses the 0x453b8000 default (0x48798).
    // Only the bass cutoffs are overridden in SystemData.
    filter = AVAudioUnitEQ(numberOfBands: bass ? 2 : 1)
    let low = filter.bands[0]
    low.filterType = .lowPass
    low.frequency = bass ? 3200 : 3000
    low.bypass = false
    if bass {
      let high = filter.bands[1]
      high.filterType = .highPass
      high.frequency = 400
      high.bypass = false
    }
    filter.bypass = false
    engine.attach(node)
    engine.attach(filter)
    guard prepareToPlay() else { throw Failure.start }
  }
  private func configureOutput() throws {
    let device = engine.outputNode.outputFormat(forBus: 0)
    // Keep host timestamps and player sample positions on one time base.
    // Playing 44.1 kHz through a 48 kHz mixer with 256-frame callbacks
    // can otherwise advance the node clock by 236 instead of 235.2
    // source samples per buffer. Schedule segments in *file* frames.
    guard device.sampleRate > 0,
      let format = AVAudioFormat(
        standardFormatWithSampleRate: device.sampleRate,
        channels: file.processingFormat.channelCount)
    else { throw Failure.format }
    if graphRate == device.sampleRate { return }
    if graphRate > 0 {
      blend = nil
      engine.disconnectNodeOutput(node)
      engine.disconnectNodeOutput(filter)
    }
    let mixer = engine.mainMixerNode
    let paths = [
      AVAudioConnectionPoint(node: mixer, bus: 0), AVAudioConnectionPoint(node: filter, bus: 0),
    ]
    #if compiler(>=6.4)
      if #available(iOS 27, macOS 27, *) {
        try engine.connectNode(node, to: paths, fromBus: 0, format: format)
        try engine.connectNode(filter, to: mixer, fromBus: 0, toBus: 1, format: format)
        blend = try mixer.withAUAudioUnit { try Blend($0, rate: device.sampleRate) }
      } else {
        engine.connect(node, to: paths, fromBus: 0, format: format)
        engine.connect(filter, to: mixer, fromBus: 0, toBus: 1, format: format)
        blend = try Blend(mixer.auAudioUnit, rate: device.sampleRate)
      }
    #else
      engine.connect(node, to: paths, fromBus: 0, format: format)
      engine.connect(filter, to: mixer, fromBus: 0, toBus: 1, format: format)
      blend = try Blend(mixer.auAudioUnit, rate: device.sampleRate)
    #endif
    graphRate = device.sampleRate
    engine.prepare()
  }

  func setFiltered(_ enabled: Bool) {
    guard filtered != enabled else { return }
    filtered = enabled
    blend?.apply(enabled, moving: launched && engine.isRunning)
  }
  var volume: Float {
    get { engine.mainMixerNode.outputVolume }
    set { engine.mainMixerNode.outputVolume = min(1, max(0, newValue)) }
  }
  var deviceCurrentTime: TimeInterval {
    AVAudioTime.seconds(forHostTime: mach_absolute_time())
  }
  var currentTime: TimeInterval {
    get {
      guard launched else { return frozen }
      guard engine.isRunning else { return positionLock.withLock { lastRendered } }
      // A render timestamp describes the start of the submitted buffer.
      // Bring it to the observation instant, not the next display frame.
      let now = deviceCurrentTime
      let estimate = max(frozen, now - expected)
      if engine.isInManualRenderingMode && engine.manualRenderingSampleTime == renderStart {
        return frozen
      }
      guard let render = node.lastRenderTime, render.isSampleTimeValid || render.isHostTimeValid,
        !render.isHostTimeValid || engine.isInManualRenderingMode
          || AVAudioTime.seconds(forHostTime: render.hostTime) >= expected + frozen,
        let playback = node.playerTime(forNodeTime: render), playback.isSampleTimeValid,
        playback.sampleRate > 0
      else {
        return engine.isInManualRenderingMode ? frozen : min(duration, estimate)
      }
      let rendered = Double(offset) / rate + Double(playback.sampleTime) / playback.sampleRate
      let correction =
        render.isHostTimeValid && !engine.isInManualRenderingMode
        ? now - AVAudioTime.seconds(forHostTime: render.hostTime) : 0
      let position = min(duration, max(frozen, rendered + correction))
      positionLock.withLock { lastRendered = position }
      return position
    }
    set {
      let restart = launched
      if queued { node.stop() }
      queued = false
      launched = false
      frozen = max(0, min(duration, newValue))
      if restart { play() }
    }
  }
  func positionSample() -> (playing: Bool, seconds: TimeInterval) {
    let seconds = currentTime
    return (launched && engine.isRunning && node.isPlaying && seconds < duration, seconds)
  }
  var isPlaying: Bool { positionSample().playing }
  @discardableResult func prepareToPlay() -> Bool {
    do {
      if !engine.isRunning {
        node.stop()
        queued = false
        try configureOutput()
        blend?.apply(filtered, moving: false)
        try engine.start()
      }
      if !queued {
        offset = min(file.length, AVAudioFramePosition((frozen * rate).rounded()))
        guard file.length > offset else { return false }
        let count = AVAudioFrameCount(file.length - offset)
        node.scheduleSegment(file, startingFrame: offset, frameCount: count, at: nil)
        node.prepare(withFrameCount: min(count, 4096))
        queued = true
      }
      return true
    } catch { return false }
  }
  private func launch(_ time: AVAudioTime?, at instant: TimeInterval) -> Bool {
    guard !launched else { return true }
    guard prepareToPlay() else { return false }
    if engine.isInManualRenderingMode { renderStart = engine.manualRenderingSampleTime }
    #if compiler(>=6.4)
      if #available(iOS 27, macOS 27, *) {
        do { try node.playAudio(at: time) } catch { return false }
      } else {
        node.play(at: time)
      }
    #else
      node.play(at: time)
    #endif
    expected = instant - frozen
    positionLock.withLock { lastRendered = frozen }
    launched = true
    return true
  }
  @discardableResult func play() -> Bool { launch(nil, at: deviceCurrentTime) }
  @discardableResult func play(atTime time: TimeInterval) -> Bool {
    launch(AVAudioTime(hostTime: AVAudioTime.hostTime(forSeconds: time)), at: time)
  }
  func pause() {
    guard launched else { return }
    frozen = currentTime
    // node.pause() keeps the rendered end of the current output buffer.
    // Remember the audible sample instead and requeue from it on resume.
    node.stop()
    launched = false
    queued = false
  }
  func stop() {
    node.stop()
    engine.pause()
    launched = false
    queued = false
    frozen = 0
  }
  deinit { engine.stop() }
}

/// A single, owned audio graph crosses three isolation domains: UI transport
/// controls, the 25 Hz clock reader, and ordered mix changes. No AV object
/// escapes the lock. The 120 Hz drawable path reads only AudioCursor's mailbox.
final class SongPlayer: Sendable {
  // Preserve the order of consecutive hits/misses without waiting for
  // the effect parameter on the touch thread or queuing unrelated file I/O.
  private let changes = DispatchQueue(label: "local.guitarlegend.audio.tone", qos: .userInitiated)
  private let playback: Mutex<any SongPlayback>
  let duration: TimeInterval
  let hasFilter: Bool
  init(_ player: sending any SongPlayback) {
    duration = player.duration
    hasFilter = player is TrackPlayer
    playback = Mutex(player)
  }
  var isPlaying: Bool { playback.withLock { $0.isPlaying } }
  var deviceCurrentTime: TimeInterval { playback.withLock { $0.deviceCurrentTime } }
  var currentTime: TimeInterval {
    get { playback.withLock { $0.currentTime } }
    set { playback.withLock { $0.currentTime = newValue } }
  }
  var volume: Float {
    get { playback.withLock { $0.volume } }
    set { playback.withLock { $0.volume = newValue } }
  }
  func positionSample() -> (playing: Bool, seconds: TimeInterval) {
    playback.withLock { $0.positionSample() }
  }
  func prepareToPlay() -> Bool { playback.withLock { $0.prepareToPlay() } }
  func play() -> Bool { playback.withLock { $0.play() } }
  func play(atTime time: TimeInterval) -> Bool { playback.withLock { $0.play(atTime: time) } }
  func pause() { playback.withLock { $0.pause() } }
  func stop() { playback.withLock { $0.stop() } }
  func enqueueFilter(_ on: Bool) {
    changes.async { [weak self] in self?.playback.withLock { $0.setFiltered(on) } }
  }
  #if DEBUG
    var filterActive: Bool? { playback.withLock { ($0 as? TrackPlayer)?.filterActive } }
  #endif
}
