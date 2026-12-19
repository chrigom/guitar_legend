import Foundation

protocol MotionDescriptor {
  var frames: Int { get }
  var joints: [String] { get }
}

/// Lossless joint tracks. The clip header carries two bits per joint:
/// the quaternion may be constant even when translation changes, and
/// vice versa. Static values occur once, animated channels once per frame.
/// Offsets are precomputed so sampling never decompresses, allocates a
/// per-frame table, or walks a delta chain in the render loop.
struct MotionArchive: Sendable {
  struct Track: Sendable {
    let q, position: Int
    let qStride, positionStride: Int
  }
  static let version: UInt32 = 0x3141_4D47  // GMA1
  let tracks: [String: [Track]]
  private static var corrupted: CocoaError { CocoaError(.fileReadCorruptFile) }
  static func tag(_ key: String) -> UInt32 {
    key.utf8.reduce(2_166_136_261) { ($0 ^ UInt32($1)) &* 16_777_619 }
  }
  init<T: MotionDescriptor>(_ data: Data, clips: [String: T]) throws {
    tracks = try data.withUnsafeBytes { bytes in
      var cursor = 0
      func word() throws -> UInt32 {
        guard cursor <= bytes.count - 4 else { throw Self.corrupted }
        defer { cursor += 4 }
        return UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: cursor, as: UInt32.self))
      }
      guard try word() == Self.version, try word() == clips.count else { throw Self.corrupted }
      var result = [String: [Track]]()
      result.reserveCapacity(clips.count)
      for id in clips.keys.sorted() {
        guard let clip = clips[id], try word() == Self.tag(id), try word() == clip.frames,
          try word() == clip.joints.count, (1...65536).contains(clip.frames),
          (1...1024).contains(clip.joints.count), cursor <= bytes.count - clip.joints.count
        else {
          throw Self.corrupted
        }
        let count = clip.joints.count
        let flags = bytes[cursor..<(cursor + count)]
        cursor = (cursor + count + 3) & ~3
        var stride = 0
        for flag in flags {
          guard flag <= 3 else { throw Self.corrupted }
          if flag & 1 != 0 { stride += 4 }
          if flag & 2 != 0 { stride += 3 }
        }
        let fixed = count * 7 - stride
        var constant = cursor / 4
        var dynamic = constant + fixed
        cursor += (fixed + stride * clip.frames) * 4
        guard cursor <= bytes.count else { throw Self.corrupted }
        var tracks = [Track]()
        tracks.reserveCapacity(count)
        for flag in flags {
          let movingQ = flag & 1 != 0
          let movingT = flag & 2 != 0
          let q = movingQ ? dynamic : constant
          if movingQ { dynamic += 4 } else { constant += 4 }
          let t = movingT ? dynamic : constant
          if movingT { dynamic += 3 } else { constant += 3 }
          tracks.append(
            Track(
              q: q, position: t, qStride: movingQ ? stride : 0, positionStride: movingT ? stride : 0
            ))
        }
        result[id] = tracks
      }
      guard cursor == bytes.count else { throw Self.corrupted }
      return result
    }
  }
}
