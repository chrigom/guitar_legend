import SwiftUI

/// A leading-edge pop for the original custom headers. Keep the gesture
/// away from the fret pad. Vertical lists and the photo-booth drag still
/// receive touches started anywhere else.
private struct MenuSwipe: ViewModifier {
  let enabled: Bool
  let back: () -> Void
  @Environment(\.quietStage) private var reduceMotion
  @GestureState(resetTransaction: Transaction(animation: .easeOut(duration: 0.18))) private
    var distance: CGFloat = 0
  @State private var width: CGFloat = 0

  private func horizontal(_ gesture: DragGesture.Value) -> Bool {
    enabled && width > 0 && gesture.startLocation.x < min(36, width * 0.08)
      && gesture.translation.width > 0
      && abs(gesture.translation.height) < gesture.translation.width * 0.70
  }
  func body(content: Content) -> some View {
    #if os(iOS)
      content
        // The row moves with the finger. Without cancelling the underlying
        // button, SwiftUI can deliver its tap as the back drag ends.
        .disabled(distance > 0)
        .background(
          GeometryReader { geo in
            Color.clear
              .onChange(of: geo.size.width, initial: true) { _, w in width = w }
          }
        )
        .contentShape(Rectangle())
        .offset(x: reduceMotion ? 0 : distance)
        .simultaneousGesture(
          DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($distance) { value, current, _ in
              if horizontal(value) { current = min(width, value.translation.width) }
            }
            .onEnded { value in
              guard horizontal(value), value.translation.width > width * 0.13,
                max(value.translation.width, value.predictedEndTranslation.width) > width * 0.35
              else { return }
              back()
            }
        )
        // The escape action belongs to the page. Without a container,
        // SwiftUI can make each caption look like an actionable element.
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { if enabled { back() } }
    #else
      content
    #endif
  }
}

extension View {
  /// Preserve the native scroll position behind a pushed page. The outgoing
  /// menu may remain visible during the push, but its controls are inactive.
  func coveredByMenu(_ covered: Bool) -> some View {
    opacity(covered ? 0 : 1)
      .allowsHitTesting(!covered)
      .accessibilityElement(children: covered ? .ignore : .contain)
      // Do not unhide a nested list that is itself behind a detail page.
      .accessibilityHidden(true, isEnabled: covered)
  }

  func menuBack(enabled: Bool = true, _ action: @escaping () -> Void) -> some View {
    modifier(MenuSwipe(enabled: enabled, back: action))
  }
}
