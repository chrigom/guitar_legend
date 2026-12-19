import Foundation

struct ShowEvents: Codable, Equatable, Sendable {
  struct Cue: Codable, Equatable, Sendable {
    let time, length: Int
    let key: String
  }
  let venues: [String]
  let poses, cameras, lights, sections: [Cue]
}

/// A score file contains eight independently addressable charts followed
/// by a string table and four cue lanes. All integers are little-endian.
/// A load touches the selected instrument/difficulty and the common cues.
struct ScoreArchive: Sendable {
  static let version: UInt32 = 0x3153_4847  // GHS1
  static let headerLength = 40
  private let storage: Data
  private let offsets: [Int]
  private static var invalid: CocoaError { CocoaError(.fileReadCorruptFile) }

  static func catalog(in folder: URL) throws -> [Song] {
    let url = folder.appending(path: "Setlist.plist")
    let songs = try PropertyListDecoder().decode(
      [Song].self, from: Data(contentsOf: url, options: .mappedIfSafe))
    guard !songs.isEmpty, Set(songs.map(\.id)).count == songs.count,
      songs.allSatisfy({ !$0.id.isEmpty && !$0.id.contains("/") && $0.scores.count == 8 })
    else { throw invalid }
    return songs
  }

  init(url: URL) throws { try self.init(data: Data(contentsOf: url, options: .mappedIfSafe)) }
  init(data: Data) throws {
    guard data.count >= Self.headerLength, data.count <= 64 * 1024 * 1024 else {
      throw Self.invalid
    }
    offsets = try data.withUnsafeBytes { bytes in
      guard UInt32(littleEndian: bytes.loadUnaligned(as: UInt32.self)) == Self.version else {
        throw Self.invalid
      }
      var result = [Int]()
      result.reserveCapacity(9)
      for index in 1...9 {
        let start = Int(
          UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: 4 * index, as: UInt32.self)))
        guard start % 8 == 0, start <= bytes.count,
          index == 1 ? start == Self.headerLength : start > result[index - 2]
        else { throw Self.invalid }
        result.append(start)
      }
      return result
    }
    storage = data
  }

  func notes(_ part: Int) throws -> [Note] {
    guard (0..<8).contains(part) else { throw Self.invalid }
    let start = offsets[part]
    let end = offsets[part + 1]
    return try storage.withUnsafeBytes { bytes in
      var chart = [Note]()
      chart.reserveCapacity((end - start) / 8)
      var previous = 0
      for pos in stride(from: start, to: end, by: 8) {
        let note = Note(
          packed: UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: pos, as: UInt64.self)))
        guard note.time >= previous, (1...16).contains(note.mask) else { throw Self.invalid }
        chart.append(note)
        previous = note.time
      }
      return chart
    }
  }

  func timeline() throws -> ShowEvents {
    try storage.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
      var cursor = offsets[8]
      func read<T: FixedWidthInteger>(_ type: T.Type) throws -> Int {
        let step = MemoryLayout<T>.size
        guard cursor <= bytes.count - step else { throw Self.invalid }
        defer { cursor += step }
        return Int(T(littleEndian: bytes.loadUnaligned(fromByteOffset: cursor, as: type)))
      }
      func strings() throws -> [String] {
        let count = try read(UInt16.self)
        guard count <= (bytes.count - cursor) / 2 else { throw Self.invalid }
        var strings = [String]()
        strings.reserveCapacity(count)
        for _ in 0..<count {
          let n = try read(UInt16.self)
          guard n <= bytes.count - cursor,
            let name = String(validating: bytes[cursor..<(cursor + n)], as: UTF8.self)
          else { throw Self.invalid }
          cursor += n
          strings.append(name)
        }
        return strings
      }
      let venues = try strings()
      let keys = try strings()
      func cues() throws -> [ShowEvents.Cue] {
        let count = try read(UInt32.self)
        guard count <= (bytes.count - cursor) / 8 else { throw Self.invalid }
        var lane = [ShowEvents.Cue]()
        lane.reserveCapacity(count)
        for _ in 0..<count {
          let t = try read(UInt32.self)
          let length = try read(UInt16.self)
          let index = try read(UInt16.self)
          guard keys.indices.contains(index) else { throw Self.invalid }
          lane.append(.init(time: t, length: length, key: keys[index]))
        }
        return lane
      }
      let events = try ShowEvents(
        venues: venues, poses: cues(), cameras: cues(), lights: cues(), sections: cues())
      guard cursor == bytes.count else { throw Self.invalid }
      return events
    }
  }
}
