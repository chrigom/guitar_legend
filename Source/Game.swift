import AVFoundation
import SwiftUI

let gold = Color(red: 1, green: 0.73, blue: 0.24)

#if !LOCAL_RESOURCES
  @main
#endif
struct Encore: App {
  #if os(iOS)
    static func restore() {
      let file = URL.documentsDirectory.appending(component: "PlayerTransfer.plist")
      guard FileManager.default.fileExists(atPath: file.path),
        let domain = Bundle.main.bundleIdentifier
      else { return }
      do {
        let copied = try PlayerTransfer.restore(
          file, photo: PhotoBooth.url(), store: .standard,
          domain: domain, songs: LocalMusic.songs)
        if !copied { print("Kept the current player profile") }
      } catch {
        print("Player transfer could not be completed")
      }
    }
  #endif
  var body: some Scene {
    WindowGroup {
      #if os(iOS)
        GeometryReader { window in
          EntryStage().environment(\.screenInsets, window.safeAreaInsets)
            .preferredColorScheme(.dark)
        }
        .statusBarHidden(false)
        .persistentSystemOverlays(.visible)
      #else
        EntryStage()
          .preferredColorScheme(.dark).frame(width: 410, height: 820)
      #endif
    }
    #if os(macOS)
      .windowResizability(.contentSize)
    #endif
  }
}
struct Library: View {
  @Environment(\.scenePhase) var phase
  @State var shop = TrackShop()
  private var feed: MusicFeed { shop.feed }
  var bed: Soundtrack {
    if session != nil || loading { return .none }
    if let selected { return .preview(selected.preview) }
    if page == 7 { return .none }
    if page == 5, let challengeSong { return .preview(challengeSong) }
    return page == 1 ? .crowd : .menu
  }

  @State var songs: [Song] = LocalMusic.songs
  @State private var challengeSong: SongPreview?
  @State var page = 0
  @State var helpParent = 0
  @State var listParent = 0
  @State var query = ""
  @State private var playbackIssue: String?
  @State var selected: Song?
  @State private var challengeRequirement: Challenge?
  @State var session: Session?
  @State private var loading = false
  @State private var interrupted = false
  @AppStorage("part") var part = 0
  @AppStorage("level") var level = 0
  @AppStorage("offset") var offset = 0.0
  @AppStorage("fav") var favorites = "|"
  @AppStorage("lastPlayedChart") private var lastPlayed = ""
  @State var sort = 0
  @State var onlyFav = false
  var index: Int { part * 4 + level }
  var filtered: [Song] {
    let search = SongSearch(query)
    return songs.filter { s in
      (!onlyFav || favorites.contains("|" + s.id + "|"))
        && search.matches(s)
    }
  }
  func play(_ song: Song, simulateResult: Bool = false) {
    guard !loading else { return }
    loading = true
    let chart = index
    let delay = Int(offset)
    Sound.shared.background(.none)
    Task {
      defer { loading = false }
      do {
        let prepared = try await AudioPreparation.shared.load(song, chart: chart)
        #if !RENDER_STILLS
          if !UserDefaults.standard.bool(forKey: "focusMode") {
            await ArtistMetal.shared?.preload(prepared.show.venue(chart))
          }
        #endif
        let game = Session(song, chart, delay, resources: prepared)
        session?.stop()
        Sound.shared.stopEffects()
        Sound.shared.play("UI_Play_Game")
        session = game
        #if DEBUG
          if !simulateResult && !CommandLine.arguments.contains("--touch-clock") {
            lastPlayed = PlayedChart.key(song: song, index: chart)
          }
        #else
          lastPlayed = PlayedChart.key(song: song, index: chart)
        #endif
        guard !interrupted else { return }
        #if DEBUG
          if simulateResult {
            game.start()
            // Exercise the completion path with an isolated score store.
            game.round.cursor = game.round.notes.count
            game.round.hits = game.round.notes.count
            game.round.tapHits = game.round.hits
            game.round.best = game.round.hits
            game.round.score = 158345
            game.player.currentTime = game.player.duration - 0.8
            return
          }
          if CommandLine.arguments.contains("--touch-clock")
            && !CommandLine.arguments.contains("--with-intro")
          {
            game.start()
            return
          }
        #endif
        game.prepare(.intro)
      } catch let error as PackError {
        playbackIssue = error.localizedDescription
      } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
        playbackIssue = String(localized: "The download is missing. Reopen the app to check your library.")
      } catch {
        playbackIssue = String(localized: "Check the download and your audio output, then try again.")
      }
    }
  }
  @Environment(\.quietStage) private var reduceMotion
  private func openLibrary() {
    listParent = page
    page = 1
  }
  private func backPage() {
    if page == 1 {
      query = ""
      onlyFav = false
      page = listParent
      listParent = 0
      return
    }
    if page == 7, shop.selection != nil {
      shop.close()
      return
    }
    if page == 7, shop.collection != nil {
      shop.collection = nil
      shop.issue = nil
      return
    }
    page = (page == 2 || page == 3) ? helpParent : 0
  }
  private var push: AnyTransition { reduceMotion ? .opacity : .move(edge: .trailing) }
  private var pageAnimation: Animation? {
    guard session == nil else { return nil }
    return reduceMotion ? .easeOut(duration: 0.11) : .easeOut(duration: 0.22)
  }
  private var entrance: AnyTransition {
    guard !reduceMotion else { return .opacity }
    switch page {
    case 1, 2, 3: return .push(from: .trailing)
    case 4: return .scale(scale: 0.96, anchor: .bottomLeading).combined(with: .opacity)
    case 5: return .offset(y: 32).combined(with: .opacity)
    case 6: return .scale(scale: 0.96, anchor: .bottom).combined(with: .opacity)
    case 7: return .scale(scale: 0.94, anchor: .bottomTrailing).combined(with: .opacity)
    case 8: return .offset(y: -24).combined(with: .opacity)
    default: return .opacity
    }
  }
  @ViewBuilder private var menu: some View {
    if page == 1 {
      SongList(
        songs: filtered, index: index,
        choose: {
          selected = $0
        }, back: backPage, query: $query, favorites: $favorites, onlyFav: $onlyFav,
        sort: $sort, active: selected == nil && session == nil
      )
      .menuBack(enabled: selected == nil && session == nil, backPage)
    } else if page == 2 {
      Guide(back: backPage)
    } else if page == 5 {
      Challenges(
        songs: songs, level: level, preview: $challengeSong,
        active: selected == nil && session == nil, back: backPage
      ) { song, requirement in
        challengeRequirement = requirement
        if let requirement {
          part = requirement.instrument
          level = requirement.preferredLevel(level)
        }
        selected = song
      }
    } else if page == 4 {
      Backstage(
        back: { page = 0 },
        guide: {
          helpParent = 4
          page = 2
        },
        settings: {
          helpParent = 4
          page = 3
        })
    } else if page == 0 {
      if session == nil && selected == nil {
        Home(page: $page, headline: feed.news.first?.title, recent: PlayedChart(lastPlayed, in: songs)) { chart in
          part = chart.index / 4
          level = chart.index % 4
          selected = chart.song
        } settings: {
          helpParent = 0
          page = 3
        }.ignoresSafeArea(.container, edges: .vertical)
      }
    } else {
      VStack(spacing: 0) {
        let title = switch page {
        case 3: "Settings"
        case 6: "Community"
        case 7: "Store"
        case 8: "News"
        default: ""
        }
        if selected == nil && session == nil {
          MetalHeader(title: title, back: backPage)
        } else {
          HeaderPlate().frame(height: MetalHeader.height)
        }
        if page == 6 {
          LocalScores(songs: songs, active: selected == nil && session == nil) { record in
            part = record.chart / 4
            level = record.chart % 4
            selected = record.song
          } browse: {
            openLibrary()
          }
        } else if page == 7 {
          StoreScreen(shop: shop, active: selected == nil && session == nil) { song in
            shop.stopDemo()
            selected = song
          }
        } else if page == 8 {
          LibraryBulletin(
            songs: songs, stories: feed.news, openLibrary: openLibrary,
            help: {
              helpParent = 8
              page = 2
            },
            settings: {
              helpParent = 8
              page = 3
            })
        } else if page == 3 {
          MixConsole(offset: $offset)
        }
      }
      .menuBack(enabled: selected == nil && session == nil, backPage)
    }
  }
  var content: some View {
    ZStack {
      Color.black.ignoresSafeArea()
      if page != 0 && session == nil { ConsoleBackdrop().ignoresSafeArea() }
      // Preserve list identity, sub-pixel scroll offset, search and sort
      // while a song, pause or result card is open above it.
      menu.id(page).transition(entrance)
        .coveredByMenu(session != nil || selected != nil)
        .zIndex(1)
      if let s = selected, session == nil {
        SongConsole(
          song: s, part: $part, level: $level, play: { play(s) },
          back: { selected = nil }, requirement: page == 5 ? challengeRequirement : nil
        )
        .menuBack { selected = nil }
        .transition(push)
        .zIndex(2)
      }
      if let game = session {
        Stage(
          game: game, retry: { play(game.song) },
          quit: {
            game.stop()
            Sound.shared.stopEffects()
            Sound.shared.play("UI_Back_01")
            if game.done {
              if page != 1 { listParent = page == 6 ? 6 : 0 }
              page = 1
              selected = nil
            }
            session = nil
          }
        ).id(ObjectIdentifier(game))
          .zIndex(3)
      }
    }
    .allowsHitTesting(!loading)
    .alert("Can’t start this song", isPresented: Binding(
      get: { playbackIssue != nil }, set: { if !$0 { playbackIssue = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(playbackIssue ?? "")
    }
    .animation(pageAnimation, value: page)
    .animation(pageAnimation, value: selected?.id)
  }
  var contentAudio: some View {
    content.font(.stage(.body)).buttonStyle(PressStyle()).foregroundStyle(
      .white
    ).tint(gold)
      .onChange(of: bed, initial: true) { _, name in Sound.shared.background(name) }
      .onChange(of: phase) { _, value in
        if value != .active { shop.stopDemo() }
        interrupted = value != .active
        Sound.shared.setSuspended(interrupted)
      }
  }
  var controls: some View {
    contentAudio
      .onChange(of: page) { _, new in
        if new != 7 { shop.close(); shop.collection = nil }
        if new != 5 {
          challengeSong = nil
          challengeRequirement = nil
        }
        Sound.shared.play(new == 0 ? "UI_Back_01" : new == 7 ? "Store_Start_Up" : "UI_Check_Box")
      }
  }
  var body: some View {
    controls
      .onChange(of: shop.tracks, initial: true) { _, tracks in
        #if !LOCAL_RESOURCES
          LocalMusic.set(shop.base + tracks)
        #endif
        songs = LocalMusic.songs
      }
      .task {
        await AudioPreparation.shared.registerLibrary { try PackVault.load($0).audio }
        if !shop.ready { await shop.start() }
      }
      #if DEBUG
        .onAppear {
          if CommandLine.arguments.contains("--postgame-clock"), session == nil,
            let song = songs.first(where: { $0.id == "sevennationarmy" })
          {
            let key = "local.mak.GuitarLegend.tests.stats"
            UserDefaults(suiteName: key)?.removePersistentDomain(forName: key)
            play(song, simulateResult: true)
          }
          if CommandLine.arguments.contains("--touch-clock"), session == nil {
            let chart =
              CommandLine.arguments.first(where: { $0.hasPrefix("--clock-chart=") })?.split(
                separator: "="
              ).last.map(String.init) ?? "sevennationarmy"
            if let track = songs.first(where: { $0.id == chart }) { play(track) }
          }
        }
      #endif
      .onChange(of: selected?.id) { _, id in
        Sound.shared.play(id == nil ? "UI_Back_01" : "UI_Check_Box")
      }
      .onChange(of: favorites) { _, _ in Sound.shared.play("UI_Check_Box") }
      .onChange(of: onlyFav) { _, _ in Sound.shared.play("UI_Check_Box") }
  }
}

extension AudioPreparation {
  func load(_ song: Song, chart: Int) throws -> PlayResources {
    configure()
    return try PlayResources(song, index: chart)
  }

  func rearm(_ player: SongPlayer) -> Bool { player.prepareToPlay() }
}

struct PlayResources: Sendable {
  let show: SongShow
  let notes: [Note]
  let player: SongPlayer
  init(_ song: Song, index: Int, engine: AVAudioEngine = AVAudioEngine()) throws {
    guard song.scores.indices.contains(index) else { throw CocoaError(.fileReadCorruptFile) }
    guard Sprites.shared.road != nil else { throw CocoaError(.fileReadCorruptFile) }
    #if !LOCAL_RESOURCES
      let body = try PackVault.load(song.id)
      let book = try ScoreArchive(data: body.score)
      notes = try book.notes(index)
      show = try SongShow(book.timeline())
      player = try body.withAudio { url in
        try SongPlayer(TrackPlayer(url: url, bass: index >= 4, engine: engine))
      }
    #else
    let book = try ScoreArchive(url: resource(song.id + ".score", "Music"))
    notes = try book.notes(index)
    show = try SongShow(book.timeline())
    let name = song.id + ".m4a"
    do {
      player = SongPlayer(
        try TrackPlayer(url: resource(name, "Music"), bass: index >= 4, engine: engine))
    } catch {
      print("Using unfiltered song playback", error)
      player = SongPlayer(try AudioPreparation.player(name, folder: "Music"))
    }
    #endif
  }
}
@MainActor final class Session {
  let song: Song, index: Int, player: SongPlayer, delay: Int
  let show: SongShow
  let durationMS: Int
  var round: RoundState
  var summary = RoundSummary()
  let display: PlayDisplay
  private var cues = GameplayCues()
  var scoreMotion = ScoreMotion()
  var paused: Bool {
    get { display.paused }
    set { display.paused = newValue }
  }
  var done: Bool {
    get { display.done }
    set { display.done = newValue }
  }
  #if DEBUG
    private let clockProbe = CommandLine.arguments.contains("--touch-clock")
    private var nextProbe: TimeInterval = 0
  #endif

  func updateDisplay(at stamp: TimeInterval) {
    display.publish(round, interactive: lead == nil && !paused && !done)
    #if DEBUG
      if clockProbe && stamp >= nextProbe {
        nextProbe = stamp + 0.08
        display.diagnostic = diagnostics(round)
      }
    #endif
  }
  private var clock = PlaybackClock()
  private let transport = AudioCursor()
  private var scheduled: (host: TimeInterval, position: TimeInterval)?
  private var rearming = false
  private var queuedLead: LeadIn.Phase?
  private(set) var projectionMS = 0.0
  var time: Int { min(durationMS, max(0, Int(player.currentTime * 1000) - delay)) }
  convenience init(_ song: Song, _ index: Int, _ delay: Int) throws {
    self.init(song, index, delay, resources: try PlayResources(song, index: index))
  }
  init(_ song: Song, _ index: Int, _ delay: Int, resources: PlayResources) {
    self.song = song
    self.show = resources.show
    self.index = index
    self.delay = delay
    _ = Sound.shared
    round = RoundState(
      notes: resources.notes, difficulty: index % 4, beats: song.beats,
      baseScore: song.scores[index])
    player = resources.player
    player.volume = Sound.shared.music
    let mediaEnd = Int(player.duration * 1000)
    let chartEnd = round.notes.reduce(0) { max($0, $1.time + $1.length) }
    durationMS = min(mediaEnd, max(chartEnd, show.songEnd ?? mediaEnd))
    display = PlayDisplay(durationMS: durationMS)
    #if DEBUG
      if FrameProfiler.enabled { player.volume = 0 }
    #endif
    if CommandLine.arguments.contains("--silent-test") { player.volume = 0 }
    #if !RENDER_STILLS
      _ = RoadRenderer.shared
      if !UserDefaults.standard.bool(forKey: "focusMode") {
        ArtistMetal.shared?.prepare(
          style: Band.shared.style(bass: index >= 4), venue: show.venue(index))
      }
    #endif
  }
  private(set) var lead: LeadIn?
  private var leadCue = -1
  func prepare(_ phase: LeadIn.Phase) {
    guard !done, paused else { return }
    if rearming {
      queuedLead = phase
      return
    }
    transport.stop()
    #if DEBUG
      if FrameProfiler.enabled { FrameProfiler.shared.start() }
    #endif
    leadCue = -1
    let position = player.currentTime
    let device = player.deviceCurrentTime
    let now = ProcessInfo.processInfo.systemUptime
    let intro = LeadIn(phase: phase, began: now)
    let seconds = Double(intro.duration) / 1000
    // Queue audio before the count-in, including a resumed hold. Device
    // time and host uptime now describe the same first audible beat.
    scheduled = player.play(atTime: device + seconds) ? (now + seconds, position) : nil
    lead = intro
    paused = false
    updateDisplay(at: now)
  }
  func start() {
    #if DEBUG
      lastFrameMS = 0
      if FrameProfiler.enabled && lead == nil { FrameProfiler.shared.start() }
    #endif
    lead = nil
    clock = PlaybackClock()
    let host = ProcessInfo.processInfo.systemUptime
    if let scheduled {
      clock.sample(host: scheduled.host, audioMS: scheduled.position * 1000)
      self.scheduled = nil
    } else {
      paused = !player.play()
      guard !paused else { return }
      clock.sample(host: ProcessInfo.processInfo.systemUptime, audioMS: player.currentTime * 1000)
    }
    projectionMS = clock.frame(at: host, displayAt: nil, delay: delay, end: durationMS).draw
    updateDisplay(at: host)
  }
  func roadTime(at presentation: TimeInterval) -> Double {
    lead?.roadTime(at: presentation, delay: delay, frozen: round.lastTime) ?? projectionMS
  }
  func previewRound(at projected: Double) -> RoundState {
    guard lead?.phase == .intro || projected < 0 else { return round }
    var visual = round
    visual.lastTime = Int(projected.rounded(.down))
    visual.missed = -8000
    visual.flash = -8000
    visual.streakLostAt = -8000
    return visual
  }
  private func advanceLead(_ lead: LeadIn) {
    let ms = lead.elapsed
    if ms >= lead.duration {
      start()
      return
    }
    switch lead.phase {
    case .intro:
      if leadCue < 0 && ms >= 2000 {
        leadCue = 0
        Sound.shared.play("Highway_Intro")
      }
    case .resume:
      if lead.number(ms) != leadCue {
        leadCue = lead.number(ms)
        Sound.shared.play("Drumstick_Click")
      }
    }
  }
  func stop() {
    fade?.cancel()
    fade = nil
    queuedLead = nil
    transport.stop()
    if !rearming { player.stop() }
  }
  func pause() {
    queuedLead = nil
    guard !paused && !done else { return }
    lead = nil
    transport.stop()
    if let scheduled {
      // pause() alone leaves the old play(atTime:) boundary armed on
      // some routes. Cancel it and prepare off the rendering thread.
      player.stop()
      player.currentTime = scheduled.position
      self.scheduled = nil
      rearming = true
      Task { [weak self, player] in
        let ready = await AudioPreparation.shared.rearm(player)
        guard let self else { return }
        self.rearming = false
        let phase = self.queuedLead
        self.queuedLead = nil
        if let phase, ready { self.prepare(phase) }
      }
    } else {
      player.pause()
    }
    Sound.shared.stopEffects()
    Sound.shared.play("UI_Back_01")
    pad.reset()
    round.liftAll()
    filterSong(false)
    paused = true
  }
  func activate() {
    guard !paused && !done && lead == nil else { return }
    if round.meter.ready {
      let before = round.meter
      round.activate()
      GameplayCues.meter(from: before, to: round.meter) { Sound.shared.play($0) }
    }
  }
  private var progressStore: UserDefaults {
    #if DEBUG
      if CommandLine.arguments.contains("--postgame-clock")
        || CommandLine.arguments.contains("--touch-clock"),
        let temporary = UserDefaults(suiteName: "local.mak.GuitarLegend.tests.stats")
      {
        return temporary
      }
    #endif
    if CommandLine.arguments.contains("--render-stills"),
      let temporary = UserDefaults(suiteName: "local.mak.GuitarLegend.render.stats")
    {
      return temporary
    }
    return .standard
  }
  var pad = FretPad<ObjectIdentifier>()
  #if DEBUG
    var frameCount = 0, largeFrames = 0, lastFrameMS = 0, worstFrameMS = 0
    var contactTime = -1, contactUptime = -1, contactDelay = -1, contactLane = -1
    func diagnostics(_ r: RoundState) -> String {
      let uptime = Int(ProcessInfo.processInfo.systemUptime * 1000)
      let values = [
        r.lastTime, r.hits, r.missedNotes, r.wrongTaps, uptime, contactTime, contactUptime,
        contactDelay, contactLane, r.sustainPoints, r.energy, r.heldMS, r.whammyMS, r.whammyHits,
        r.slideHits, r.strumHits, r.effects.count,
      ]
      return (values + [frameCount, largeFrames, worstFrameMS]).map(String.init).joined(
        separator: ",")
    }
  #endif
  private func soundChanges(_ old: GameplayCues.State) {
    if old.damped != round.damped { filterSong(round.damped) }
    #if DEBUG
      let profileSound = FrameProfiler.enabled && round.faults > old.faults
      if profileSound { FrameProfiler.shared.miss() }
      let before = profileSound ? ProcessInfo.processInfo.systemUptime : 0
      defer {
        if profileSound {
          FrameProfiler.shared.add("sound", ProcessInfo.processInfo.systemUptime - before)
        }
      }
    #endif
    cues.update(from: old, to: round) { Sound.shared.play($0) }
    Sound.shared.whammy(round.whammying)
  }
  private func filterSong(_ enabled: Bool) {
    player.enqueueFilter(enabled)
  }
  func touch(
    _ id: ObjectIdentifier, _ phase: FretPad<ObjectIdentifier>.Phase,
    x: CGFloat, y: CGFloat, timestamp: TimeInterval, simultaneous: Int = 0
  ) {
    guard !paused && !done && lead == nil else { return }
    let old = GameplayCues.State(round)
    // UITouch timestamps share the monotonic uptime clock. Offset the audio
    // cursor by the actual delivery delay rather than the current render frame.
    let now = ProcessInfo.processInfo.systemUptime
    let stamp =
      clock.running ? clock.event(at: timestamp, now: now, delay: delay, end: durationMS) : time
    #if DEBUG
      if phase == .began {
        contactTime = stamp
        contactUptime = Int(timestamp * 1000)
        contactDelay = Int(max(0, now - timestamp) * 1000)
        contactLane = FretPad<ObjectIdentifier>.lane(x)
      }
    #endif
    pad.handle(id, phase, x: x, y: y, time: stamp, simultaneous: simultaneous, round: &round)
    soundChanges(old)
    #if DEBUG
      if phase == .began && clockProbe { display.diagnostic = diagnostics(round) }
    #endif
  }
  func input(_ lane: Int, _ move: Int) {
    guard !paused && !done && lead == nil else { return }
    let old = GameplayCues.State(round)
    let now = time
    round.advance(now)
    if move != 0 && !round.held.isEmpty {
      for lane in round.held.keys { round.wiggle(lane, at: now, direction: move) }
    } else if move != 0, round.cursor < round.notes.count,
      round.notes[round.cursor].direction == -move,
      now >= round.notes[round.cursor].time - round.window(round.notes[round.cursor], early: true)
    {
      round.stray(lane, at: now)
    } else {
      round.press(lane, at: now, movement: move)
    }
    soundChanges(old)
  }
  #if os(macOS)
    func releaseKey(_ lane: Int) {
      guard !paused && !done && lead == nil else { return }
      let old = GameplayCues.State(round)
      round.advance(time)
      if round.partial == 1 << lane { round.stray(lane, at: time) }
      round.release(lane)
      soundChanges(old)
    }
  #endif
  func tick(presentAt: TimeInterval? = nil) {
    guard !paused && !done else { return }
    if let lead {
      advanceLead(lead)
      if self.lead != nil || paused { return }
    }
    let host = ProcessInfo.processInfo.systemUptime
    var stoppedAt: Double?
    if presentAt != nil {
      transport.start(player)
      if let sample = transport.take() {
        if sample.playing {
          clock.sample(host: sample.host, audioMS: sample.milliseconds)
        } else {
          stoppedAt = sample.milliseconds
        }
      }
    } else {
      let sample = player.positionSample()
      if sample.playing {
        clock.sample(host: host, audioMS: sample.seconds * 1000)
      } else {
        stoppedAt = sample.seconds * 1000
      }
    }
    // An output device can vanish between two drawables. Don't advance
    // judgement from wall time while the song is silent. Resume from
    // the last chart position, undoing the calibration offset exactly.
    if let stoppedAt, round.lastTime < durationMS - 700, stoppedAt < Double(durationMS - 700) {
      let frame = round.lastTime
      pause()
      if frame > 0 { player.currentTime = max(0, Double(frame + delay) / 1000) }
      return
    }
    let position = clock.frame(at: host, displayAt: presentAt, delay: delay, end: durationMS)
    projectionMS = position.draw
    #if DEBUG
      let frameMS = Int(ProcessInfo.processInfo.systemUptime * 1000)
      if FrameProfiler.enabled {
        FrameProfiler.shared.frame("tick", ProcessInfo.processInfo.systemUptime)
      }
      if lastFrameMS != 0 && round.lastTime > 500 {
        let span = frameMS - lastFrameMS
        worstFrameMS = max(worstFrameMS, span)
        if span > 50 { largeFrames += 1 }
        frameCount += 1
      }
      lastFrameMS = frameMS
    #endif
    let old = GameplayCues.State(round)
    pad.tick(position.play, round: &round)
    soundChanges(old)
    if round.lastTime >= durationMS || stoppedAt != nil {
      transport.stop()
      round.advance(durationMS + 251)
      pad.reset()
      round.liftAll()
      filterSong(false)
      Sound.shared.stopEffects()
      summary = CareerProgress.save(song.id, index: index, round: round, store: progressStore)
      done = true
      fadeOutro()
      Sound.shared.play("PostGame_End_Song_Flash")
    }
  }
  private var fade: Task<Void, Never>?
  private func fadeOutro() {
    guard player.isPlaying else { return }
    let remaining = player.duration - player.currentTime
    guard remaining > 0.1 else { return }
    // Let the last note ring over the result transition. The asset is not
    // cut and a retry or exit still stops the old player immediately.
    let length = min(2.5, remaining)
    let volume = player.volume
    let began = ContinuousClock.now
    fade = Task { [weak player] in
      while let player, !Task.isCancelled {
        let span = began.duration(to: .now)
        let progress = min(1.0, span / .seconds(length))
        player.volume = volume * (1 - Float(progress))
        if progress >= 1 {
          player.stop()
          return
        }
        try? await Task.sleep(for: .milliseconds(16))
      }
    }
  }
}
