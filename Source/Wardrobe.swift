import Foundation
import Observation
import simd

struct Closet: Decodable {
  struct Piece: Decodable, Identifiable {
    let key, slot, gender, id, title, alt: String
    let cover, primary, secondary: Bool
  }
  let categories: [String: [Int]]
  let items: [Piece]
  let palettes: [String: [[Int]]]
  static let shared: Self = {
    let data = try? Data(contentsOf: resource("Concert/Closet.plist"))
    return data.flatMap { try? PropertyListDecoder().decode(Self.self, from: $0) }
      ?? Self(categories: [:], items: [], palettes: [:])
  }()
  static let byID = Dictionary(
    Self.shared.items.filter { !$0.id.isEmpty }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }
  )
  func options(_ slot: String, gender: String) -> [Piece] {
    items.filter { $0.gender == gender && $0.slot == slot }
  }
  func palette(_ channel: Int) -> [[Int]] {
    if channel == 26 {
      return (palettes["SkinColorPalette"] ?? []) + (palettes["SkinTonePalette"] ?? [])
    }
    if channel == 27 { return palettes["EyeColorPalette"] ?? [] }
    return (palettes["AvatarPiecePalette01"] ?? []) + (palettes["AvatarPiecePalette02"] ?? [])
  }
  func color(_ index: Int, channel: Int) -> SIMD3<Float>? {
    let swatches = palette(channel)
    guard swatches.indices.contains(index), swatches[index].count == 3 else { return nil }
    let shade = swatches[index].map(Float.init)
    let scale: Float = channel == 26 ? 247 : channel == 27 ? 185 : 132
    return SIMD3(shade[0], shade[1], shade[2]) / scale
  }
}

struct Costume: Codable, Equatable {
  var selected = [String: String]()
  var swatches = [Int: Int]()
  func makeStyle(gender: String, bass: Bool, enhanced: Bool) -> ArtistStyle {
    var dyes = [Int: SIMD3<Float>]()
    for (channel, id) in swatches {
      dyes[channel] = Closet.shared.color(id, channel: channel)
    }
    return ArtistStyle(
      gender: gender, bass: bass, enhanced: enhanced, wardrobe: selected, colors: dyes)
  }
}

/// Save the two musicians independently. One wardrobe is shared by the lobby,
/// the changing room, every difficulty, album photos and the result scene.
@MainActor @Observable final class Band {
  static let shared: Band = {
    #if RENDER_STILLS
      if let storage = UserDefaults(suiteName: "local.mak.GuitarLegend.render.look") {
        storage.removePersistentDomain(forName: "local.mak.GuitarLegend.render.look")
        return Band(storage: storage)
      }
    #endif
    #if DEBUG
      if CommandLine.arguments.contains("--test-wardrobe"),
        let storage = UserDefaults(suiteName: "local.mak.GuitarLegend.tests.look")
      {
        storage.removePersistentDomain(forName: "local.mak.GuitarLegend.tests.look")
        return Band(storage: storage)
      }
    #endif
    return Band()
  }()
  private let storage: UserDefaults
  var gender: String {
    didSet { storage.set(gender, forKey: "artistGender") }
  }
  var enhanced: Bool {
    didSet { storage.set(enhanced, forKey: "enhanced") }
  }
  private var profiles: [String: Costume] {
    didSet { storage.set(try? JSONEncoder().encode(profiles), forKey: "costumes") }
  }
  var current: Costume {
    get { profiles[gender] ?? Costume() }
    set { profiles[gender] = newValue }
  }
  init(storage: UserDefaults = .standard) {
    self.storage = storage
    gender = storage.string(forKey: "artistGender") == "male" ? "male" : "female"
    enhanced = storage.object(forKey: "enhanced") as? Bool ?? true
    profiles =
      storage.data(forKey: "costumes").flatMap {
        try? JSONDecoder().decode([String: Costume].self, from: $0)
      } ?? [:]
  }
  func style(bass: Bool = false) -> ArtistStyle {
    current.makeStyle(gender: gender, bass: bass, enhanced: enhanced)
  }
  func select(_ piece: Closet.Piece) {
    guard piece.gender == gender else { return }
    current.selected[piece.slot] = piece.id
  }
  func dye(_ channel: Int, index: Int?) {
    current.swatches[channel] = index
  }
}
