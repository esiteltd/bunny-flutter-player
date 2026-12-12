## 0.2.0 (unreleased)

* **Inline player (YouTube-style).** New `BunnyPlayerView` embeds the native Bunny player in the
  widget tree (Android: Hybrid Composition, required for Widevine; iOS: `UiKitView`).
* New `BunnyPlayerController` (`ChangeNotifier` / `ValueListenable<BunnyPlayerValue>`): `load`,
  `play`, `pause`, `seekTo`, `getState`, `enterFullscreen` / `exitFullscreen` /
  `toggleFullscreen`, a per-view `events` stream, and a playlist (`setPlaylist`, `jumpTo`,
  `next`, `previous`, `currentIndex`, `hasNext`) with "Up next" autoplay (`autoplayNext`,
  `autoplayCountdown`, `cancelAutoplay`). Calls made before the native view exists are queued.
* New `BunnyPlayerLayout`: the player inline at 16:9 with your content below, and the same view
  filling the screen in fullscreen without restarting playback. Rotating enters or exits
  fullscreen. Back exits fullscreen first. Immersive system UI, orientation handling, and the
  body's scroll position survives.
* Double-tap seek (±10 s), swipe up and down for fullscreen, and brightness and volume swipes
  (Android, fullscreen).
* "Up next in 5" autoplay card (`BunnyUpNextOverlay`), with an optional
  `BunnyPlayerConfig.thumbnailUrl`.
* `BunnyPlayerEventType` gains `ready`, `fullscreenRequested`, `fullscreenExitRequested` and
  `seekGesture`. `BunnyPlayerEvent` gains `delta`. Fields of an unexpected type are ignored when
  parsing. Exhaustive `switch`es over `BunnyPlayerEventType` need the new cases.
* `BunnyPlayerConfig.copyWith`.
* The full-screen `BunnyStreamPlayer.play()` API is unchanged.
* Example app: a new "YouTube-style" tab with a playlist demo.

## 0.1.0

* Initial release.
* `BunnyStreamPlayer.play` opens a Bunny Stream video full-screen in the
  official native Bunny SDK player (an Android `Activity` / an iOS
  `UIViewController`) and completes with a `BunnyPlaybackResult` (last
  position, duration, completed) when the screen is closed.
* `BunnyStreamPlayer.dismiss` closes the player from Dart.
* `BunnyStreamPlayer.events` stream of best-effort playback events.
* Supports embed view token authentication (`token` + `expires`), referer
  for hotlink-protected libraries, custom headers and a start/resume position.
* DRM via Bunny Enterprise DRM: Widevine on Android, FairPlay on iOS.
