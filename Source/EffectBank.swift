import AVFoundation
import Accelerate
import Foundation

/// The index points to native 48 kHz float samples. A complete embedded
/// MPEG-4 stream per clip also serves the AVAudioPlayer fallback without
/// storing another copy of the signal.
struct EffectBank: Sendable {
  struct Clip: Codable, Sendable {
    let name: String
    let start, bytes, payload, frames, channels: Int
  }
  static let version: UInt32 = 0x3145_5846  // FXE1
  let clips: [Clip]
  private let data: Data
  private let origin: Int

  init(url: URL) throws {
    let source = try Data(contentsOf: url, options: .mappedIfSafe)
    guard source.count >= 8 else { throw CocoaError(.fileReadCorruptFile) }
    let (version, size) = source.withUnsafeBytes { bytes in
      (
        UInt32(littleEndian: bytes.loadUnaligned(as: UInt32.self)),
        Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: 4, as: UInt32.self)))
      )
    }
    guard version == Self.version, size > 0, size <= source.count - 8, size <= 1_048_576 else {
      throw CocoaError(.fileReadCorruptFile)
    }
    let base = (size + 8 + 15) & ~15
    let clips = try PropertyListDecoder().decode([Clip].self, from: source[8..<(8 + size)])
    let total = source.count - base
    var names = Set<String>()
    var end = 0
    for clip in clips {
      guard names.insert(clip.name).inserted, clip.start >= end, clip.start % 16 == 0,
        (1...2).contains(clip.channels), clip.bytes > 0, clip.start <= total - clip.bytes,
        clip.payload >= 0, clip.payload <= clip.bytes, clip.payload % 4 == 0,
        clip.frames > 0,
        clip.frames <= min(48000 * 60, (clip.bytes - clip.payload) / (4 * clip.channels))
      else { throw CocoaError(.fileReadCorruptFile) }
      end = clip.start + clip.bytes
    }
    data = source
    self.clips = clips
    origin = base
  }

  func stream(_ name: String) throws -> Data {
    guard let clip = clips.first(where: { $0.name == name }) else {
      throw CocoaError(.fileNoSuchFile)
    }
    let start = origin + clip.start
    return data.subdata(in: start..<(start + clip.bytes))
  }

  func makeBuffers(format: AVAudioFormat) throws -> [String: AVAudioPCMBuffer] {
    guard format.sampleRate == 48000, format.channelCount == 2,
      format.commonFormat == .pcmFormatFloat32, !format.isInterleaved
    else {
      throw CocoaError(.fileReadUnsupportedScheme)
    }
    return try data.withUnsafeBytes { bytes in
      var result = [String: AVAudioPCMBuffer]()
      result.reserveCapacity(clips.count)
      for clip in clips {
        guard let raw = bytes.baseAddress,
          let buffer = AVAudioPCMBuffer(
            pcmFormat: format, frameCapacity: AVAudioFrameCount(clip.frames)),
          let channels = buffer.floatChannelData
        else { throw CocoaError(.fileReadCorruptFile) }
        buffer.frameLength = buffer.frameCapacity
        let input = raw.advanced(by: origin + clip.start + clip.payload).assumingMemoryBound(
          to: Float.self)
        if clip.channels == 1 {
          for i in 0...1 { channels[i].update(from: input, count: clip.frames) }
        } else {
          var stereo = DSPSplitComplex(realp: channels[0], imagp: channels[1])
          input.withMemoryRebound(to: DSPComplex.self, capacity: clip.frames) {
            vDSP_ctoz($0, 2, &stereo, 1, vDSP_Length(clip.frames))
          }
        }
        result[clip.name] = buffer
      }
      return result
    }
  }
}
