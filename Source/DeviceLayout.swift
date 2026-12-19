import SwiftUI

// Read the container once, above all views that extend into the safe area.
// Controls always use the unobstructed geometry. Decorative surfaces can
// occupy the whole display independently, including rounded corners.
private struct ScreenInsets: EnvironmentKey {
  static let defaultValue = EdgeInsets()
}
extension EnvironmentValues {
  var screenInsets: EdgeInsets {
    get { self[ScreenInsets.self] }
    set { self[ScreenInsets.self] = newValue }
  }
}

struct DeviceTrim: View {
  var lobby: Bool = false
  var paintBottom: Bool = true
  @Environment(\.screenInsets) private var insets
  var body: some View {
    GeometryReader { geo in
      let w = geo.size.width
      if insets.top > 0 && !lobby {
        Panel(upper: true)
          .frame(width: w, height: insets.top + 0.5)
          .position(x: w / 2, y: -insets.top / 2)
      }
      if paintBottom && !lobby && insets.bottom > 0 && insets.bottom < 80 {
        Panel(upper: false)
          .frame(width: w, height: insets.bottom + 0.5)
          .position(x: w / 2, y: geo.size.height + insets.bottom / 2)
      }
    }.allowsHitTesting(false).accessibilityHidden(true)
  }

  private struct Panel: View {
    let upper: Bool
    var body: some View {
      if upper {
        LinearGradient(
          colors: [Color(rgb: 0x131418), StageInk.deck],
          startPoint: .top, endPoint: .bottom)
      } else {
        Color(rgb: 0x090A0C)
      }
    }
  }
}
