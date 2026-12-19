import Foundation

/// The app and command-line tests consume exactly the same compiled data.
func resource(_ name: String, _ folder: String = "Art") -> URL {
  #if LOCAL_RESOURCES
    let base = URL(filePath: "Resources", directoryHint: .isDirectory)
  #else
    let base = Bundle.main.resourceURL!
  #endif
  return base.appending(path: folder, directoryHint: .isDirectory).appending(path: name)
}

import os

// Loaded from the authenticated starter pack before the first menu is mounted.
enum ConcertText {
  private static let pages = OSAllocatedUnfairLock(initialState: [String: Data]())
  static func mount(career: Data, credits: Data) {
    pages.withLock { $0 = ["Career": career, "Credits": credits] }
  }
  static func read(_ name: String) throws -> Data {
    if let data = pages.withLock({ $0[name] }) { return data }
    return try Data(contentsOf: resource("Concert/" + name + ".plist"))
  }
}
