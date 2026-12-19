import CryptoKit
import Foundation
import Observation
import Security
import AVFoundation

enum PackError: LocalizedError {
  case damaged, access, storage, network
  var errorDescription: String? {
    switch self {
    case .damaged: "Couldn’t verify this release. Refresh the store."
    case .access: "This release needs a valid access code for this device."
    case .storage: "Unlock this device and check available storage."
    case .network: "Store unavailable. Check your connection and try again."
    }
  }
}

struct MusicFeed: Codable, Equatable, Sendable {
  struct Story: Codable, Identifiable, Equatable, Sendable {
    let id, title, body: String
  }
  struct Pack: Codable, Identifiable, Equatable, Sendable {
    let id, title, artist, sha256, previewHash: String
    let sizeBytes, seconds: Int
    let free: Bool
    var group: String = "single"
    var base: Bool { group == "core" }
    var context: Data { Data(("GuitarLegend/v1/" + id).utf8) }
    var display: Song {
      Song(id: id, title: title, artist: artist, intensity: [], scores: [], beats: [],
           demoStartMS: 0, demoLengthMS: 0, lengthSeconds: seconds)
    }
  }
  let news: [Story]
  let packs: [Pack]
  var revision = 0
  static let empty = MusicFeed(news: [], packs: [])
  static func hash(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
  static func valid(_ id: String) -> Bool {
    (2...50).contains(id.utf8.count) && id.first != "-"
      && id.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
  }
  struct Signed: Codable { let body, signature: Data }
  static func verify(_ data: Data) throws -> MusicFeed {
    let signed = try JSONDecoder().decode(Signed.self, from: data)
    let key = try Curve25519.Signing.PublicKey(rawRepresentation:
      Data(base64Encoded: "Ula8cWeEGCRMOwZ5gcQ/f0bVU1jkdWzQMQM2uCqL27E=")!)
    guard key.isValidSignature(signed.signature, for: signed.body) else { throw PackError.damaged }
    let feed = try JSONDecoder().decode(MusicFeed.self, from: signed.body)
    guard feed.revision > 0, Set(feed.news.map(\.id)).count == feed.news.count,
      Set(feed.packs.map(\.id)).count == feed.packs.count,
      feed.packs.allSatisfy({ valid($0.id) && (32...67_108_864).contains($0.sizeBytes)
          && (1...3600).contains($0.seconds) && $0.sha256.count == 64 && $0.previewHash.count == 64 })
    else { throw PackError.damaged }
    return feed
  }
}

struct PackContents: Codable, Sendable {
  let song: Song
  let score, audio: Data
  var career, credits: Data?
  func validate(_ pack: MusicFeed.Pack) throws {
    guard song.id == pack.id, song.title == pack.title, song.artist == pack.artist,
      song.scores.count == 8, song.scores.allSatisfy({ (1...100_000_000).contains($0) }),
      song.lengthSeconds == pack.seconds, !song.beats.isEmpty, song.beats == song.beats.sorted(),
      song.beats.first! >= 0, song.beats.last! <= (pack.seconds + 20) * 1000,
      song.preview.interval(duration: Double(pack.seconds)) != nil
    else { throw PackError.damaged }
    let book = try ScoreArchive(data: score)
    _ = try book.timeline()
    for part in 0..<8 {
      let notes = try book.notes(part)
      guard !notes.isEmpty, notes.allSatisfy({
        $0.time + $0.length <= (pack.seconds + 20) * 1000 && ($0.mask != 16 || $0.direction == 0)
      }) else { throw PackError.damaged }
    }
    let player = try AVAudioPlayer(data: audio)
    guard player.duration >= Double(pack.seconds) - 20, player.duration <= Double(pack.seconds) + 35 else { throw PackError.damaged }
  }
  // AVAudioFile keeps the handle open. The pathname lives only during prepare.
  func withAudio<T>(_ action: (URL) throws -> T) throws -> T {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".m4a")
    defer { try? FileManager.default.removeItem(at: file) }
    #if os(iOS)
      try audio.write(to: file, options: [.withoutOverwriting, .completeFileProtection])
    #else
      try audio.write(to: file, options: .withoutOverwriting)
    #endif
    return try action(file)
  }
}

enum PackVault {
  struct Install: Codable {
    let catalog, grant, encrypted: Data
  }
  static var root: URL {
    URL.applicationSupportDirectory.appending(path: "GuitarLegend/Tracks", directoryHint: .isDirectory)
  }
  static var cache: URL { root.appending(path: "catalog.json") }
  static func file(_ id: String) throws -> URL {
    guard MusicFeed.valid(id) else { throw PackError.damaged }
    return root.appending(path: id + ".installed")
  }
  static func write(_ data: Data, to url: URL) throws {
    var dir = root
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    var attr = URLResourceValues()
    attr.isExcludedFromBackup = true
    try dir.setResourceValues(attr)
    #if os(iOS)
      try data.write(to: url, options: [.atomic, .completeFileProtection])
    #else
      try data.write(to: url, options: .atomic)
    #endif
  }
  static func device() throws -> Curve25519.KeyAgreement.PrivateKey {
    let q: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "app.guitarlegend.device.v1",
      kSecAttrAccount as String: "pack-key"
    ]
    var read = q
    read[kSecReturnData as String] = true
    var result: CFTypeRef?
    let status = SecItemCopyMatching(read as CFDictionary, &result)
    if status == errSecSuccess, let bytes = result as? Data {
      return try .init(rawRepresentation: bytes)
    }
    guard status == errSecItemNotFound else { throw PackError.storage }
    let device = Curve25519.KeyAgreement.PrivateKey()
    var add = q
    add[kSecValueData as String] = device.rawRepresentation
    add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { throw PackError.storage }
    return device
  }
  static func unpack(_ install: Install, id: String, key: Curve25519.KeyAgreement.PrivateKey) throws -> PackContents {
    let feed = try MusicFeed.verify(install.catalog)
    guard let pack = feed.packs.first(where: { $0.id == id }), install.grant.count == 92,
      install.encrypted.count == pack.sizeBytes, MusicFeed.hash(install.encrypted) == pack.sha256
    else { throw PackError.damaged }
    let peer = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: install.grant.prefix(32))
    let shared = try key.sharedSecretFromKeyAgreement(with: peer)
    let wrap = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: peer.rawRepresentation,
      sharedInfo: pack.context, outputByteCount: 32)
    let secret = try AES.GCM.open(.init(combined: install.grant.dropFirst(32)), using: wrap,
                                  authenticating: pack.context)
    let packed = try AES.GCM.open(.init(combined: install.encrypted), using: SymmetricKey(data: secret),
                                  authenticating: pack.context)
    let data = try (packed as NSData).decompressed(using: .lzfse) as Data
    let body = try PropertyListDecoder().decode(PackContents.self, from: data)
    try body.validate(pack)
    return body
  }
  static func load(_ id: String) throws -> PackContents {
    let data = try Data(contentsOf: file(id), options: .mappedIfSafe)
    return try unpack(PropertyListDecoder().decode(Install.self, from: data), id: id, key: device())
  }
  static func bearer(_ key: Curve25519.KeyAgreement.PrivateKey) -> String {
    "Bearer " + MusicFeed.hash(Data("GL/access/v1/".utf8) + key.rawRepresentation)
  }
  struct Index: Codable, Sendable {
    let song: Song
    let size: Int
    let career, credits: Data?
  }
  static func cacheIndex(_ body: PackContents, size: Int, key: Curve25519.KeyAgreement.PrivateKey) throws {
    let record = Index(song: body.song, size: size, career: body.career, credits: body.credits)
    let id = body.song.id
    let box = try AES.GCM.seal(PropertyListEncoder().encode(record), using: indexKey(key),
      authenticating: Data(id.utf8))
    try write(box.combined!, to: file(id).appendingPathExtension("index"))
  }
  private static func indexKey(_ key: Curve25519.KeyAgreement.PrivateKey) -> SymmetricKey {
    HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: key.rawRepresentation),
      info: Data("GL/offline-index/v1".utf8), outputByteCount: 32)
  }
  static func index(_ id: String, key: Curve25519.KeyAgreement.PrivateKey) throws -> Index {
    let path = try file(id)
    let count = try path.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    let index = path.appendingPathExtension("index")
    if let box = try? AES.GCM.SealedBox(combined: Data(contentsOf: index)),
      let bytes = try? AES.GCM.open(box, using: indexKey(key), authenticating: Data(id.utf8)),
      let cached = try? PropertyListDecoder().decode(Index.self, from: bytes),
      cached.size == count, cached.song.id == id { return cached }
    let body = try load(id)
    try cacheIndex(body, size: count, key: key)
    return Index(song: body.song, size: count, career: body.career, credits: body.credits)
  }
  static func library() -> [Index] {
    guard let key = try? device(), let paths = try? FileManager.default.contentsOfDirectory(at: root,
      includingPropertiesForKeys: nil) else { return [] }
    return paths.filter { $0.pathExtension == "installed" }.compactMap { url in
      autoreleasepool { try? index(url.deletingPathExtension().lastPathComponent, key: key) }
    }.sorted { $0.song.artist.localizedCaseInsensitiveCompare($1.song.artist) == .orderedAscending }
  }
}


/// One queue, including partially installed packs. Each .glp is one track, not one pack.
@MainActor @Observable final class StoreDownloadProgress {
  private let queue: [MusicFeed.Pack]
  private var index = 0
  private var pendingByGroup: [String: Int]
  private var installedBytes: Int64 = 0
  private(set) var receivedBytes: Int64 = 0
  private(set) var totalBytes: Int64
  private(set) var skipped = 0
  private(set) var installing = false

  init(_ tracks: [MusicFeed.Pack]) {
    queue = tracks
    pendingByGroup = tracks.reduce(into: [:]) { $0[$1.group, default: 0] += 1 }
    totalBytes = tracks.reduce(0) { $0 + Int64($1.sizeBytes) }
  }

  var current: MusicFeed.Pack? { index < queue.count ? queue[index] : nil }
  var tracksLeft: Int { queue.count - index }
  var packsLeft: Int { pendingByGroup.count }
  var bytesLeft: Int64 { totalBytes - receivedBytes }
  var fraction: Double { totalBytes > 0 ? Double(receivedBytes) / Double(totalBytes) : 0 }

  func update(_ phase: MusicService.Phase, for id: String) {
    guard let track = current, track.id == id else { return }
    let size = Int64(track.sizeBytes)
    let bytes: Int64
    switch phase {
    case .license: return
    case .download(let p):
      bytes = Int64((Double(size) * min(1, max(0, p))).rounded())
    case .unpack, .install:
      bytes = size
      if phase == .install { installing = true }
    }
    // Ignore stale callbacks and coalesce small writes. Always publish the end of a file.
    let next = installedBytes + bytes
    guard next > receivedBytes, bytes == size || next - receivedBytes >= max(1, totalBytes / 1000)
    else { return }
    receivedBytes = next
  }

  func finish(skippedForAccess: Bool = false) {
    guard let track = current else { return }
    if skippedForAccess {
      // Access was denied before the file request. Never count that file as received.
      totalBytes -= Int64(track.sizeBytes)
      skipped += 1
    } else {
      installedBytes += Int64(track.sizeBytes)
    }
    receivedBytes = installedBytes
    pendingByGroup[track.group]? -= 1
    if pendingByGroup[track.group] == 0 { pendingByGroup.removeValue(forKey: track.group) }
    installing = false
    index += 1
  }
}

private final class StoreRequest: NSObject, URLSessionDownloadDelegate {
  let limit: Int64
  let progress: @Sendable (Double) -> Void
  private let result = AsyncThrowingStream<Data, Error>.makeStream()
  init(_ limit: Int, progress: @escaping @Sendable (Double) -> Void) {
    self.limit = Int64(limit)
    self.progress = progress
  }
  func download(_ request: URLRequest, in session: URLSession) async throws -> Data {
    try Task.checkCancellation()
    // The async download(for:delegate:) convenience API consumes the download
    // delegate callbacks itself. Use a delegate-backed task to receive byte counts.
    let task = session.downloadTask(with: request)
    task.delegate = self
    task.resume()
    defer { if Task.isCancelled { task.cancel() } }
    var response = result.stream.makeAsyncIterator()
    let data = try await response.next()
    try Task.checkCancellation()
    guard let data else { throw PackError.network }
    return data
  }
  func urlSession(_ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
    completionHandler(nil)
  }
  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                  didFinishDownloadingTo location: URL) {
    do {
      guard let http = downloadTask.response as? HTTPURLResponse,
        http.url == downloadTask.originalRequest?.url else { throw PackError.network }
      guard http.statusCode != 403 else { throw PackError.access }
      guard http.statusCode == 200 else { throw PackError.network }
      guard let count = try location.resourceValues(forKeys: [.fileSizeKey]).fileSize,
        count > 0, count <= limit else { throw PackError.damaged }
      // URLSession owns the temporary file only for the duration of this callback.
      result.continuation.yield(try Data(contentsOf: location))
    } catch { result.continuation.finish(throwing: error) }
  }
  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    result.continuation.finish(throwing: error)
  }
  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytes: Int64,
                  totalBytesWritten total: Int64, totalBytesExpectedToWrite expected: Int64) {
    guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else { return }
    if total > limit || expected > limit {
      result.continuation.finish(throwing: PackError.damaged)
      downloadTask.cancel()
      return
    }
    progress(Double(total) / Double(limit))
  }
}

actor MusicService {
  private let base = URL(string: "https://guitarlegend.app/v1/")!
  private let session: URLSession
  init() {
    let c = URLSessionConfiguration.ephemeral
    c.timeoutIntervalForRequest = 18
    c.timeoutIntervalForResource = 300
    c.httpShouldSetCookies = false
    c.urlCache = nil
    session = URLSession(configuration: c)
  }

  private func fetch(_ name: String, limit: Int, post: [String:String]? = nil,
                     update: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Data {
    var req = URLRequest(url: base.appending(path: name))
    req.setValue(PackVault.bearer(try PackVault.device()), forHTTPHeaderField: "Authorization")
    if let post {
      req.httpMethod = "POST"
      req.setValue("application/json", forHTTPHeaderField: "Content-Type")
      req.httpBody = try JSONEncoder().encode(post)
    }
    return try await StoreRequest(limit, progress: update).download(req, in: session)
  }

  enum Phase: Equatable, Sendable {
    case license, download(Double), unpack, install
  }
  func installed() -> [PackVault.Index] { PackVault.library() }
  func activate(_ ticket: String) async throws {
    let key = try PackVault.device()
    let response = try await fetch("activate", limit: 1024, post: [
      "device": key.publicKey.rawRepresentation.base64EncodedString(), "ticket": ticket])
    guard response == Data("OK".utf8) else { throw PackError.access }
  }
  func cached() -> MusicFeed {
    (try? MusicFeed.verify(Data(contentsOf: PackVault.cache))) ?? .empty
  }
  func feed() async throws -> MusicFeed {
    let data = try await fetch("catalog.json", limit: 2_097_152)
    let feed = try MusicFeed.verify(data)
    try Task.checkCancellation()
    guard feed.revision >= cached().revision else { throw PackError.damaged }
    try PackVault.write(data, to: PackVault.cache)
    return feed
  }
  func preview(_ pack: MusicFeed.Pack) async throws -> Data {
    guard MusicFeed.valid(pack.id) else { throw PackError.damaged }
    let data = try await fetch(pack.id + ".m4a", limit: 4_194_304)
    guard MusicFeed.hash(data) == pack.previewHash else { throw PackError.damaged }
    return data
  }
  func install(_ pack: MusicFeed.Pack, ticket: String,
               progress: @escaping @Sendable (Phase) -> Void) async throws -> Song {
    let catalog = try Data(contentsOf: PackVault.cache)
    guard try MusicFeed.verify(catalog).packs.contains(pack) else { throw PackError.damaged }
    let key = try PackVault.device()
    let grant = try await fetch("license", limit: 1024, post: [
      "id":pack.id, "ticket":ticket, "device":key.publicKey.rawRepresentation.base64EncodedString()])
    guard grant.count == 92 else { throw PackError.damaged }
    try Task.checkCancellation()
    progress(.download(0))
    // A mirror can provide ciphertext only. The signed catalog and device grant stay authoritative.
    let local = resource(pack.id + ".glp", "Packs")
    let encrypted: Data
    if (try? local.resourceValues(forKeys: [.fileSizeKey]).fileSize) == pack.sizeBytes,
       let data = try? Data(contentsOf: local, options: .mappedIfSafe),
       MusicFeed.hash(data) == pack.sha256 {
      encrypted = data
      progress(.download(1))
    } else {
      encrypted = try await fetch(pack.id + ".glp", limit: pack.sizeBytes) {
        progress(.download($0))
      }
    }
    try Task.checkCancellation()
    progress(.unpack)
    let install = PackVault.Install(catalog: catalog, grant: grant, encrypted: encrypted)
    let content = try PackVault.unpack(install, id: pack.id, key: key)
    try Task.checkCancellation()
    progress(.install)
    let encoder = PropertyListEncoder()
    encoder.outputFormat = .binary
    let bytes = try encoder.encode(install)
    try Task.checkCancellation()
    try PackVault.write(bytes, to: PackVault.file(pack.id))
    try PackVault.cacheIndex(content, size: bytes.count, key: key)
    return content.song
  }
  func remove(_ id: String) throws {
    guard !cached().packs.contains(where: { $0.id == id && $0.base }) else { throw PackError.access }
    let url = try PackVault.file(id)
    try FileManager.default.removeItem(at: url)
    try? FileManager.default.removeItem(at: url.appendingPathExtension("index"))
  }
}
