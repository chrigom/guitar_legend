import Compression
import Foundation
import Metal

/// Each clothing plane, venue mip chain and light array is independently
/// addressable. No image codec or GPU downsampling is needed to enter a venue.
struct MaterialArchive: Sendable {
  // The renderer and the product packer use this same list. These
  // surfaces use geometry, UVs and chart lighting but no texture in the
  // archive. The values select the corresponding functions in Venue.metal.
  static func proceduralSurface(_ texture: String, mesh name: String = "") -> Float? {
    switch texture {
    case "venue_synth_synthbg": 10
    case "venue_synth_synthanim": 11
    case "venue_synth_speaker3": 12
    case "venue_synth_speaker1": 13
    case "venue_synth_floorlights": 14
    case "venue_redx_xbackdrop": 16
    case "venue_redx_xspotlight": 17
    case "venue_redx_newwings": 18
    case "venue_redx_x": 19
    case "venue_redx_linesbackdrop": 20
    // Both side strips have half-width, vertically repeated UVs.
    case "venue_star_star1": name == "Plane27" || name == "Plane70" ? 23 : 21
    case "venue_star_star2": 22
    case "venue_star_speaker": 12
    case "venue_lightningtower_cityline": 24
    case "venue_sugarfactory_arrow1": 25
    case "venue_sugarfactory_arrow2": 26
    case "venue_sugarfactory_stars2": 27
    case "venue_sugarfactory_colorglass": 28
    case "venue_sugarfactory_starburst": 29
    case "venue_hack_sparks": 30
    default: nil
    }
  }

  enum Kind: String, Codable, Sendable {
    case stage, light, color, mask
    func key(_ id: String) -> String { rawValue + "/" + id }
  }
  struct Entry: Codable, Sendable {
    let kind: Kind
    let width, height, layers: Int
    let offset, length: Int

    var levels: Int {
      kind == .stage ? Int.bitWidth - max(width, height).leadingZeroBitCount : 1
    }
    var byteCount: Int {
      let bpp = kind == .mask ? 1 : 4
      var size = 0
      for level in 0..<levels { size += max(1, width >> level) * max(1, height >> level) * bpp }
      return size * layers
    }
    func valid(_ fileSize: Int) -> Bool {
      guard (1...4096).contains(width), (1...4096).contains(height),
        (1...128).contains(layers), kind == .light || layers == 1,
        length > 0, offset >= 0, length <= fileSize, offset <= fileSize - length
      else { return false }
      guard kind != .light || (width == 128 && height == 128) else { return false }
      return byteCount <= 64 * 1024 * 1024
    }
  }
  struct Index: Codable, Sendable {
    let version: Int
    let entries: [String: Entry]
  }
  let entries: [String: Entry]
  private let storage: Data

  init(folder: URL) throws {
    let file = try Data(contentsOf: folder.appending(path: "Materials.tex"), options: .mappedIfSafe)
    let index = try PropertyListDecoder().decode(
      Index.self, from: Data(contentsOf: folder.appending(path: "Materials.plist")))
    guard index.version == 1, !index.entries.isEmpty,
      index.entries.allSatisfy({ key, value in
        key.hasPrefix(value.kind.rawValue + "/") && value.valid(file.count)
      })
    else { throw CocoaError(.fileReadCorruptFile) }
    storage = file
    entries = index.entries
  }

  func pixels(_ key: String) -> Data? {
    guard let entry = entries[key] else { return nil }
    let count = entry.byteCount
    var buffer = Data(count: count)
    let actual = storage.withUnsafeBytes { input in
      buffer.withUnsafeMutableBytes { output in
        compression_decode_buffer(
          output.bindMemory(to: UInt8.self).baseAddress!, count,
          input.bindMemory(to: UInt8.self).baseAddress!.advanced(by: entry.offset), entry.length,
          nil, COMPRESSION_LZFSE)
      }
    }
    return actual == count ? buffer : nil
  }

  func texture(_ key: String, device: MTLDevice) -> MTLTexture? {
    guard let info = entries[key], info.kind == .stage || info.kind == .light,
      let bytes = pixels(key)
    else { return nil }
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: info.kind == .stage ? .bgra8Unorm : .rgba8Unorm, width: info.width,
      height: info.height, mipmapped: info.levels > 1)
    if info.kind == .light {
      descriptor.textureType = .type2DArray
      descriptor.arrayLength = info.layers
    }
    descriptor.storageMode = .shared
    descriptor.usage = .shaderRead
    guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
    bytes.withUnsafeBytes { data in
      var start = data.baseAddress!
      for slice in 0..<info.layers {
        for level in 0..<info.levels {
          let w = max(1, info.width >> level)
          let h = max(1, info.height >> level)
          texture.replace(
            region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: level, slice: slice, withBytes: start,
            bytesPerRow: 4 * w, bytesPerImage: 4 * w * h)
          start = start.advanced(by: 4 * w * h)
        }
      }
    }
    return texture
  }

  #if LOCAL_RESOURCES
    /// The offline compiler and tests use the same tightly packed layout.
    static func readback(_ texture: MTLTexture) throws -> Data {
      guard texture.pixelFormat == .bgra8Unorm || texture.pixelFormat == .rgba8Unorm else {
        throw CocoaError(.fileReadCorruptFile)
      }
      var raw = Data()
      for slice in 0..<texture.arrayLength {
        for level in 0..<texture.mipmapLevelCount {
          let w = max(1, texture.width >> level)
          let h = max(1, texture.height >> level)
          var layer = Data(count: w * h * 4)
          layer.withUnsafeMutableBytes { dst in
            texture.getBytes(
              dst.baseAddress!, bytesPerRow: w * 4, bytesPerImage: w * h * 4,
              from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: level, slice: slice)
          }
          raw.append(layer)
        }
      }
      return raw
    }
  #endif
}
