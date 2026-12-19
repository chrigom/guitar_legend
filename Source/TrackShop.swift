import AVFoundation
import SwiftUI

private extension AudioPreparation {
  func prepareStorePreview(_ data: Data) throws -> sending AVAudioPlayer {
    try Task.checkCancellation()
    configure()
    let player = try AVAudioPlayer(data: data)
    guard player.prepareToPlay() else { throw PackError.damaged }
    return player
  }
}

@MainActor @Observable final class TrackShop {
  let service = MusicService()
  var feed = MusicFeed.empty
  var tracks = [Song]()
  var base = [Song]()
  var count = 0
  var total = 0
  var activeTitle = ""
  var needCode = false
  var preparing = false
  var entranceError: String?
  var open = false
  private(set) var selection: MusicFeed.Pack?
  var collection: String?
  private(set) var batch: StoreDownloadProgress?
  var refreshing = false
  var offline = false
  var ready = false
  var transfer: String? { batch?.current?.id }
  var phase = MusicService.Phase.license
  var issue: String?
  var asking = false
  private(set) var buffering = false
  private(set) var preview = 0.0
  private(set) var previewFailed = false
  private(set) var listening = false
  @ObservationIgnored private var work: Task<Void, Never>?
  @ObservationIgnored private var demo: Task<Void, Never>?
  @ObservationIgnored private var speaker: AVAudioPlayer?

  func start(code: String = "") async {
    guard !preparing, !open else { return }
    #if LOCAL_RESOURCES
    base = LocalMusic.songs
    ready = true
    open = true
    #else
    preparing = true
    entranceError = nil
    defer { preparing = false }
    do {
      if !code.isEmpty { try await service.activate(code.trimmingCharacters(in: .whitespacesAndNewlines)) }
      feed = await service.cached()
      var items = await service.installed()
      if feed.packs.isEmpty || !code.isEmpty {
        feed = try await service.feed()
      }
      needCode = false
      let required = feed.packs.filter(\.base)
      guard !required.isEmpty else { throw PackError.damaged }
      let ids = Set(required.map(\.id))
      let missing = required.filter { pack in !items.contains { $0.song.id == pack.id } }
      total = required.count
      count = total - missing.count
      for pack in missing {
        try Task.checkCancellation()
        activeTitle = pack.title
        phase = .license
        _ = try await service.install(pack, ticket: "") { phase in
          Task { @MainActor in
            if self.activeTitle == pack.title { self.phase = phase }
          }
        }
        count += 1
      }
      if !missing.isEmpty { items = await service.installed() }
      guard let first = items.first(where: { ids.contains($0.song.id) && $0.career != nil }),
        let career = first.career, let credits = first.credits else { throw PackError.damaged }
      ConcertText.mount(career: career, credits: credits)
      base = items.map(\.song).filter { ids.contains($0.id) }
      tracks = items.map(\.song).filter { !ids.contains($0.id) }
      guard base.count == required.count else { throw PackError.storage }
      LocalMusic.set(base + tracks)
      await AudioPreparation.shared.registerLibrary { try PackVault.load($0).audio }
      #if os(iOS)
      Encore.restore()
      #endif
      ready = true
      open = true
      await refresh()
    } catch {
      if case PackError.access = error {
        needCode = true
        if !code.isEmpty { entranceError = "Invalid code or already linked to another device." }
      } else {
        entranceError = (error as? PackError)?.errorDescription ?? "Connection interrupted. Retry to continue."
      }
    }
    #endif
  }
  func refresh() async {
    guard !refreshing else { return }
    refreshing = true
    defer { refreshing = false }
    do {
      let next = try await service.feed()
      guard !Task.isCancelled else { return }
      feed = next
      offline = false
    } catch { if !Task.isCancelled { offline = true } }
  }
  func stopDemo() {
    demo?.cancel()
    demo = nil
    speaker?.stop()
    speaker = nil
    buffering = false
    listening = false
    preview = 0
  }
  func close() {
    stopDemo()
    previewFailed = false
    selection = nil
    asking = false
    issue = nil
  }
  func select(_ pack: MusicFeed.Pack) {
    close()
    selection = pack
    audition()
  }
  func audition() {
    guard let pack = selection else { return }
    if demo != nil { stopDemo(); return }
    previewFailed = false
    buffering = true
    let sample = tracks.first { $0.id == pack.id }?.preview
    demo = Task {
      do {
        try Task.checkCancellation()
        let audio: AVAudioPlayer
        let end: TimeInterval
        if let sample,
          let local = await AudioPreparation.shared.prepareBed(.preview(sample), [sample]),
          let limit = local.end
        {
          audio = local.player
          end = limit
        } else {
          try Task.checkCancellation()
          guard !pack.previewHash.isEmpty else { throw PackError.damaged }
          let bytes = try await service.preview(pack)
          audio = try await AudioPreparation.shared.prepareStorePreview(bytes)
          end = audio.duration
        }
        // Back or a new selection can cancel either preparation while it is in flight.
        try Task.checkCancellation()
        let start = audio.currentTime
        let gain = Sound.shared.previewVolume
        audio.volume = 0
        guard audio.play() else { throw PackError.damaged }
        audio.setVolume(gain, fadeDuration: min(0.25, (end - start) / 3))
        speaker = audio
        buffering = false
        listening = true
        // Give a cold audio route a buffer before the first isPlaying check.
        var fading = false
        repeat {
          try await Task.sleep(for: .milliseconds(80))
          let current = audio.currentTime
          guard audio.isPlaying, current < end else { break }
          if !fading && end - current < 0.5 {
            audio.setVolume(0, fadeDuration: end - current)
            fading = true
          }
          preview = min(1, max(0, (current - start) / max(0.1, end - start)))
        } while !Task.isCancelled
      } catch {
        if Task.isCancelled { return }
        previewFailed = true
      }
      if !Task.isCancelled { stopDemo() }
    }
  }
  func missing(in packs: [MusicFeed.Pack]) -> [MusicFeed.Pack] {
    let installed = Set(tracks.map(\.id))
    return packs.filter { !$0.base && !installed.contains($0.id) }
  }
  func download(_ queue: [MusicFeed.Pack], ticket: String = "", entireStore: Bool = false) {
    guard batch == nil else { return }
    let todo = missing(in: queue)
    guard !todo.isEmpty else { return }
    let progress = StoreDownloadProgress(todo)
    batch = progress
    issue = nil
    asking = false
    work = Task {
      defer { work = nil; batch = nil }
      do {
        while let pack = progress.current {
          try Task.checkCancellation()
          do {
            let song = try await service.install(
              pack, ticket: ticket.trimmingCharacters(in: .whitespacesAndNewlines)
            ) { state in
              Task { @MainActor in
                progress.update(state, for: pack.id)
              }
            }
            tracks.append(song)
            progress.finish()
          } catch PackError.access where entireStore && !pack.free {
            progress.finish(skippedForAccess: true)
          }
        }
        try Task.checkCancellation()
        if progress.skipped > 0 {
          issue = "Some tracks need an access code. Open each private release to unlock it."
        }
        if progress.skipped < todo.count { Sound.shared.play("UI_Check_Box") }
      } catch {
        guard !Task.isCancelled else { return }
        if case PackError.access = error { asking = true }
        issue = (error as? PackError)?.errorDescription ?? PackError.network.errorDescription
      }
    }
  }
  func cancel() { work?.cancel() }
  func remove(_ song: Song) async {
    guard transfer == nil, tracks.contains(song) else { return }
    do {
      try await service.remove(song.id)
      tracks.removeAll { $0.id == song.id }
      if !feed.packs.contains(where: { $0.id == song.id }) { close() }
    } catch { issue = "Couldn’t remove the download." }
  }
}

private struct AccessCodeField: View {
  @Binding var code: String
  let focus: FocusState<Bool>.Binding
  var body: some View {
    SecureField("Access code", text: $code,
      prompt: Text("Access code").foregroundStyle(StageInk.silver))
      .textContentType(.password).autocorrectionDisabled().textFieldStyle(.plain)
      .stageText(.body).focused(focus)
      .padding(.horizontal, 15).padding(.vertical, 12)
      .frame(minHeight: StageMetrics.controlHeight)
      .background(.black.opacity(0.52), in: RoundedRectangle(cornerRadius: StageMetrics.fieldRadius))
      .overlay(RoundedRectangle(cornerRadius: StageMetrics.fieldRadius)
        .strokeBorder(focus.wrappedValue ? StageInk.amber : .white.opacity(0.2)))
      .contentShape(Rectangle()).onTapGesture { focus.wrappedValue = true }
      .privacySensitive()
  }
}

/// Keep the full line width for names when accessibility text is enabled.
private struct StoreItemRow<Cover: View, Details: View, Accessory: View>: View {
  @Environment(\.dynamicTypeSize) private var type
  @ViewBuilder let cover: () -> Cover
  @ViewBuilder let details: () -> Details
  @ViewBuilder let accessory: () -> Accessory
  var body: some View {
    if type.isAccessibilitySize {
      VStack(alignment: .leading, spacing: StageMetrics.gap) {
        HStack {
          cover()
          Spacer(minLength: 0)
          accessory()
        }
        details().fixedSize(horizontal: false, vertical: true)
      }
    } else {
      HStack(spacing: 12) {
        cover()
        details().fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
        accessory()
      }
    }
  }
}

struct StoreScreen: View {
  let shop: TrackShop
  let active: Bool
  let play: (Song) -> Void
  @Environment(\.quietStage) var quiet
  @Environment(\.dynamicTypeSize) private var type
  @State private var ticket = ""
  @FocusState private var enteringTicket: Bool
  @State private var confirm = false
  @State private var deletingPack = false
  @State private var confirmAll = false
  @State private var filter = ""
  @FocusState private var searching: Bool
  @State private var downloadedOnly = false
  private var amber: Color { StageInk.amber }
  private var releases: [MusicFeed.Pack] {
    var rows = shop.feed.packs.filter { !$0.base }
    // A delisted track remains playable and removable while offline.
    for song in shop.tracks where !rows.contains(where: { $0.id == song.id }) {
      rows.append(.init(id: song.id, title: song.title, artist: song.artist, sha256: "", previewHash: "",
                        sizeBytes: 0, seconds: song.lengthSeconds ?? 0, free: false))
    }
    return rows
  }
  private func installed(_ pack: MusicFeed.Pack) -> Song? {
    shop.tracks.first { $0.id == pack.id }
  }
  private func size(_ pack: MusicFeed.Pack) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(pack.sizeBytes), countStyle: .file)
  }
  private func action(_ label: String, _ symbol: String, bright: Bool = false,
                      tap: @escaping () -> Void) -> some View {
    Button(action: tap) { Label(label, systemImage: symbol) }
      .buttonStyle(StageActionStyle(primary: bright)).accessibilityLabel(label)
  }
  private func removal(_ title: String, confirm: Binding<Bool>) -> some View {
    Button(role: .destructive) {
      confirm.wrappedValue = true
    } label: {
      Label(title, systemImage: "trash").stageText(.control)
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: StageMetrics.controlHeight)
        .contentShape(Rectangle())
    }
    .foregroundStyle(StageInk.destructive).disabled(shop.transfer != nil)
    .accessibilityLabel(title)
  }
  private struct TransferMeter: View {
    let progress: StoreDownloadProgress
    let cancel: () -> Void
    @Environment(\.quietStage) private var quiet

    private func size(_ bytes: Int64) -> String {
      bytes.formatted(.byteCount(style: .file, spellsOutZero: false))
    }

    var body: some View {
      let percent = Int(progress.fraction * 100)
      let packs = progress.packsLeft == 1 ? "1 pack" : "\(progress.packsLeft) packs"
      let tracks = progress.tracksLeft == 1 ? "1 track" : "\(progress.tracksLeft) tracks"
      let value = percent == 0 ? "<1%" : "\(percent)%"
      let status = progress.bytesLeft == 0 ? "Finishing…" : "Downloading  \(value)"
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 8) {
          Text(status)
            .stageText(.control).monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 0)
          Button("Cancel", action: cancel)
            .stageText(.control).foregroundStyle(StageInk.amber)
            .frame(minHeight: StageMetrics.minimumTarget)
            .disabled(progress.installing && progress.tracksLeft == 1)
        }
        ProgressView(value: progress.fraction)
          .tint(StageInk.amber)
          .animation(quiet ? nil : .linear(duration: 0.12), value: progress.fraction)
          .accessibilityIdentifier("download.progress")
          .accessibilityLabel("Download progress")
          .accessibilityValue(Text(verbatim: "\(percent)%"))
        Text("\(size(progress.receivedBytes)) of \(size(progress.totalBytes))")
          .stageText(.secondaryControl).monospacedDigit()
          .fixedSize(horizontal: false, vertical: true)
        Text("\(packs)  ·  \(tracks)  ·  \(size(progress.bytesLeft)) left")
          .stageText(.detail).monospacedDigit().foregroundStyle(StageInk.silver)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("download.remaining")
      }
    }
  }

  @ViewBuilder private var transfer: some View {
    if let batch = shop.batch {
      TransferMeter(progress: batch, cancel: shop.cancel)
    }
  }

  @ViewBuilder private var catalogDownload: some View {
    // This action always covers the catalog, even when search or a filter hides some packs.
    let pending = shop.missing(in: shop.feed.packs)
    if shop.transfer != nil {
      transfer
    } else if !pending.isEmpty {
      let bytes = pending.reduce(Int64.zero) { $0 + Int64($1.sizeBytes) }
      let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
      let groups = Set(pending.map(\.group)).count
      let packs = groups == 1 ? "1 pack" : "\(groups) packs"
      let count = pending.count == 1 ? "1 track" : "\(pending.count) tracks"
      Button {
        searching = false
        confirmAll = true
      } label: {
        Label("Download all  ·  " + size, systemImage: "arrow.down.to.line")
      }
      .buttonStyle(StageActionStyle(primary: false))
      .accessibilityIdentifier("download.all")
      .accessibilityLabel("Download all").accessibilityValue("\(packs), \(count), \(size)")
      .alert("Download the entire store?", isPresented: $confirmAll) {
        Button("Download") { shop.download(pending, entireStore: true) }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text("\(packs)  ·  \(count)  ·  \(size)\nAlready downloaded tracks will be skipped.")
      }
    } else if shop.feed.packs.contains(where: { !$0.base }) {
      Label("All tracks downloaded", systemImage: "checkmark.circle.fill")
        .stageText(.control).foregroundStyle(StageInk.honey)
        .frame(maxWidth: .infinity, minHeight: StageMetrics.controlHeight)
    }
  }

  private func sleeve(_ pack: MusicFeed.Pack, edge: CGFloat) -> some View {
    RecordSleeve(pack.display).frame(width: edge, height: edge)
      .overlay(RoundedRectangle(cornerRadius: edge * 0.1).stroke(.white.opacity(0.18)))
      .shadow(color: .black.opacity(0.6), radius: 8, y: 5)
      .accessibilityHidden(true)
  }
  private struct Collection: Identifiable {
    let id: String
    let songs: [MusicFeed.Pack]
    var artists: [String] {
      var names = [String]()
      for track in songs where !names.contains(track.artist) { names.append(track.artist) }
      return names
    }
    var name: String {
      if id == "single" { return "Singles" }
      let number = String(Int(id) ?? 0)
      return "Pack " + (number.count < 2 ? "0" : "") + number
    }
    var title: String { Set(songs.map(\.artist)).count == 1 ? songs[0].artist : name }
    var summary: String {
      // The singles collection can grow to the size of the whole catalog.
      // Preview complete names and count the rest instead of cutting a name.
      let names = title == name ? artists : songs.map(\.title)
      let sample = names.prefix(3)
      let rest = names.count - sample.count
      return sample.joined(separator: "  ·  ") + (rest > 0 ? "  +\(rest)" : "")
    }
    var size: String {
      ByteCountFormatter.string(fromByteCount: Int64(songs.reduce(0) { $0 + $1.sizeBytes }), countStyle: .file)
    }
  }
  private var groups: [Collection] {
    Dictionary(grouping: releases, by: \.group).map { Collection(id: $0.key, songs: $0.value) }
      .sorted { $0.id < $1.id }
  }
  private func art(_ group: Collection, edge: CGFloat) -> some View {
    ZStack {
      let covers = Array(group.songs.prefix(3))
      ForEach(Array(covers.enumerated()), id: \.element.id) { i, p in
        let sign = i == 0 ? 0.0 : (i == 1 ? 1.0 : -1.0)
        sleeve(p, edge: edge)
          .rotationEffect(.degrees(sign * 12 - 4))
          .offset(x: edge * 0.14 * sign, y: i == 0 ? 0 : -edge * 0.07)
          .zIndex(-Double(i))
      }
    }.frame(width: edge * 1.45, height: edge * 1.35)
  }
  private func packRow(_ group: Collection) -> some View {
    let n = group.songs.filter { installed($0) != nil }.count
    return Button {
      shop.issue = nil
      searching = false
      shop.collection = group.id
      Sound.shared.play("UI_Check_Box")
    } label: {
      StoreItemRow {
        art(group, edge: 59)
      } details: {
        VStack(alignment: .leading, spacing: 5) {
          Text(group.title).stageText(.title)
          Text(group.summary).stageText(.detail).foregroundStyle(StageInk.silver)
          Text(n == group.songs.count ? "DOWNLOADED" :
            "\(group.songs.count) TRACKS   ·   \(group.size)").stageText(.badge).foregroundStyle(amber)
        }
      } accessory: {
        Image(systemName: n == group.songs.count ? "checkmark.circle.fill" : "chevron.right")
          .stageText(.control).foregroundStyle(n > 0 ? amber : StageInk.dim)
      }.padding(.vertical, 16)
        .background(StageInk.deck.padding(.horizontal, -StageMetrics.inset))
        .contentShape(Rectangle()).multilineTextAlignment(.leading)
    }.accessibilityIdentifier("pack." + group.id)
  }
  private func browse(scale: CGFloat, covered: Bool) -> some View {
    let search = SongSearch(filter)
    let rows = groups.filter { g in
      (!downloadedOnly || g.songs.contains { installed($0) != nil })
        && (g.name.localizedCaseInsensitiveContains(filter) || g.songs.contains { search.matches($0.display) })
    }
    return ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 8) {
          Text("Music packs").stageText(type.isAccessibilitySize ? .title : .display)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(
            shop.feed.revision > 0 ? "store.loaded" : "store.waiting")
          Spacer(minLength: 0)
          Button { downloadedOnly.toggle() } label: {
            Image(systemName: downloadedOnly ? "checkmark.circle.fill" : "arrow.down.circle")
              .foregroundStyle(downloadedOnly ? amber : StageInk.silver)
              .font(.stage(.heading)).stageSquare().stageGlass(Circle())
          }.accessibilityLabel("Downloaded packs").accessibilityValue(downloadedOnly ? "On" : "Off")
            .accessibilityAddTraits(downloadedOnly ? .isSelected : [])
            .selectionFeedback(downloadedOnly)
          Button(action: { Task { await shop.refresh() } }) {
            Group {
              if shop.refreshing { ProgressView() } else { Image(systemName: "arrow.clockwise") }
            }.font(.stage(.heading)).stageSquare().stageGlass(Circle())
          }.foregroundStyle(amber).accessibilityLabel("Refresh catalog").disabled(shop.refreshing)
        }.padding(.top, 14).padding(.bottom, 4)
        Text("\(groups.count) packs  ·  \(releases.count) tracks  ·  \(shop.tracks.count) downloaded")
          .stageText(.detail).foregroundStyle(StageInk.silver)
        SongLookup(scale: scale, query: $filter, focus: $searching, title: "Song, artist or pack",
          hint: "Song, artist or pack", clearTitle: "Clear", submit: .search)
          .padding(.vertical, 11)
        if shop.offline {
          Text("Offline · Pull to refresh").stageText(.detail).foregroundStyle(amber)
            .padding(.bottom, 12)
        }
        catalogDownload.padding(.bottom, 14)
        if let message = shop.issue { Text(message).stageText(.detail).foregroundStyle(amber).padding(.bottom, 12) }
        if rows.isEmpty && !shop.refreshing {
          if downloadedOnly {
            SearchMessage(
              symbol: "arrow.down.circle",
              title: filter.isEmpty ? "No downloaded packs" : "No matching downloads",
              hint: "Turn off the download filter to search all packs.")
          } else if filter.isEmpty {
            SearchMessage(
              symbol: "music.note.list", title: "No packs available",
              hint: "Refresh the catalog to check for new music.")
          } else {
            SearchMessage(
              symbol: "magnifyingglass", title: "No matching packs",
              hint: "Try another song, artist or pack.")
          }
        }
        ForEach(rows) { group in
          StageRule()
          packRow(group)
        }
      }.padding(.horizontal, StageMetrics.inset).padding(.bottom, 36)
        .accessibilityHidden(true, isEnabled: covered)
    }.refreshable { await shop.refresh() }.scrollDismissesKeyboard(.interactively)
      .scrollDisabled(covered)
  }
  private func collection(_ g: Collection) -> some View {
    let local = g.songs.compactMap { installed($0) }
    let missing = g.songs.filter { installed($0) == nil }
    return ScrollView {
      VStack(spacing: 11) {
        art(g, edge: 124).padding(.top, 19)
        Text(g.title).stageText(.display).multilineTextAlignment(.center)
        Text("\(g.songs.count) TRACKS    /    \(g.size)    /    \(local.count) INSTALLED")
          .stageText(.badge).foregroundStyle(amber).multilineTextAlignment(.center)
        if shop.transfer != nil {
          transfer
        } else if !missing.isEmpty, g.songs.allSatisfy(\.free) {
          action(local.isEmpty ? "Download pack" : "Download remaining", "arrow.down.to.line", bright: true) {
            shop.download(missing)
          }.padding(.vertical, 8)
        }
        if let issue = shop.issue { Text(issue).stageText(.detail).foregroundStyle(amber) }
        ForEach(g.songs) { p in
          StageRule()
          Button {
            ticket = ""
            shop.select(p)
            Sound.shared.play("UI_Check_Box")
          } label: {
            StoreItemRow {
              sleeve(p, edge: 48)
            } details: {
              VStack(alignment: .leading, spacing: 4) {
                Text(p.title).stageText(.control)
                Text(p.artist).stageText(.detail).foregroundStyle(StageInk.silver)
              }
            } accessory: {
              Text(p.display.durationText).stageText(.detail).monospacedDigit().foregroundStyle(StageInk.silver)
              Image(systemName: installed(p) == nil ? "headphones" : "play.circle.fill")
                .stageText(.heading).foregroundStyle(amber)
            }.frame(maxWidth: .infinity, minHeight: 57).contentShape(Rectangle()).multilineTextAlignment(.leading)
          }.accessibilityIdentifier("store." + p.id)
        }
        if !local.isEmpty {
          removal("Remove pack", confirm: $deletingPack)
            .alert("Remove \(local.count) downloaded tracks?", isPresented: $deletingPack) {
              Button("Remove", role: .destructive) { Task { for song in local { await shop.remove(song) } } }
              Button("Cancel", role: .cancel) {}
            } message: { Text("Scores and favourites will be kept.") }
        }
      }.padding(.horizontal, 22).padding(.bottom, 38)
        .accessibilityHidden(true, isEnabled: !active || shop.selection != nil)
    }.scrollDisabled(!active || shop.selection != nil)
  }
  private func detail(_ p: MusicFeed.Pack) -> some View {
    ScrollView {
      VStack(spacing: 13) {
        ZStack {
          Circle().fill(RecordPrint(p.display).accent.opacity(0.28)).blur(radius: 36)
          sleeve(p, edge: 175).rotationEffect(.degrees(-5))
        }.frame(height: 205).padding(.top, 14)
        Text(p.title).stageText(type.isAccessibilitySize ? .title : .display)
          .multilineTextAlignment(.center)
        Text(p.artist).stageText(.heading).foregroundStyle(StageInk.silver)
        Text("\(p.display.durationText)    /    GUITAR + BASS    /    4 LEVELS")
          .stageText(.badge).foregroundStyle(amber).multilineTextAlignment(.center).padding(.bottom, 10)
        if p.sizeBytes > 0 || installed(p) != nil {
          action(shop.listening ? "Stop preview" : shop.buffering ? "Loading…" : "Preview",
                 shop.listening || shop.buffering ? "stop.fill" : "waveform") { shop.audition() }
            .overlay(alignment: .bottomLeading) {
              if shop.listening {
                ProgressView(value: shop.preview).tint(amber).padding(.horizontal, 12)
              }
            }
          if shop.previewFailed {
            Text("Preview unavailable. Try again.").stageText(.detail).foregroundStyle(amber)
          }
        }
        if let song = installed(p) {
          Button("PLAY") { play(song) }.buttonStyle(StartButtonStyle(iconLabel: "Play"))
            .accessibilityLabel("PLAY").frame(height: 68)
          removal("Remove download", confirm: $confirm)
            .alert("Remove \(p.title)?", isPresented: $confirm) {
              Button("Remove", role: .destructive) { Task { await shop.remove(song) } }
              Button("Cancel", role: .cancel) {}
            } message: { Text("Scores and favourites will be kept.") }
        } else if shop.transfer == p.id {
          transfer
        } else {
          if shop.asking {
            AccessCodeField(code: $ticket, focus: $enteringTicket)
          }
          action("Download  ·  " + size(p), "arrow.down.to.line", bright: true) {
            shop.download([p], ticket: ticket)
            ticket = ""
          }.disabled(shop.transfer != nil).accessibilityIdentifier("Download track")
          if !p.free { Text("Private release · Access code required").stageText(.caption).foregroundStyle(StageInk.silver) }
        }
        if let issue = shop.issue { Text(issue).foregroundStyle(amber).stageText(.detail) }
      }.padding(.horizontal, 28).padding(.bottom, 34)
        .accessibilityHidden(true, isEnabled: !active)
    }.background(StageInk.deck).scrollDismissesKeyboard(.interactively)
      .scrollDisabled(!active)
  }
  var body: some View {
    let group = shop.collection.flatMap { id in groups.first { $0.id == id } }
    let covered = !active || group != nil || shop.selection != nil
    ZStack {
      // Keep each scroll view alive across pushes, including its exact offset and filter.
      GeometryReader { geo in browse(scale: geo.size.width / 320, covered: covered) }
        .coveredByMenu(covered)
      if let group {
        collection(group).id(group.id)
          .coveredByMenu(!active || shop.selection != nil)
          .transition(quiet ? .opacity : .move(edge: .trailing).combined(with: .opacity))
      }
      if let p = shop.selection {
        detail(p).id(p.id).transition(quiet ? .opacity : .push(from: .trailing))
      }
    }
    .animation(quiet ? nil : .easeOut(duration: 0.22), value: shop.selection?.id)
    .animation(quiet ? nil : .easeOut(duration: 0.23), value: shop.collection)
    .animation(quiet ? nil : .easeOut(duration: 0.15), value: downloadedOnly)
    .animation(quiet || shop.batch != nil ? nil : .easeInOut(duration: 0.18), value: shop.tracks.count)
    .onDisappear { ticket = ""; shop.stopDemo() }
    .task { if shop.ready && !shop.refreshing { await shop.refresh() } }
  }
}

struct EntryStage: View {
  @Environment(\.quietStage) var quiet
  @Environment(\.dynamicTypeSize) private var type
  @State private var shop = TrackShop()
  @State private var code = ""
  @State private var taskID = 0
  @FocusState private var enteringCode: Bool

  private var canContinue: Bool {
    !shop.preparing && (!shop.needCode || !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
  }
  private func proceed() {
    guard canContinue else { return }
    enteringCode = false
    taskID += 1
  }

  private var progress: Double {
    guard shop.total > 0 else { return 0 }
    let fraction: Double = switch shop.phase {
      case .license: 0
      case .download(let p): p * 0.9
      case .unpack: 0.93
      case .install: 0.98
    }
    return min(1, (Double(shop.count) + fraction) / Double(shop.total))
  }
  var body: some View {
    ZStack {
      if shop.open {
        Library(shop: shop).transition(.opacity)
      } else {
        ZStack {
          ConsoleBackdrop().ignoresSafeArea()
          LinearGradient(colors: [.clear, StageInk.deck], startPoint: .top, endPoint: .init(x: 0.5, y: 0.38))
            .ignoresSafeArea()
          RadialGradient(colors: [StageInk.amber.opacity(0.18), .clear], center: .topLeading,
                         startRadius: 0, endRadius: 295).ignoresSafeArea()
          let large = type.isAccessibilitySize
          let compact = large || enteringCode
          ScrollView {
            VStack(spacing: compact ? 12 : 17) {
              if !enteringCode || !large {
                WordmarkView().aspectRatio(128.0 / 103, contentMode: .fit)
                  .frame(width: compact ? 128 : 176).padding(.bottom, compact ? 8 : 15)
              }
              if shop.needCode {
                Text("Link this device").stageText(large ? .title : .display)
                  .multilineTextAlignment(.center)
                Text("Enter your access code to download the starter set.")
                  .stageText(.body).foregroundStyle(StageInk.silver).multilineTextAlignment(.center)
                  .fixedSize(horizontal: false, vertical: true)
                AccessCodeField(code: $code, focus: $enteringCode)
                  .submitLabel(.go).onSubmit(proceed)
              } else if shop.total > 0 {
                Text("Starter set").stageText(large ? .title : .display)
                  .multilineTextAlignment(.center)
                let layout = large ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout())
                layout {
                  Text(shop.activeTitle).stageText(.body).fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(large ? .center : .leading)
                  if !large { Spacer() }
                  Text("\(min(shop.total, shop.count + 1)) / \(shop.total)").stageText(.control)
                    .monospacedDigit().fixedSize()
                }
                ProgressView(value: progress).tint(StageInk.amber)
                  .animation(quiet ? nil : .linear(duration: 0.15), value: progress)
                Text("\(Int(progress * 100))%").stageText(.heading).foregroundStyle(StageInk.amber)
              } else if shop.entranceError == nil {
                ProgressView().tint(StageInk.amber)
                Text("Checking your library").stageText(.body).foregroundStyle(StageInk.silver)
              }
              if let message = shop.entranceError {
                Text(message).stageText(.body).multilineTextAlignment(.center).foregroundStyle(StageInk.amber)
              }
              if shop.needCode || shop.entranceError != nil {
                Button(action: proceed) {
                  Text(shop.preparing ? "Connecting…" : shop.needCode ? "SIGN IN" : "RETRY")
                }.buttonStyle(StageActionStyle()).disabled(!canContinue)
              }
            }.padding(.horizontal, large ? StageMetrics.inset : 34).padding(.vertical, compact ? 20 : 30)
          }
          .defaultScrollAnchor(.center, for: .alignment)
          .defaultScrollAnchor(enteringCode ? .bottom : nil, for: .sizeChanges)
          .scrollDismissesKeyboard(.interactively)
        }
      }
    }
    .animation(quiet ? nil : .easeOut(duration: 0.25), value: shop.open)
    .task(id: taskID) {
      // Optional one-time provisioning by the owner through Xcode's app container.
      var entry = code
      code = ""
      let file = URL.documentsDirectory.appending(path: "Access.txt")
      if entry.isEmpty, let imported = try? String(contentsOf: file, encoding: .utf8) {
        entry = imported
        try? FileManager.default.removeItem(at: file)
      }
      await shop.start(code: entry)
    }
  }
}
