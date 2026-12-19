#if DEBUG
  import Foundation
  import Synchronization

  /// Short on-device profiles are opt-in. Time each stage independently so
  /// a slow sound start can be distinguished from GPU or compositor pressure.
  final class FrameProfiler: Sendable {
    static let enabled = CommandLine.arguments.contains("--frame-profile")
    static let shared = FrameProfiler()
    private let state = Mutex(Measurements())
    private struct Measurements {
      var values: [String: [Int]] = [:]
      var previous: [String: Double] = [:]
      var origin = 0.0
      var active = false
      var lastMiss = -1.0
      var missedFrames = 0
      var notPresented = 0
      var displaySpan = 0.0
      var nearMiss = 0
      var slowest = [String: (ms: Int, at: Int)]()
      var delayed = [Int]()

      mutating func note(_ name: String, _ ms: Int, _ at: Double) {
        guard ms >= 5 else { return }
        let time = Int((at - origin) * 1000)
        if ms > (slowest[name]?.ms ?? 0) { slowest[name] = (ms, time) }
        if name == "display", ms > 12 {
          missedFrames += 1
          if at >= lastMiss, at - lastMiss < 0.040 { nearMiss += 1 }
          if delayed.count < 10 { delayed.append(time) }
        }
      }
    }
    func start() {
      state.withLock { samples in
        samples = Measurements()
        samples.origin = ProcessInfo.processInfo.systemUptime
        samples.active = true
      }
      // Collect a trace without XCTest snapshots interrupting the main
      // run loop. Only the test container can be read by the test script.
      if let option = CommandLine.arguments.first(where: { $0.hasPrefix("--capture-seconds=") }),
        let value = Double(option.dropFirst("--capture-seconds=".count)), (5...160).contains(value)
      {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + value) { [weak self] in
          guard let self,
            let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
          else { return }
          try? Data(self.report().utf8).write(
            to: root.appendingPathComponent("FrameProbe.json"), options: .atomic)
        }
      }
    }
    func miss(at time: Double = ProcessInfo.processInfo.systemUptime) {
      state.withLock { samples in samples.lastMiss = time }
    }
    func add(_ name: String, _ duration: Double) {
      state.withLock { samples in
        if samples.active, duration.isFinite, duration >= 0 {
          if samples.values[name, default: []].count < 36000 {
            let ms = Int((duration * 1000).rounded())
            samples.values[name, default: []].append(ms)
            if ms >= 5 && name != "refresh" {
              samples.note(name, ms, ProcessInfo.processInfo.systemUptime)
            }
          }
        }
      }
    }
    func presented(at time: Double) {
      // Metal reports a zero timestamp when a drawable never reached the panel.
      guard time.isFinite, time > 0 else {
        state.withLock { if $0.active { $0.notPresented += 1 } }
        return
      }
      frame("display", time)
    }
    func frame(_ name: String, _ timestamp: Double) {
      state.withLock { samples in
        guard samples.active, timestamp.isFinite, timestamp > samples.origin + 0.5,
          timestamp > samples.previous[name, default: 0] else { return }
        if let old = samples.previous[name],
          samples.values[name, default: []].count < 36000
        {
          let ms = Int(((timestamp - old) * 1000).rounded())
          samples.values[name, default: []].append(ms)
          if name == "display" { samples.displaySpan += timestamp - old }
          if name == "highway" {
            // Only count full intervals after judgement. The first
            // callback may span the miss, so leave it out of both sets.
            let elapsed = old - samples.lastMiss
            if elapsed >= 0 && elapsed < 0.040 {
              samples.values["afterMiss", default: []].append(ms)
            } else if elapsed >= 0.060 {
              samples.values["awayFromMiss", default: []].append(ms)
            }
          }
          if ms > 12 { samples.note(name, ms, timestamp) }
        }
        samples.previous[name] = timestamp
      }
    }
    func report() -> String {
      let (captured, additional) = state.withLock { samples -> ([String: [Int]], [String: Int]) in
        var stats = [String: Int]()
        if samples.notPresented > 0 || samples.displaySpan > 0 {
          stats["displayNotPresented"] = samples.notPresented
        }
        if let intervals = samples.values["display"], samples.displaySpan > 0 {
          // Keep the original timestamps. Rounding each 8.33 ms frame to 8
          // before averaging would report 125 Hz on a 120 Hz device.
          let rate = Double(intervals.count) / samples.displaySpan
          stats["displayFPS100"] = Int((min(rate, 1000) * 100).rounded())
          stats["displayOver12"] = samples.missedFrames
          stats["delaysWithin40msOfMiss"] = samples.nearMiss
        }
        for (key, value) in samples.slowest { stats[key + "WorstAt"] = value.at }
        for (n, t) in samples.delayed.enumerated() { stats["gap" + String(n)] = t }
        return (samples.values, stats)
      }
      var report = additional
      for (name, times) in captured where !times.isEmpty {
        let v = times.sorted()
        report[name + "Count"] = v.count
        report[name + "Max"] = v.last
        report[name + "P50"] = v[v.count / 2]
        report[name + "P99"] = v[v.count * 99 / 100]
        report[name + "Over25"] = v.filter { $0 > 25 }.count
        report[name + "Over50"] = v.filter { $0 > 50 }.count
      }
      guard let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
      else { return "{}" }
      return String(decoding: data, as: UTF8.self)
    }
  }
#endif
