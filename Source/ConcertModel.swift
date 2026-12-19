import Foundation
import simd

struct ConcertLibrary: Decodable {
  struct Rig: Decodable {
    let names: [String]
    let parents: [Int]
    let rest, inverse: [Float]
  }
  struct Clip: MotionDescriptor, Decodable {
    let frames: Int
    let duration: Double
    let joints: [String]
  }
  struct Mesh: Decodable {
    let texture: String
    let vertex, index, count: Int
  }
  struct Scenery: Decodable {
    let name, material, texture: String
    let vertex, index, count: Int
    let optic: String?
  }
  struct Fabric: Decodable {
    let width, height: Int
    let maskWidth, maskHeight: Int?
  }
  let rigs: [String: Rig]
  let clips: [String: Clip]
  let parts: [String: [Mesh]]
  let stages: [String: [Scenery]]
  let textures: [String: Fabric]
  let defaultOutfits: [String: [String: String]]
}

struct PoseSample {
  var clip: String
  var seconds: Double
  var loops = true
}

struct Performance {
  var main: PoseSample
  var overlay: PoseSample?
  var blend: Float = 0
  var layers: [Layer] = []

  /// Keep the two endpoint poses fixed for the entire crossfade. If both endpoints
  /// keep rotating across 180°, picking the shortest arc each frame can change
  /// the direction of the turn midway and flip a joint by half a revolution.
  static func bridge(from start: PoseSample, to end: PoseSample, at progress: Float) -> Self {
    let t = min(1, max(0, progress))
    return Self(main: start, overlay: end, blend: t * t * (3 - 2 * t))
  }

  static func lobby(gender: String, clip: String, time: Double, elapsed: Double, reduceMotion: Bool)
    -> Self
  {
    let idle = PoseSample(clip: gender + "_mainmenu_idle", seconds: time)
    let length = ConcertModel.shared?.catalog.clips[clip]?.duration ?? 0
    guard !reduceMotion, elapsed >= 0, elapsed < length else {
      var movement = Performance(main: idle)
      if !reduceMotion { movement.expression(gender, time: time) }
      return movement
    }
    return Performance(
      main: idle, overlay: PoseSample(clip: clip, seconds: elapsed, loops: false),
      blend: min(1, Float(min(elapsed, length - elapsed) / 0.25)))
  }

  struct Layer {
    let sample: PoseSample
    let weight: Float
  }
  mutating func add(_ clip: String, _ seconds: Double, weight: Float = 1) {
    guard weight > 0 else { return }
    layers.append(
      Layer(sample: PoseSample(clip: clip, seconds: seconds, loops: false), weight: min(1, weight)))
  }
  mutating func expression(_ gender: String, time: Double, smiling: Bool = false) {
    let blink = time.truncatingRemainder(dividingBy: 4.7)
    if blink < 1 {
      add(
        gender + "_expressions_" + (smiling ? "closedsmileblink" : "neutralblink"), blink,
        weight: min(1, Float(min(blink, 1 - blink) / 0.16)))
    }
  }
}

struct JointTransform {
  var q: simd_quatf
  var position: SIMD3<Float>
  init(_ data: UnsafeBufferPointer<Float>, _ k: Int) {
    self.init(data, rotation: k, translation: k + 4)
  }
  init(_ data: UnsafeBufferPointer<Float>, rotation k: Int, translation t: Int) {
    // All pose rotations share the authored row-vector convention.
    q = simd_normalize(simd_quatf(ix: -data[k], iy: -data[k + 1], iz: -data[k + 2], r: data[k + 3]))
    position = SIMD3(data[t], data[t + 1], data[t + 2])
  }
  func mixed(with next: Self, alpha: Float) -> Self {
    var v = self
    let t = simd_dot(q.vector, next.q.vector) < 0 ? -next.q.vector : next.q.vector
    v.q = simd_quatf(vector: simd_normalize(q.vector + (t - q.vector) * alpha))
    v.position += (next.position - position) * alpha
    return v
  }
  var matrix: simd_float4x4 {
    var m = simd_float4x4(q)
    m.columns.3 = SIMD4(position, 1)
    return m
  }
}

struct ArtistRig {
  let names: [String]
  let bind: [simd_float4x4]
  let parents: [Int]
  let rest: [JointTransform]
  struct Binding {
    let duration: Double
    let frames: Int
    let face, offset, chord: Bool
    let tracks: [(joint: Int, location: MotionArchive.Track)]
  }
  let animations: [String: Binding]
  init(_ rig: ConcertLibrary.Rig, _ clips: [String: ConcertLibrary.Clip], _ layout: MotionArchive) {
    names = rig.names.map { $0.lowercased() }
    let ids = Dictionary(
      uniqueKeysWithValues: rig.names.enumerated().map { ($0.element, $0.offset) })
    parents = rig.parents
    bind = rig.inverse.withUnsafeBytes { data in
      rig.names.indices.map { data.loadUnaligned(fromByteOffset: $0 * 64, as: simd_float4x4.self) }
    }
    rest = rig.rest.withUnsafeBufferPointer { data in
      rig.names.indices.map { JointTransform(data, $0 * 7) }
    }
    var clipsByName = [String: Binding]()
    clipsByName.reserveCapacity(clips.count)
    for (name, clip) in clips {
      let face = name.contains("_expressions_")
      let locations = layout.tracks[name]!
      var tracks = [(Int, MotionArchive.Track)]()
      for (i, key) in clip.joints.enumerated() {
        guard let id = ids[key], !(face && key == "Bone_Head") else { continue }
        tracks.append((id, locations[i]))
      }
      // Only picking-hand clips contain relative transforms. The four "endstrum01"
      // performances start at the pelvis and already contain complete absolute poses.
      let pickingHand = name.hasPrefix("strum0") || name.hasPrefix("bass_strum0")
      clipsByName[name] = Binding(
        duration: max(0.001, clip.duration), frames: clip.frames,
        face: face, offset: pickingHand || name == "guitarneckposition",
        chord: name.hasPrefix("chord"), tracks: tracks)
    }
    animations = clipsByName
  }
}

final class ConcertModel: Sendable {
  static let shared = try? ConcertModel()
  let catalog: ConcertLibrary
  let rigs: [String: ArtistRig]
  let motion, geometry, scenery: Data
  let materials: MaterialArchive
  let refinedParts: [String: [ConcertLibrary.Mesh]]
  let refinedGeometry: Data?
  init() throws {
    func file(_ path: String) throws -> Data {
      try Data(contentsOf: resource("Concert/" + path), options: [.mappedIfSafe])
    }
    let source = try PropertyListDecoder().decode(ConcertLibrary.self, from: file("Library.plist"))
    catalog = source
    motion = try file("Movement.motion")
    let layout = try MotionArchive(motion, clips: source.clips)
    rigs = source.rigs.mapValues { ArtistRig($0, source.clips, layout) }
    geometry = try file("Geometry.bin")
    refinedParts =
      (try? PropertyListDecoder().decode(
        [String: [ConcertLibrary.Mesh]].self,
        from: file("Refined.plist"))) ?? [:]
    refinedGeometry = try? file("Refined.bin")
    materials = try MaterialArchive(folder: resource("Concert"))
    scenery = try file("Stage.bin")
  }

  func sample(_ pose: PoseSample, rig: ArtistRig, base: [JointTransform], weight: Float = 1)
    -> [JointTransform]
  {
    var joints = base
    apply(pose, rig: rig, to: &joints, weight: weight)
    return joints
  }

  private func apply(
    _ pose: PoseSample, rig: ArtistRig, to joints: inout [JointTransform], weight: Float = 1
  ) {
    guard weight > 0, let clip = rig.animations[pose.clip] else { return }
    let length = clip.duration
    let t = max(0, pose.seconds)
    let local = pose.loops ? t.truncatingRemainder(dividingBy: length) : min(length, t)
    let cursor = local / length * Double(clip.frames - 1)
    // Some original loops have a different last pose (almost 60° at the
    // right wrist). Ease back into their first key over the last few frames.
    let seam = min(0.14, length * 0.1)
    let u = pose.loops ? Float(max(0, 1 - (length - local) / seam)) : 0
    let closeLoop = u * u * (3 - 2 * u)
    let frame = Int(cursor)
    let mix = Float(cursor - Double(frame))
    let next = min(clip.frames - 1, frame + 1)
    motion.withUnsafeBytes { raw in
      let buffer = raw.bindMemory(to: Float.self)
      for (id, track) in clip.tracks {
        let v = JointTransform(
          buffer, rotation: track.q + frame * track.qStride,
          translation: track.position + frame * track.positionStride)
        let b = JointTransform(
          buffer, rotation: track.q + next * track.qStride,
          translation: track.position + next * track.positionStride)
        var blended = v.mixed(with: b, alpha: mix)
        if closeLoop > 0 {
          let start = JointTransform(buffer, rotation: track.q, translation: track.position)
          blended = blended.mixed(with: start, alpha: closeLoop)
        }
        // Expression bones without a translation keep their existing pivot.
        // Strums and chords are local deltas layered over the current pose.
        if (clip.face && blended.position == .zero) || clip.offset || clip.chord {
          blended.position = joints[id].position
        }
        if clip.offset { blended.q = simd_normalize(joints[id].q * blended.q) }
        joints[id] = weight >= 1 ? blended : joints[id].mixed(with: blended, alpha: weight)
      }
    }
  }

  // Pack 3 affine rows per joint. 76 transforms fit within a single Metal constant block.
  func palette(_ performance: Performance, gender: String) -> [SIMD4<Float>] {
    var target: SIMD3<Float>?
    return palette(performance, gender: gender, follow: "", target: &target)
  }
  func palette(
    _ performance: Performance, gender: String, follow: String, target: inout SIMD3<Float>?
  ) -> [SIMD4<Float>] {
    guard let rig = rigs[gender] else { return [] }
    var joints = rig.rest
    apply(performance.main, rig: rig, to: &joints)
    if let overlay = performance.overlay {
      apply(overlay, rig: rig, to: &joints, weight: performance.blend)
    }
    for layer in performance.layers {
      apply(layer.sample, rig: rig, to: &joints, weight: layer.weight)
    }
    var world = [simd_float4x4]()
    var rows = [SIMD4<Float>]()
    world.reserveCapacity(joints.count)
    rows.reserveCapacity(joints.count * 3)
    for (i, joint) in joints.enumerated() {
      let parent = rig.parents[i]
      let m = parent < 0 ? joint.matrix : world[parent] * joint.matrix
      world.append(m)
      if !follow.isEmpty && rig.names[i] == follow {
        target = SIMD3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
      }
      let transform = (m * rig.bind[i]).transpose
      rows.append(transform.columns.0)
      rows.append(transform.columns.1)
      rows.append(transform.columns.2)
    }
    return rows
  }
}
