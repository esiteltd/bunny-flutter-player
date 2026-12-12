// bunny_stream_player patch: NOT part of upstream bunny-stream-ios.
// Applied by tool/vendor_bunny_ios.sh from tool/patches/bunny-stream-ios/. See ios/VENDORED.md.
import SwiftUI

/// Lets the host app own fullscreen.
///
/// When set with ``SwiftUI/View/bunnyFullscreenToggle(_:)``, the player's fullscreen button shows
/// `isFullscreen` and calls `onToggle` instead of presenting the SDK's own `fullScreenCover`.
/// The button keeps the SDK's icons and styling and fades with the rest of the controls.
public struct BunnyFullscreenToggle {
  public var isFullscreen: Bool
  public var onToggle: () -> Void

  public init(isFullscreen: Bool, onToggle: @escaping () -> Void) {
    self.isFullscreen = isFullscreen
    self.onToggle = onToggle
  }
}

private struct BunnyFullscreenToggleKey: EnvironmentKey {
  static let defaultValue: BunnyFullscreenToggle? = nil
}

extension EnvironmentValues {
  var bunnyFullscreenToggle: BunnyFullscreenToggle? {
    get { self[BunnyFullscreenToggleKey.self] }
    set { self[BunnyFullscreenToggleKey.self] = newValue }
  }
}

public extension View {
  /// Routes the player's fullscreen button to the host. Pass `nil` for the SDK's default behavior.
  func bunnyFullscreenToggle(_ toggle: BunnyFullscreenToggle?) -> some View {
    environment(\.bunnyFullscreenToggle, toggle)
  }
}
