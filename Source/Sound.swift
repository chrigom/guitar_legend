import AVFoundation
import Accelerate
import Foundation
import Synchronization

enum Soundtrack: Equatable {
  case none, menu, crowd
  case preview(SongPreview)
}

// Preparing an AVAudioPlayer can synchronously activate the audio session.
// Finish all file I/O and activation here before handing it to the UI.
actor AudioPreparation {
  static let shared = AudioPreparation()
  private var initialized = false
  func configure() {
    guard !initialized else { return }
    #if os(iOS)
      do { try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default) } catch {
        print("Audio session", error)
        return
      }
    #endif
    initialized = true
  }
  func effects(gain: Float) throws -> sending EffectRack {
    configure()
    return try EffectRack(effects: gain)
  }

  private var libraryAudio: (@Sendable (String) throws -> Data)?
  func registerLibrary(_ audio: @escaping @Sendable (String) throws -> Data) {
    libraryAudio = audio
  }
  func prepareBed(_ track: Soundtrack, _ candidates: [SongPreview])
    -> sending (player: AVAudioPlayer, end: TimeInterval?, id: String?)?
  {
    configure()
    if track == .crowd, let player = try? AudioPreparation.player("Crowd.m4a") {
      player.numberOfLoops = -1
      return (player, nil, nil)
    }
    for sample in candidates {
      let source: AVAudioPlayer?
      #if LOCAL_RESOURCES
        source = try? AudioPreparation.player(sample.id + ".m4a", folder: "Music")
      #else
        guard let libraryAudio else { return nil }
        source = try? AVAudioPlayer(data: libraryAudio(sample.id))
        guard source?.prepareToPlay() == true else { continue }
      #endif
      guard let player = source,
        let range = sample.interval(duration: player.duration)
      else { continue }
      player.currentTime = range.lowerBound
      return (player, range.upperBound, sample.id)
    }
    return nil
  }
  static func player(_ file: String, folder: String = "Art") throws -> AVAudioPlayer {
    let player = try AVAudioPlayer(contentsOf: resource(file, folder))
    guard player.prepareToPlay() else { throw CocoaError(.fileReadCorruptFile) }
    return player
  }
}

import os
enum LocalMusic {
  private static let items = OSAllocatedUnfairLock(initialState: [Song]())
  static func set(_ songs: [Song]) { items.withLock { $0 = songs } }
  static var songs: [Song] {
    #if LOCAL_RESOURCES
      return fixtures
    #else
      return items.withLock { $0 }
    #endif
  }
  #if LOCAL_RESOURCES
  private static let fixtures: [Song] = {
    do {
      return try ScoreArchive.catalog(in: resource("", "Music"))
    } catch {
      print("Song library", error)
      return []
    }
  }()
  #endif
}

enum EffectLoop: String {
  case whammy = "GP_Whammy_Loop"
  case counter = "PostGame_Counter_Loop"
  var fade: Double { self == .counter ? 0 : 0.5 }
  var level: Float {
    switch self {
    case .whammy: return 0.5
    case .counter: return 0.65
    }
  }
}

@MainActor final class Sound {
  static let shared = Sound()
  private var rack: EffectRack?
  private var clips: [String: AVAudioPlayer] = [:]
  private var priming = false
  private var earlyEffects = [String]()
  private var request = 0
  private var preparingBed = false
  private(set) var bed: AVAudioPlayer?
  private(set) var soundtrack: Soundtrack = .none
  private var previewEnd: TimeInterval?
  private(set) var previewPaused = false
  private var lastDemo: String?
  private var boundary: Task<Void, Never>?
  private var fadingCrowd: AVAudioPlayer?
  private var currentLoop: EffectLoop?
  private var audioObserver: NSObjectProtocol?
  // Keep the entire playback path warm for timing, including its loops.
  // Never rely on launch-domain preferences to silence a device profile.
  private let measuring = CommandLine.arguments.contains("--frame-profile")
  private func gain(_ key: String, fallback: Float) -> Float {
    if measuring { return 0 }
    let defaults = UserDefaults.standard
    guard defaults.object(forKey: key) != nil else { return fallback }
    return min(1, max(0, defaults.float(forKey: key)))
  }
  var music: Float { gain("musicGain", fallback: 0.38) }
  var previewVolume: Float { muted ? 0 : music }
  var effects: Float { gain("effectsGain", fallback: 0.8) }
  private var gain: Float { muted ? 0 : soundtrack == .crowd ? effects * 0.5 * 0.75 : music * 0.9 }
  func updateVolume() {
    bed?.volume = gain
    rack?.setVolume(effects)
    if let currentLoop { clips[currentLoop.rawValue]?.volume = effects * currentLoop.level }
  }
  private var suspended = false
  private let muted = CommandLine.arguments.contains("--silent-test")
  private init() {
    let prime = !muted
    priming = prime
    Task { [weak self] in
      guard prime else {
        await AudioPreparation.shared.configure()
        return
      }
      do {
        let prepared = try await AudioPreparation.shared.effects(gain: self?.effects ?? 0)
        self?.rack = prepared
        if let self { prepared.setVolume(self.effects) }
      } catch { print("Effect engine unavailable", error) }
      guard let self else { return }
      self.priming = false
      if self.suspended { self.rack?.suspend() }
      for clip in self.earlyEffects { self.play(clip) }
      self.earlyEffects.removeAll()
      if let pending = self.currentLoop {
        self.currentLoop = nil
        self.loop(pending, on: true)
      }
    }
    guard prime else { return }
    audioObserver = NotificationCenter.default.addObserver(
      forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main
    ) { [weak self] _ in
      Task { @MainActor [weak self] in
        guard let self, !self.suspended else { return }
        let previous = self.currentLoop
        self.currentLoop = nil
        self.rack?.stop()
        try? self.rack?.resume()
        if let previous { self.loop(previous, on: true) }
      }
    }
  }
  private lazy var fallbackBank = try? EffectBank(url: resource("Effects.bank", "Art"))
  private func load(_ file: String) -> AVAudioPlayer? {
    do {
      guard let fallbackBank else { return nil }
      let p = try AVAudioPlayer(data: fallbackBank.stream(file))
      guard p.prepareToPlay() else {
        print("Cannot prepare", file)
        return nil
      }
      return p
    } catch {
      print("Cannot play", file, error)
      return nil
    }
  }
  // Relative one-shot levels from sound_ui.igx and sound_notes.igx.
  nonisolated static func originalLevel(_ clip: String) -> Float {
    switch clip {
    case "UI_Back_01", "SP_Acquire_Full", "SP_PowerUp": return 0.5
    case "SP_Snapshot", "SP_SnapshotFinal": return 0.4
    default: return clip.hasPrefix("GP_Bad_Note_") ? 0.5 : 1
    }
  }
  // The short picks are about 3–4 dB louder than the ringing strings.
  // Match their perceived levels while retaining the original recordings.
  nonisolated static func oneShotGain(_ clip: String) -> Float {
    let trim: Float = switch clip {
    case "GP_Bad_Note_1": 0.72
    case "GP_Bad_Note_3", "GP_Bad_Note_6": 0.65
    case "GP_Bad_Note_5": 0.80
    default: 1
    }
    return 0.65 * originalLevel(clip) * trim
  }
  func play(_ clip: String) {
    if muted || suspended { return }
    if priming {
      if earlyEffects.count < 6 { earlyEffects.append(clip) }
      return
    }
    if let rack {
      rack.play(clip)
      return
    }
    // Audio routes without a usable mixer retain simple one-shot playback.
    if clips[clip] == nil { clips[clip] = load(clip) }
    guard let p = clips[clip] else { return }
    p.currentTime = 0
    p.volume = Self.oneShotGain(clip) * effects
    if !p.play() { print("Playback failed", clip) }
  }
  func background(_ track: Soundtrack) {
    guard soundtrack != track || (bed == nil && !preparingBed) else { return }
    stopBed(fadeCrowd: track != .none)
    soundtrack = track
    beginBed()
  }
  private func beginBed() {
    let selection = soundtrack
    let version = request
    let candidates: [SongPreview]
    switch soundtrack {
    case .none: return
    case .menu:
      // AspenAudioStreamer 0xa1b28: random song, excluding the previous
      // index if more than one is installed. Mode 3 uses its demo interval.
      let demos = LocalMusic.songs.map(\.preview)
      candidates = (demos.count > 1 ? demos.filter { $0.id != lastDemo } : demos).shuffled()
    case .crowd: candidates = []
    case .preview(let sample): candidates = [sample]
    }
    preparingBed = true
    Task { [weak self] in
      let result = await AudioPreparation.shared.prepareBed(selection, candidates)
      guard let self, self.request == version else { return }
      self.preparingBed = false
      guard let result else { return }
      self.bed = result.player
      self.previewEnd = result.end
      if selection == .menu { self.lastDemo = result.id }
      self.resumeBed()
    }
  }
  func previewPosition(_ sample: SongPreview) -> Double {
    guard soundtrack == .preview(sample), let player = bed,
      let span = sample.interval(duration: player.duration)
    else { return 0 }
    return max(
      0, min(1, (player.currentTime - span.lowerBound) / (span.upperBound - span.lowerBound)))
  }
  func pausePreview(_ paused: Bool, song: SongPreview) {
    guard soundtrack == .preview(song), paused != previewPaused else { return }
    previewPaused = paused
    if paused {
      boundary?.cancel()
      boundary = nil
      bed?.pause()
    } else {
      resumeBed()
    }
  }
  private func finishDemo(_ player: AVAudioPlayer) {
    guard player === bed, !suspended, !previewPaused else { return }
    // At the end of the fade, 0x2ca80 dispatches the same mode again.
    // Mode 4 keeps the selected definition, mode 3 rotates to another one.
    if case .preview(let sample) = soundtrack,
      let interval = sample.interval(duration: player.duration)
    {
      player.pause()
      player.currentTime = interval.lowerBound
      resumeBed()
    } else {
      stopBed()
      beginBed()
    }
  }
  private func stopCrowdFade() {
    fadingCrowd?.stop()
    fadingCrowd = nil
  }
  private func stopBed(fadeCrowd: Bool = false) {
    request &+= 1
    preparingBed = false
    boundary?.cancel()
    boundary = nil
    stopCrowdFade()
    if fadeCrowd, soundtrack == .crowd, let player = bed, player.isPlaying {
      fadingCrowd = player
      player.setVolume(0, fadeDuration: 0.50)
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.50) { [weak self, weak player] in
        if self?.fadingCrowd === player { self?.stopCrowdFade() }
      }
    } else {
      bed?.stop()
    }
    bed = nil
    previewEnd = nil
    previewPaused = false
  }
  private func resumeBed() {
    guard !suspended, !previewPaused, let player = bed, !player.isPlaying else { return }
    player.volume = 0
    guard player.play() else { return }
    guard let end = previewEnd else {
      player.setVolume(gain, fadeDuration: 0.5)
      return
    }
    player.setVolume(gain, fadeDuration: min(0.5, max(0, end - player.currentTime) / 3))
    scheduleBoundary(for: player, end: end)
  }
  // Use the playback clock, including after suspension. No timer survives a selection change.
  private func scheduleBoundary(for player: AVAudioPlayer, end: TimeInterval) {
    // A cold audio route can report isPlaying=false immediately after
    // accepting play(). Always return to the run loop before repeating.
    let remaining = max(0.01, end - player.currentTime)
    let fading = remaining <= 0.55
    if fading { player.setVolume(0, fadeDuration: remaining) }
    let version = request
    boundary = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(fading ? remaining : remaining - 0.5)) } catch {
        return
      }
      guard let self, self.request == version, let player = self.bed, !self.suspended,
        !self.previewPaused
      else {
        return
      }
      if !player.isPlaying || (fading && end - player.currentTime < 0.03) {
        self.finishDemo(player)
      } else {
        self.scheduleBoundary(for: player, end: end)
      }
    }
  }
  func setSuspended(_ value: Bool) {
    suspended = value
    if value {
      stopCrowdFade()
      boundary?.cancel()
      boundary = nil
      bed?.pause()
      stopEffects()
      rack?.suspend()
    } else {
      try? rack?.resume()
      resumeBed()
    }
  }
  func whammy(_ active: Bool) {
    loop(.whammy, on: active)
  }
  // The song and results screens never overlap, so they share the
  // same prewarmed player. A late stop only affects its own clip.
  func loop(_ clip: EffectLoop, on active: Bool) {
    guard !muted, !suspended, (currentLoop == clip) != active else { return }
    if active, let old = currentLoop { clips[old.rawValue]?.stop() }
    currentLoop = active ? clip : nil
    if priming { return }
    if let rack {
      rack.loop(clip, on: active, gain: clip.level, fade: clip.fade)
      return
    }
    let id = clip.rawValue
    if active {
      if clips[id] == nil { clips[id] = load(id) }
      guard let p = clips[id] else { return }
      p.numberOfLoops = -1
      if !p.isPlaying {
        p.volume = 0
        p.currentTime = 0
        p.play()
      }
      p.setVolume(effects * clip.level, fadeDuration: clip.fade)
    } else if let p = clips[id] {
      p.stop()
    }
  }
  func stopEffects() {
    earlyEffects.removeAll()
    rack?.stop()
    currentLoop = nil
    for p in clips.values { p.stop() }
  }
}
/// One render callback mixes the ten preloaded one-shots. The control thread
/// publishes clip indices and gain only. The render thread owns every cursor.
/// PCM storage stays immutable and alive as long as the source node does.
private final class EffectVoices: @unchecked Sendable {
  private struct Clip {
    let owner: AVAudioPCMBuffer
    let left: UnsafePointer<Float>
    let right: UnsafePointer<Float>
    let count: Int
  }
  private final class Voice {
    static let idle = -1
    static let stop = -2
    let request = Atomic<Int>(Voice.idle)
    var index = Voice.idle
    var offset = 0
  }
  private let clips: [Clip]
  private let indices: [String: Int]
  private let voices = (0..<10).map { _ in Voice() }
  private let gain: Atomic<UInt32>
  private var lastGain: Float
  private var next = 0

  init(_ buffers: [String: AVAudioPCMBuffer], level: Float) throws {
    var clips = [Clip]()
    var indices = [String: Int]()
    for (name, buffer) in buffers {
      guard let data = buffer.floatChannelData else { throw EffectRack.Failure.format }
      indices[name] = clips.count
      clips.append(
        Clip(
          owner: buffer, left: UnsafePointer(data[0]), right: UnsafePointer(data[1]),
          count: Int(buffer.frameLength)))
    }
    self.clips = clips
    self.indices = indices
    gain = Atomic(level.bitPattern)
    lastGain = level
  }

  func setVolume(_ value: Float) { gain.store(value.bitPattern, ordering: .relaxed) }
  func play(_ id: String) {
    guard let index = indices[id] else { return }
    voices[next].request.store(index, ordering: .releasing)
    next = (next + 1) % voices.count
  }
  func stop() {
    for voice in voices { voice.request.store(Voice.stop, ordering: .releasing) }
  }

  func render(
    _ silent: UnsafeMutablePointer<ObjCBool>, _ frames: Int,
    _ output: UnsafeMutablePointer<AudioBufferList>
  ) -> OSStatus {
    let buffers = UnsafeMutableAudioBufferListPointer(output)
    let bytes = frames * MemoryLayout<Float>.stride
    guard buffers.count == 2, buffers[0].mDataByteSize >= bytes, buffers[1].mDataByteSize >= bytes,
      let l = buffers[0].mData, let r = buffers[1].mData
    else {
      return kAudio_ParamError
    }
    let left = l.assumingMemoryBound(to: Float.self)
    let right = r.assumingMemoryBound(to: Float.self)
    let length = vDSP_Length(frames)
    vDSP_vclr(left, 1, length)
    vDSP_vclr(right, 1, length)
    var playing = false
    var continuing = false
    for voice in voices {
      // Only the latest request for a given voice matters. A stop supersedes
      // any pending start and a new strike may reuse that voice immediately.
      if voice.request.load(ordering: .relaxed) != Voice.idle {
        voice.index = voice.request.exchange(Voice.idle, ordering: .acquiring)
        voice.offset = 0
      }
      guard voice.index >= 0 else { continue }
      let clip = clips[voice.index]
      playing = true
      continuing = continuing || voice.offset != 0
      let n = min(frames, clip.count - voice.offset)
      vDSP_vadd(left, 1, clip.left + voice.offset, 1, left, 1, vDSP_Length(n))
      vDSP_vadd(right, 1, clip.right + voice.offset, 1, right, 1, vDSP_Length(n))
      voice.offset += n
      if voice.offset == clip.count { voice.index = Voice.idle }
    }
    var level = Float(bitPattern: gain.load(ordering: .relaxed))
    silent.pointee = ObjCBool(!playing || level == 0)
    defer { lastGain = level }
    guard playing else { return noErr }

    // A cold attack starts at the selected level, never the level of an
    // earlier sound. Smooth changes on ringing strings over at most 2.7 ms.
    var start = 0
    if continuing && frames > 0 && level != 0 && level != lastGain {
      start = min(128, frames)
      var step = (level - lastGain) / Float(start)
      vDSP_vrampmul2(left, right, 1, &lastGain, &step, left, right, 1, vDSP_Length(start))
    }
    if start < frames && level != 1 {
      let n = vDSP_Length(frames - start)
      vDSP_vsmul(left + start, 1, &level, left + start, 1, n)
      vDSP_vsmul(right + start, 1, &level, right + start, 1, n)
    }
    return noErr
  }
}

/// One running graph for gameplay and UI effects. Converting clips or seeking
/// individual AVAudioPlayers on the touch thread used to stall dense charts.
final class EffectRack {
  private let engine: AVAudioEngine
  private let voices: EffectVoices
  private let sustain = AVAudioPlayerNode()
  private let silence: AVAudioPCMBuffer
  private var masterGain: Float
  private var buffers = [String: AVAudioPCMBuffer]()
  private var loopGain: Float = 0 { didSet { sustain.volume = loopGain * masterGain } }
  private var envelope: Task<Void, Never>?
  private var looping: EffectLoop?
  private var scheduledLoop: EffectLoop?
  private var active = false

  enum Failure: Error {
    case format
  }
  init(engine: AVAudioEngine = AVAudioEngine(), effects: Float = 0.8) throws {
    self.engine = engine
    masterGain = effects
    guard let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2) else {
      throw Failure.format
    }
    // Keep the sustain player ready without running an idle loop.
    guard let silent = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1536) else {
      throw Failure.format
    }
    silent.frameLength = silent.frameCapacity
    for channel in 0..<2 {
      silent.floatChannelData![channel].initialize(repeating: 0, count: Int(silent.frameLength))
    }
    silence = silent
    let bank = try EffectBank(url: resource("Effects.bank", "Art"))
    buffers = try bank.makeBuffers(format: format)
    // Keep the original trim for every string independent of mixer volume.
    for (name, pcm) in buffers where EffectLoop(rawValue: name) == nil {
      guard let channels = pcm.floatChannelData else { throw Failure.format }
      var level = Sound.oneShotGain(name)
      for i in 0..<Int(format.channelCount) {
        vDSP_vsmul(channels[i], 1, &level, channels[i], 1, vDSP_Length(pcm.frameLength))
      }
    }
    let mixer = engine.mainMixerNode
    voices = try EffectVoices(buffers, level: effects)
    let strikes = AVAudioSourceNode(format: format) { [voices] silent, _, frames, list in
      voices.render(silent, Int(frames), list)
    }
    sustain.volume = 0
    for node: AVAudioNode in [strikes, sustain] {
      engine.attach(node)
      #if compiler(>=6.4)
        if #available(iOS 27, macOS 27, *) {
          try engine.connectNode(node, to: mixer, format: format)
        } else {
          engine.connect(node, to: mixer, format: format)
        }
      #else
        engine.connect(node, to: mixer, format: format)
      #endif
    }
    engine.prepare()
    try resume()
  }

  func resume() throws {
    if !engine.isRunning { try engine.start() }
    if !sustain.isPlaying {
      silenceLoop()
      start(sustain)
    }
    active = true
  }
  func suspend() {
    stop()
    engine.pause()
    active = false
  }
  private func start(_ node: AVAudioPlayerNode) {
    #if compiler(>=6.4)
      if #available(iOS 27, macOS 27, *) {
        do { try node.playAudio() } catch { print("Voice start", error) }
      } else {
        node.play()
      }
    #else
      node.play()
    #endif
  }
  func setVolume(_ value: Float) {
    guard masterGain != value else { return }
    masterGain = value
    voices.setVolume(value)
    sustain.volume = loopGain * value
  }
  func play(_ id: String) {
    guard active, masterGain > 0 else { return }
    voices.play(id)
  }
  @MainActor func whammy(_ on: Bool, gain: Float, fade: Double = 0.5) {
    loop(.whammy, on: on, gain: gain, fade: fade)
  }
  private func silenceLoop() {
    sustain.scheduleBuffer(silence, at: nil, options: .interrupts)
  }

  @MainActor func loop(_ clip: EffectLoop, on: Bool, gain: Float, fade: Double = 0.5) {
    guard active, (looping == clip) != on, let pcm = buffers[clip.rawValue] else { return }
    looping = on ? clip : nil
    envelope?.cancel()
    let node = sustain
    if on && (loopGain == 0 || scheduledLoop != clip) {
      if scheduledLoop != clip { loopGain = 0 }
      scheduledLoop = clip
      node.scheduleBuffer(pcm, at: nil, options: [.loops, .interrupts])
      if !node.isPlaying { start(node) }
    }
    let target: Float = on ? gain : 0
    guard fade > 0 else {
      loopGain = target
      if !on { node.scheduleBuffer(silence, at: nil, options: .interrupts) }
      return
    }
    let from = loopGain
    let began = ProcessInfo.processInfo.systemUptime
    envelope = Task { @MainActor [weak self] in
      while let self, !Task.isCancelled {
        let progress = min(1, Float((ProcessInfo.processInfo.systemUptime - began) / fade))
        self.loopGain = from + (target - from) * progress
        if progress >= 1 {
          if !on { self.silenceLoop() }
          return
        }
        try? await Task.sleep(for: .milliseconds(16))
      }
    }
  }
  func stop() {
    envelope?.cancel()
    envelope = nil
    looping = nil
    scheduledLoop = nil
    voices.stop()
    loopGain = 0
    if sustain.isPlaying { silenceLoop() }
  }
}
