import Foundation
import simd

struct ConcertFrame {
  var style: ArtistStyle
  var camera: ArtistCamera
  var action: Performance
}

struct ArtistShot {
  var origin: SIMD3<Float>
  var orientation: simd_quatf
  var fov: Float
  var follow: String
}

struct DirectionLibrary: Decodable {
  struct Track: Decodable {
    let frames: [[Float]]
    let fov: Float
    let follow: String
    func sample(_ at: Float) -> ArtistShot {
      let t = max(0, min(1, at))
      var low = 0
      var high = frames.count - 1
      while high - low > 1 {
        let middle = (low + high) / 2
        if frames[middle][0] > t { high = middle } else { low = middle }
      }
      let a = frames[low]
      let b = frames[high]
      let p = SIMD3(a[1], a[2], a[3])
      let delta = SIMD3(b[1], b[2], b[3]) - p
      let alpha = max(0, min(1, (t - a[0]) / max(1e-6, b[0] - a[0])))
      let q1 = simd_quatf(ix: a[4], iy: a[5], iz: a[6], r: a[7])
      let q2 = simd_quatf(ix: b[4], iy: b[5], iz: b[6], r: b[7])
      return ArtistShot(
        origin: p + delta * alpha, orientation: simd_slerp(q1, q2, alpha).normalized, fov: fov,
        follow: follow.replacingOccurrences(of: "avatar.", with: ""))
    }
  }
  let cameras: [String: Track]
  let lights: [String: [String: [Float]]]
  static let shared: Self? = {
    guard let data = try? Data(contentsOf: resource("Concert/Direction.plist")) else { return nil }
    return try? PropertyListDecoder().decode(Self.self, from: data)
  }()
}

struct StageColors {
  let wash, spots: SIMD3<Float>
  var layers = SIMD4<Float>(-1, -1, 1, 0)
  init(_ values: [Float], layer: Int?) {
    if let layer { layers = SIMD4(Float(layer), Float(layer), 1, 0) }
    func color(_ i: Int) -> SIMD3<Float> { SIMD3(values[i], values[i + 1], values[i + 2]) }
    let ambient = color(0)
    let front = color(3)
    let back = color(6)
    let lamps = color(9) * 0.45 + color(12) * 0.35 + color(15) * 0.2
    wash = SIMD3(repeating: 0.23) + ambient * 0.49 + front * 0.17 + back * 0.74
    spots = SIMD3(repeating: 0.2) + lamps * 1.1 + front * 0.2
  }
  init(_ w: SIMD3<Float>, _ s: SIMD3<Float>) {
    wash = w
    spots = s
  }
  func mixed(_ b: Self, fraction: Float) -> Self {
    let f = max(0, min(1, fraction))
    var result = Self(wash + (b.wash - wash) * f, spots + (b.spots - spots) * f)
    result.layers = SIMD4(layers.y, b.layers.y, f, 0)
    return result
  }
  static let neutral = Self([0.93, 0.87, 1.04], [0.92, 0.85, 1.02])
}

struct SongShow: Sendable {
  typealias Cue = ShowEvents.Cue
  // Decode the camera and lighting library during song preparation.
  // The first drawable has the same frame budget as every other frame.
  private let direction = DirectionLibrary.shared
  let venues: [String]
  let poses, cameras, lights, sections: [Cue]
  // Four spellings occur in the supplied section files. The final event
  // bounds play, while the audio often includes several seconds of outro.
  var songEnd: Int? {
    guard let last = sections.last else { return nil }
    switch last.key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "end song", "end", "out": return last.time
    default: return nil
    }
  }
  var pyro: [Int] = []
  var colors: [Cue] = []
  init(_ events: ShowEvents) {
    venues = events.venues
    poses = events.poses
    cameras = events.cameras
    lights = events.lights
    sections = events.sections
    prepareLighting()
  }
  static func load(_ id: String) throws -> Self {
    try Self(ScoreArchive(url: resource(id + ".score", "Music")).timeline())
  }

  private mutating func prepareLighting() {
    // The handheld charts contain bursts of very fast strobe events.
    // Keep the cue times but soften the wash and prevent rapid full-screen flashes.
    for cue in lights {
      if cue.key == "light_pyroevent" {
        pyro.append(cue.time)
        continue
      }
      if let last = colors.last, cue.time - last.time < 340 { continue }
      colors.append(cue)
    }
  }

  func venue(_ part: Int) -> String {
    guard !venues.isEmpty else { return "redx" }  // Venues.igx gameplayDefault
    return venues[(part / 4) % venues.count]
  }

  private typealias PowerSequence = RoundState.PowerSequence
  func lighting(_ time: Int, venue: String, activation: Int?) -> StageColors {
    guard let bank = direction?.lights[venue] else { return .neutral }
    func preset(_ key: String) -> StageColors {
      guard let data = bank[key], data.count == 18 else { return .neutral }
      return StageColors(data, layer: VenueLighting.catalog[venue]?.layers[key])
    }
    if let activation, time >= activation {
      // SpecialSlideshowLooks starts on 01 and then visits 01...04 in
      // step with the shutter. 0x41928 picks a random look every 2 s
      // afterwards. Hashing one interval keeps every frame in it stable.
      func look(_ index: Int) -> StageColors { preset("light_mood_starpower0" + String(index + 1)) }
      let elapsed = time - activation
      if elapsed < PowerSequence.end {
        return look(max(0, elapsed - PowerSequence.intro) / PowerSequence.poseDuration)
      }
      let post = elapsed - PowerSequence.end
      let step = post / PowerSequence.lightInterval
      let transition = post % PowerSequence.lightInterval
      func choice(_ index: Int) -> Int {
        guard index >= 0 else { return PowerSequence.poses - 1 }
        var hash = Hasher()
        hash.combine(activation)
        hash.combine(index)
        return Int(hash.finalize().magnitude % UInt(PowerSequence.poses))
      }
      let next = look(choice(step))
      guard transition < 280 else { return next }
      return look(choice(step - 1)).mixed(next, fraction: Float(transition) / 280)
    }
    guard let index = colors.latest(at: time) else { return preset("light_default") }
    let current = colors[index]
    let previous = index > 0 ? preset(colors[index - 1].key) : preset("light_default")
    return previous.mixed(preset(current.key), fraction: Float(time - current.time) / 280)
  }

  func frame(_ r: RoundState, part: Int, style: ArtistStyle, reduceMotion: Bool) -> ConcertFrame {
    let time = reduceMotion ? 0 : r.lastTime
    let venue = venue(part)
    let activation = (!reduceMotion && r.powered && r.activatedAt >= 0) ? r.activatedAt : nil
    let color = lighting(time, venue: venue, activation: activation)
    var camera = ArtistCamera(
      center: [0, 0, 1.19], zoom: 217, pitch: 0.08, distance: 2.2, light: color.wash,
      venue: venue, seconds: Float(time) * 0.001, accents: color.spots)
    camera.lightLayers = color.layers
    if !reduceMotion, let ignition = pyro.last(where: { $0 <= time }), time - ignition < 900 {
      let dt = Float(time - ignition) / 900
      camera.lightLayers.w = min(1, dt * 8) * (1 - dt)
    }
    if !reduceMotion, let index = cameras.latest(at: time) {
      let cue = cameras[index]
      let fraction = Float(time - cue.time) / Float(max(1, cue.length))
      camera.shot = direction?.cameras["all_" + cue.key]?.sample(fraction)
    }
    let performer = style.gender
    let prefix = String(performer.prefix(1)) + "_"
    let pace = (r.beats.count > 1 && r.beats[1] - r.beats[0] < 430) ? "fast" : "med"
    let introPrefix = prefix + "guitarist_" + pace + "_"
    let fallback = PoseSample(clip: prefix + "guitarist_med_idle01", seconds: Double(time) / 1000)
    if time < 0 && !reduceMotion {
      let f = max(0, min(1, Float(4000 + time) / 4000))
      camera.shot = direction?.cameras["all_intro"]?.sample(f)
      camera.seconds = Float(time + 4000) / 1000
      let action = Performance(
        main: PoseSample(clip: introPrefix + "intro01", seconds: Double(f) * 4, loops: false))
      return ConcertFrame(style: style, camera: camera, action: action)
    }
    if r.powered && !reduceMotion && r.activatedAt >= 0 {
      // AnimationData contains three banks of four 1,200 ms poses. The
      // snapshots are taken using each pose's matching Star_shot camera.
      let elapsed = time - r.activatedAt
      let bank = max(0, r.activationCount - 1) % 3
      if elapsed >= 0 && elapsed < PowerSequence.intro {
        camera.shot = direction?.cameras["all_star_intro_01"]?.sample(
          Float(elapsed) / Float(PowerSequence.intro))
        let clip = introPrefix + "starpower0" + String(bank + 1)
        let action = Performance(
          main: PoseSample(clip: clip, seconds: Double(elapsed) / 1000, loops: false))
        return ConcertFrame(style: style, camera: camera, action: action)
      }
      if let slide = r.powerSlide {
        camera.shot = direction?.cameras["all_star_shot_0" + String(slide + 1)]?
          .sample(0)
        let clip = introPrefix + "starpowerslideshow" + String(format: "%02d", bank * 4 + slide + 1)
        let action = Performance(main: PoseSample(clip: clip, seconds: 0, loops: false))
        return ConcertFrame(style: style, camera: camera, action: action)
      }
    }
    func motion(_ item: Cue?, at sampleTime: Int) -> PoseSample {
      let idle = PoseSample(clip: fallback.clip, seconds: Double(sampleTime) / 1000)
      guard let item else { return idle }
      let key = prefix + item.key
      guard let clip = ConcertModel.shared?.catalog.clips[key] else { return idle }
      let elapsed = Double(max(0, sampleTime - item.time)) / 1000
      let ratio = item.length > 0 ? clip.duration * 1000 / Double(item.length) : 1
      let repeats =
        item.key.contains("idle") || item.key.contains("rockout") || item.key.contains("solo")
      return PoseSample(clip: key, seconds: elapsed * ratio, loops: repeats)
    }
    let index = poses.latest(at: time)
    let cue = index.map { poses[$0] }
    let start = cue?.time ?? 0
    let elapsed = time - start
    let next = (index ?? -1) + 1
    let duration = next < poses.count ? min(250, poses[next].time - start) : 250
    var action: Performance
    if !reduceMotion && elapsed < duration {
      let outgoing: PoseSample
      if start == 0 {
        outgoing = PoseSample(clip: introPrefix + "intro01", seconds: 4, loops: false)
      } else {
        outgoing = motion(index.flatMap { $0 > 0 ? poses[$0 - 1] : nil }, at: start)
      }
      action = .bridge(
        from: outgoing, to: motion(cue, at: start + duration),
        at: Float(elapsed) / Float(duration))
    } else {
      action = Performance(main: motion(cue, at: time))
    }
    if !reduceMotion {
      action.expression(performer, time: Double(time) / 1000, smiling: r.streak > 20)
      // Use the song's timeline for the left hand and the actual strike for
      // the picking hand. These clips affect only their recorded joints.
      if let i = r.notes.latest(at: time + 225) {
        let note = r.notes[i]
        let t = Double(time + 225 - note.time) / 1000
        let old = i > 0 ? r.notes[i - 1] : note
        func position(_ n: Note) -> Double {
          Double((n.mask * 3 + n.time / 3300) % 11) / 10 * 1.66
        }
        let fret = position(old) + (position(note) - position(old)) * min(1, max(0, t / 0.20))
        action.add("guitarneckposition", fret, weight: 0.58)
        let chord = "chord" + String(1 + ((note.mask - 1) % 13))
        action.add(chord, 0, weight: Float(max(0, t - 0.075) / 0.2))
      }
      // A new hit fades in over the previous stroke. Use the actual hit
      // history so that fast runs don't snap the wrist to a new start frame.
      var available: Float = 1
      for (index, hit) in r.effects.reversed().enumerated() {
        let age = time - hit.time
        if age >= 425 || available < 0.001 { break }
        guard age >= 0 else { continue }
        let u = min(1, Float(age) / 72)
        let attack = u * u * (3 - 2 * u)
        let fade = min(1, Float(425 - age) / 180)
        let key = (part < 4 ? "strum0" : "bass_strum0") + String(1 + max(0, r.hits - index) % 3)
        action.add(key, Double(age + 75) / 1000, weight: available * attack * fade)
        available *= 1 - attack
      }
    }
    return ConcertFrame(style: style, camera: camera, action: action)
  }
}

protocol TimedValue { var time: Int { get } }
extension Note: TimedValue {}
extension SongShow.Cue: TimedValue {}
extension Array where Element: TimedValue {
  func latest(at time: Int) -> Int? {
    var lo = 0
    var hi = count
    while lo < hi {
      let mid = (lo + hi) / 2
      if self[mid].time <= time { lo = mid + 1 } else { hi = mid }
    }
    return lo == 0 ? nil : lo - 1
  }
}
