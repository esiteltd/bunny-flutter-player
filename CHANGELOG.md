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
