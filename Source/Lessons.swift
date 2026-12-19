import Metal
import SwiftUI

struct Chapter: Sendable {
  enum Illustration: Sendable {
    case logo
    case glyph(StageGlyph)
    case symbol(String)
    case highway(RoadLesson)
  }
  struct Page: Sendable {
    let title: String, illustration: Illustration, body: String
    init(_ title: String, _ visual: Illustration, _ text: String) {
      self.title = title
      illustration = visual
      body = text
    }
  }
  let title, subtitle: String
  let icon: StageGlyph
  let pages: [Page]
  init(_ title: String, _ subtitle: String, _ icon: StageGlyph, _ pages: [Page]) {
    self.title = title
    self.subtitle = subtitle
    self.icon = icon
    self.pages = pages
  }
  static let all: [Chapter] = [
    Chapter(
      "Welcome", "Your first show", .play,
      [
        Page(
          "Welcome", .logo,
          "Welcome to Guitar Legend. Pick a song, choose guitar or bass and play along with the band."
        ),
        Page(
          "Play", .glyph(.play),
          "Tap Play on the main stage. Open a song to hear a preview and choose your difficulty."),
        Page(
          "Backstage", .glyph(.backstage),
          "Build a stage outfit, take a band photo or check your career stats."),
        Page(
          "Challenges", .glyph(.trophy),
          "Choose a goal for an instrument or a specific song. The game tracks your progress as you play."
        ),
        Page(
          "Community", .glyph(.community),
          "Find your best local scores here. Tap a record to open the song with the same instrument and difficulty."
        ),
        Page(
          "News", .glyph(.inbox),
          "The envelope on the main stage leads to your song library, these lessons and settings."),
        Page(
          "Going Back", .glyph(.back),
          "Tap the arrow in the top left. On iPhone you can also swipe right from the left edge of a menu."
        ),
      ]),
    Chapter(
      "Basics", "Taps, strums, holds and slides", .instrument,
      [
        Page(
          "Basics", .highway(.notes),
          "Watch the four lanes. Play each note as it reaches the matching circle near the bottom of the fretboard."
        ),
        Page(
          "Tap Notes", .highway(.tap),
          "Tap the circle in the same lane as the round note. Aim for the moment the two centers meet."
        ),
        Page(
          "Tap Chords", .highway(.chord),
          "Two notes side by side form a chord. Tap both lanes together with two fingers."),
        Page(
          "Strum Notes", .highway(.strum),
          "Swipe across the arrow in its direction as it reaches the circles. Keep your finger down to reverse direction for the next arrow."
        ),
        Page(
          "Boost", .highway(.stars),
          "Play the entire run of star notes to earn energy. A blue button appears when you have enough."
        ),
        Page(
          "Hold Lines", .highway(.hold),
          "Tap the head of the note on time. Keep your finger on the line for extra energy until its tail passes the circles."
        ),
        Page(
          "Accent Notes", .highway(.accent),
          "The orange bar spans all four lanes. Tap anywhere along it as it reaches the circles."),
        Page(
          "Slide Lines", .highway(.slide),
          "Hit the first note and keep your finger down. Follow the pink line sideways across the circles to reach the next note."
        ),
      ]),
    Chapter(
      "Boost", "Collect energy and double your score", .star,
      [
        Page(
          "Boost", .highway(.power),
          "Activate Boost to double your multiplier. The fretboard and the notes light up in blue."
        ),
        Page(
          "Star Notes", .highway(.stars),
          "Play every star in a phrase without a miss. Completing a phrase adds energy to the meter on the right."
        ),
        Page(
          "Boost Meter", .highway(.charge),
          "The blue meter shows your energy. Fill at least half the meter to unlock the star button."
        ),
        Page(
          "Activation", .highway(.ready),
          "Tap the glowing blue strip just above the circles to use Boost. You can keep playing notes with your other hand."
        ),
        Page(
          "Double Points", .highway(.double),
          "At a 4× multiplier, Boost takes you to 8×. Use it during a busy part of the song."),
        Page(
          "Hold Lines", .highway(.held),
          "Hold the line at the circles to build more energy. You can do this even while Boost is active."
        ),
        Page(
          "String Bends", .highway(.whammy),
          "Move your finger back and forth along the row of circles while holding a long note. This earns extra energy."
        ),
      ]),
    Chapter(
      "In-Game Display", "Score, streak, timer and pause", .stats,
      [
        Page(
          "Your Show", .highway(.notes),
          "Watch the top of the screen for your score, accuracy and time remaining. Your streak and energy sit beside the lanes."
        ),
        Page(
          "Score", .symbol("number"),
          "Each note adds to the score at the top right. A long note keeps scoring after you hit its head."
        ),
        Page(
          "Score Multiplier", .highway(.bonus),
          "Each set of ten consecutive hits raises your multiplier. Reach 30 hits for 4×."),
        Page(
          "Star Rating", .glyph(.star),
          "The five stars across the top fill as your score grows. The score needed depends on the chart."
        ),
        Page(
          "Note Streak", .highway(.streak),
          "The number above the multiplier shows your streak. A miss breaks the streak and resets your multiplier."
        ),
        Page(
          "Timer", .symbol("timer"),
          "The bar below the stars follows the track. The timer on the right counts down to the end."
        ),
        Page(
          "Accuracy", .symbol("scope"),
          "The percentage on the left shows how many notes you have played successfully out of the notes so far."
        ),
        Page(
          "Tap Timing", .symbol("metronome"),
          "Pause or open Stats after a song to check your single taps. The green bar counts hits within 30 ms of the beat."
        ),
        Page(
          "Pause", .glyph(.pause),
          "Tap Pause to take a break. Resume after the countdown, restart the song or quit to the song screen."
        ),
      ]),
    Chapter(
      "Ranks and Challenges", "Goals, medals and skill points", .trophy,
      [
        Page(
          "Rock Ranks", .glyph(.rank),
          "Guitar and bass have separate ranks. Skill points earned on one instrument advance that instrument."
        ),
        Page(
          "Skill Points", .symbol("bolt.fill"),
          "After a song, check Notes and Challenges to see where your skill points came from."),
        Page(
          "Challenges", .glyph(.trophy),
          "Open Challenges on the main stage. Look for an instrument goal or browse the list by song."
        ),
        Page(
          "Your Rank", .glyph(.rank),
          "Choose Rank on the results screen to see your progress towards the next rank."),
        Page(
          "Finding a Goal", .symbol("magnifyingglass"),
          "In By Song, search by track or artist. Sort by progress to see which songs you have already worked on."
        ),
        Page(
          "Suggested challenges", .symbol("shuffle"),
          "Tap Suggest a challenge to find a new arrangement or your next medal. You can try another suggestion before you play."
        ),
        Page(
          "Criteria", .symbol("checkmark.circle.fill"),
          "Check the instrument, difficulty and target before you play. Unavailable options are dimmed for that goal."
        ),
        Page(
          "Rewards", .symbol("medal.fill"),
          "Swipe from Criteria to Rewards to see the medals and skill points available at each tier."
        ),
      ]),
    Chapter(
      "Backstage", "Customize your musician", .backstage,
      [
        Page(
          "Dressing Room", .symbol("tshirt.fill"),
          "Open Backstage and choose Dressing Room to change clothes, hair and instruments."),
        Page(
          "Your Musician", .symbol("person.fill"),
          "Switch musicians with the buttons below the stage. Each musician keeps a separate outfit."
        ),
        Page(
          "Changing Gear", .glyph(.instrument),
          "Browse the categories and tap a piece to try it on. The checkmark shows the current selection."
        ),
        Page(
          "Changing Color", .symbol("paintpalette.fill"),
          "Choose a swatch to change a color. Auto restores the suggested color for the item."),
        Page(
          "Photo Booth", .symbol("camera.fill"),
          "Choose a pose, switch instruments and adjust the zoom. Tap Take Photo when the shot looks right."
        ),
        Page(
          "Band Photo", .symbol("photo.fill"),
          "Review the photo, then choose Save or Retake. A saved photo appears in Career Stats on this device."
        ),
        Page(
          "Career Stats", .glyph(.stats),
          "Check your totals or choose Song Stats to compare your best performance on each chart."),
      ]),
    Chapter(
      "Song Library", "Search, preview and save favorites", .song,
      [
        Page(
          "Find a Song", .symbol("magnifyingglass"),
          "Search by song title, artist or a few words from both. Clear the search to see the full library."
        ),
        Page(
          "Favorites", .symbol("heart.fill"),
          "Tap the heart on a song to save it. Tap the heart beside the search field to filter the list."
        ),
        Page(
          "Sorting", .glyph(.name),
          "Use the bottom tabs to sort by title, artist, rank or intensity. Rank uses your selected instrument and difficulty."
        ),
        Page(
          "Preview", .glyph(.headphones),
          "Open a song to hear a sample. Tap its playback control to pause or continue the preview."
        ),
        Page(
          "Download All", .symbol("arrow.down.to.line"),
          "In Store, tap Download all to see the total size. Cancel keeps finished tracks. Tap again to get the rest."
        ),
        Page(
          "Shuffle", .glyph(.shuffle),
          "Use Shuffle to pick a song from the current list. It also works with search and favorites."
        ),
        Page(
          "Difficulty", .glyph(.expert),
          "Choose Easy, Medium, Hard or Expert. Each instrument and difficulty has its own note chart and best score."
        ),
      ]),
    Chapter(
      "Settings", "Sound, timing and screen position", .headphones,
      [
        Page(
          "Sound", .symbol("speaker.wave.2.fill"),
          "Adjust music and effects separately. Tap Test Miss several times to hear the different string sounds."
        ),
        Page(
          "Fret Height", .symbol("arrow.up.arrow.down"),
          "On an iPhone with a home indicator, adjust the row of circles to suit your grip. Try the presets while paused."
        ),
        Page(
          "Audio Timing", .symbol("metronome.fill"),
          "If notes reach the circles before you hear them, increase audio calibration. If they arrive late, decrease it."
        ),
        Page(
          "Fine Tuning", .symbol("slider.horizontal.3"),
          "Use the plus and minus buttons to change timing in 5 ms steps. Reset returns the offset to zero."
        ),
        Page(
          "Focus Mode", .symbol("eye.slash.fill"),
          "Turn on Focus Mode before playing or while paused to hide the concert and keep just the fretboard."),
        Page(
          "Last Played", .symbol("clock.arrow.circlepath"),
          "Tap the clock on Home to reopen your last song and difficulty. Clearing this shortcut keeps your scores."
        ),
        Page(
          "Solid Controls", .symbol("circle.lefthalf.filled"),
          "Prefer a solid background behind buttons? Turn on Solid controls in Settings. System contrast settings also apply."
        ),
        Page(
          "Graphics", .symbol("sparkles"),
          "Use the HD switch in the Dressing Room to compare the musician’s original and enhanced details."
        ),
      ]),
  ]
}

/// One offscreen Metal pass when a lesson becomes visible. No timer or
/// audio player. The diagram shares all art and transforms with gameplay.
enum RoadLesson: CaseIterable, Sendable {
  case notes, tap, chord, strum, stars, hold, accent, slide, power, charge, ready, double, held,
    whammy, bonus, streak

  var sample: RoundState {
    let events: [[Int]]
    switch self {
    case .tap: events = [[1500, 0, 2, 0]]
    case .chord: events = [[1500, 0, 5, 0], [1830, 0, 10, 0]]
    case .strum: events = [[1500, 0, 3, 16], [1810, 0, 12, 8]]
    case .hold: events = [[1500, 720, 4, 0]]
    case .accent: events = [[1500, 0, 16, 0], [1800, 0, 2, 0]]
    case .slide:
      events = [[1500, 0, 2, 0], [1700, 0, 4, 64], [1900, 0, 1, 64], [2100, 0, 2, 64]]
    case .stars: events = [[1500, 0, 4, 1], [1760, 0, 2, 1], [2020, 0, 1, 1]]
    case .held, .whammy: events = [[1150, 1100, 2, 0]]
    case .ready: events = [[1780, 0, 4, 0], [2070, 0, 1, 0]]
    default: events = [[1500, 0, 1, 0], [1690, 0, 2, 0], [1880, 0, 4, 0], [2070, 0, 8, 0]]
    }
    var game = RoundState(notes: events.map { Note($0) }, difficulty: 3)
    game.advance(900)
    if self == .power || self == .double || self == .ready {
      game.addEnergy(80)
      if self != .ready { game.activate() }
    }
    if self == .held || self == .whammy {
      game.press(1, at: 1150)
      if self == .whammy { game.wiggle(1, at: 1430) }
    }
    if self == .charge { game.addEnergy(40) }
    if self == .bonus { game.streak = 15 }
    if self == .streak { game.streak = 26 }
    if self == .double { game.streak = 41 }
    game.advance(1500)
    return game
  }

  @MainActor func shot(scale: Int) async -> CGImage? {
    guard !Task.isCancelled, let stage = ArtistMetal.shared, let road = RoadRenderer.shared else {
      return nil
    }
    let width = 320 * scale
    let height = 240 * scale
    let desc = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
    desc.usage = .renderTarget
    desc.storageMode = .shared
    guard let output = stage.device.makeTexture(descriptor: desc),
      let cmd = stage.queue.makeCommandBuffer()
    else { return nil }
    let batch = RoadBatch()
    batch.build(sample, logicalHeight: 240, projected: 1500, rise: 0)
    road.encode(batch, background: nil, target: output, command: cmd)
    let ready = await withCheckedContinuation { wait in
      cmd.addCompletedHandler { buffer in wait.resume(returning: buffer.status == .completed) }
      cmd.commit()
    }
    guard ready && !Task.isCancelled else { return nil }
    var data = Data(count: width * height * 4)
    data.withUnsafeMutableBytes { p in
      output.getBytes(
        p.baseAddress!, bytesPerRow: 4 * width, from: MTLRegionMake2D(0, 0, width, height),
        mipmapLevel: 0)
    }
    return CGImage(
      width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4 * width,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGBitmapInfo(
        rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue
          | CGBitmapInfo.byteOrder32Little.rawValue),
      provider: CGDataProvider(data: data as CFData)!, decode: nil, shouldInterpolate: true,
      intent: .defaultIntent)
  }
}
