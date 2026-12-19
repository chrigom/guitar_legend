import Compression
import CoreGraphics
import Darwin
import Foundation

/// A premultiplied RGBA atlas and its gameplay registration. Both renderers
/// consume exactly these texels. No PNG decoding, rotation or scaling in play.
struct SpriteAtlas: Sendable {
  static let version = 2
  struct Frame: Codable, Sendable {
    let x, y, w, h: Int
    let width, height, dx, dy: Int
    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
  }
  struct Index: Codable, Sendable {
    let version, width, height: Int
    let frames: [String: [Frame]]
  }
  let width, height: Int
  let pixels: Data
  let frames: [String: [Frame]]
  init(folder: URL) throws {
    let index = try PropertyListDecoder().decode(
      Index.self, from: Data(contentsOf: folder.appending(path: "Road.plist")))
    guard index.version == Self.version, (1...8192).contains(index.width), (1...8192).contains(index.height),
      index.frames["Digits"]?.count == 10
    else { throw CocoaError(.fileReadCorruptFile) }
    for frames in index.frames.values {
      for frame in frames {
        guard frame.width > 0, frame.height > 0, frame.x >= 0, frame.y >= 0, frame.w > 0,
          frame.h > 0,
          frame.x <= index.width - frame.w, frame.y <= index.height - frame.h
        else {
          throw CocoaError(.fileReadCorruptFile)
        }
      }
    }
    let file = try Data(contentsOf: folder.appending(path: "Road.atlas"), options: .mappedIfSafe)
    guard !file.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
    // A large heap allocation can stay resident in the malloc cache after
    // deallocation. Decode into a private mapping that is unmapped as soon
    // as Metal finishes its one-time upload (or Canvas releases the image).
    let bytes = index.width * index.height * 4
    guard let memory = mmap(nil, bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0),
      memory != MAP_FAILED
    else { throw CocoaError(.fileReadTooLarge) }
    let decoded = file.withUnsafeBytes { input in
      compression_decode_buffer(
        memory.assumingMemoryBound(to: UInt8.self), bytes,
        input.bindMemory(to: UInt8.self).baseAddress!, input.count, nil, COMPRESSION_LZFSE)
    }
    let pixels = Data(bytesNoCopy: memory, count: bytes, deallocator: .unmap)
    guard decoded == bytes else { throw CocoaError(.fileReadCorruptFile) }
    width = index.width
    height = index.height
    frames = index.frames
    self.pixels = pixels
  }
}
