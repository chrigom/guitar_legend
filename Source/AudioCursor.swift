import AVFoundation
import Foundation
import Synchronization

/// Read the transport away from the render thread. A frame consumes at
/// most one timestamped reading. If a hardware query is delayed, the
/// display and touch clock keep moving from their previous anchor.
@MainActor final class AudioCursor {
  struct Reading {
    let host: TimeInterval
    let milliseconds: Double
    let playing: Bool
  }
  private let queue = DispatchQueue(label: "local.guitarlegend.audio.position", qos: .userInitiated)
  private final class Inbox: Sendable { let reading = Mutex<Reading?>(nil) }
  private var inbox: Inbox?
  private var timer: DispatchSourceTimer?

  func start(_ player: SongPlayer) {
    guard timer == nil else { return }
    let slot = Inbox()
    inbox = slot
    let task = DispatchSource.makeTimerSource(queue: queue)
    task.schedule(deadline: .now() + 0.024, repeating: .milliseconds(40), leeway: .milliseconds(3))
    // DispatchSource's Objective-C callback must not inherit @MainActor.
    task.setEventHandler { @Sendable [weak player] in
      guard let player else { return }
      let a = ProcessInfo.processInfo.systemUptime
      let (playing, time) = player.positionSample()
      let b = ProcessInfo.processInfo.systemUptime
      #if DEBUG
        if FrameProfiler.enabled { FrameProfiler.shared.add("audioRead", b - a) }
      #endif
      // An uncertain sample must not move all notes by half the stall.
      // A stopped engine is an interruption even if the driver spent
      // longer than 10 ms answering during a device reconfiguration.
      guard !playing || b - a < 0.010 else { return }
      let observation = Reading(host: (a + b) * 0.5, milliseconds: time * 1000, playing: playing)
      slot.reading.withLock { $0 = observation }
    }
    timer = task
    task.activate()
  }
  func take() -> Reading? {
    guard let inbox else { return nil }
    return inbox.reading.withLockIfAvailable { reading -> Reading? in
      defer { reading = nil }
      return reading
    } ?? nil
  }
  func stop() {
    guard let timer else { return }
    timer.cancel()
    self.timer = nil
    // A previous callback can finish later, but never publish into a
    // different playback session. SongPlayer serializes any pending read.
    inbox = nil
  }
  isolated deinit { timer?.cancel() }
}
