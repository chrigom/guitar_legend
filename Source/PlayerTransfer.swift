import Foundation
import ImageIO

/// A one-time local handoff between two development builds. Only the
/// companion tool can stage the file inside the new app's private container.
enum PlayerTransfer {
  private struct Package: Codable {
    let version: Int
    let values: Data
    let photo: Data?
  }
  private static var invalid: CocoaError { CocoaError(.fileReadCorruptFile) }

  private static func counters(_ songs: [Song]) -> Set<String> {
    let stats = RoundState(notes: [], difficulty: 0).stats.map(\.0)
    return Set(
      stats + ["Best streak"] + songs.flatMap { song in (0..<8).map { song.id + String($0) } })
  }

  private static func selected(_ values: [String: Any], songs: [Song]) throws -> [String: Any] {
    var kept = [String: Any]()
    let counts = counters(songs)
    let ranges: [String: ClosedRange<Double>] = [
      "part": 0...1, "level": 0...3, "offset": (-300)...300, "fretPosition": 0...1.4,
      "musicGain": 0...1, "effectsGain": 0...1,
    ]
    for (key, value) in values {
      if let range = ranges[key] {
        guard let n = value as? NSNumber, range.contains(n.doubleValue),
          (key != "part" && key != "level") || value is Int
        else { throw invalid }
      } else if counts.contains(key) {
        guard let n = value as? Int, (0...Int.max / 1024).contains(n) else { throw invalid }
      } else {
        switch key {
        case "fav": guard value is String else { throw invalid }
        case "artistGender":
          guard let g = value as? String, ["female", "male"].contains(g) else { throw invalid }
        case "focusMode", "enhanced": guard value is Bool else { throw invalid }
        case "costumes":
          guard let data = value as? Data,
            try JSONSerialization.jsonObject(with: data) is [String: Any]
          else { throw invalid }
        case CareerProgress.key(0), CareerProgress.key(1):
          guard let data = value as? Data else { throw invalid }
          _ = try JSONDecoder().decode(CareerProgress.self, from: data)
        default: continue
        }
      }
      kept[key] = value
    }
    return kept
  }

  private static func validate(_ photo: Data?) throws {
    guard let photo else { return }
    guard photo.count < 8 * 1024 * 1024,
      let src = CGImageSourceCreateWithData(photo as CFData, nil),
      CGImageSourceGetType(src) as String? == "public.png",
      let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
      let w = props[kCGImagePropertyPixelWidth] as? Int,
      let h = props[kCGImagePropertyPixelHeight] as? Int,
      (1...2048).contains(w), (1...2048).contains(h)
    else { throw invalid }
  }

  static func pack(_ source: [String: Any], photo: Data?, songs: [Song]) throws -> Data {
    let settings = try selected(source, songs: songs)
    guard !settings.isEmpty || photo != nil else { throw invalid }
    try validate(photo)
    let values = try PropertyListSerialization.data(
      fromPropertyList: settings, format: .binary, options: 0)
    return try PropertyListEncoder().encode(Package(version: 1, values: values, photo: photo))
  }

  @discardableResult
  static func restore(_ url: URL, photo: URL, store: UserDefaults, domain: String, songs: [Song])
    throws -> Bool
  {
    let files = FileManager.default
    let info = try url.resourceValues(forKeys: [
      .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey,
    ])
    guard info.isRegularFile == true, info.isSymbolicLink != true, let count = info.fileSize,
      count < 16 * 1024 * 1024
    else { throw invalid }
    let package = try PropertyListDecoder().decode(Package.self, from: Data(contentsOf: url))
    guard package.version == 1, !songs.isEmpty,
      let source = try PropertyListSerialization.propertyList(from: package.values, format: nil)
        as? [String: Any]
    else { throw invalid }
    let incoming = try selected(source, songs: songs)
    guard incoming.count == source.count, !incoming.isEmpty || package.photo != nil else {
      throw invalid
    }
    let current = store.persistentDomain(forName: domain) ?? [:]
    guard try selected(current, songs: songs).isEmpty, !files.fileExists(atPath: photo.path) else {
      return false
    }
    try validate(package.photo)
    if let image = package.photo {
      try files.createDirectory(
        at: photo.deletingLastPathComponent(), withIntermediateDirectories: true)
      try image.write(to: photo, options: .withoutOverwriting)
    }
    store.setPersistentDomain(
      current.merging(incoming, uniquingKeysWith: { old, _ in old }), forName: domain)
    try files.removeItem(at: url)
    return true
  }
}
