# Inline player view: Dart ↔ native contract

This is the contract the Dart widget (`BunnyPlayerView`) and the native platform views (Android,
iOS) are written against. The full-screen `BunnyStreamPlayer.play()` API (channels
`bunny_stream_player` and `bunny_stream_player/events`) is unchanged.

## Platform view

- View type: `bunny_stream_player/player_view`
- Android: **Hybrid Composition** (`PlatformViewsService.initExpensiveAndroidView`). This is
  required, because Widevine L1 secure decoding needs a real `SurfaceView` in the window.
  Texture-based modes break DRM and video output.
- iOS: `UiKitView`.
- Creation params (`StandardMessageCodec` map):

| key | type | notes |
|---|---|---|
| `config` | map | Same map as `BunnyPlayerConfig.toMap()` (libraryId, videoId, accessKey, token, expires, referer, headers, startPositionMs, title). May be `null`: the view is created empty and a video is loaded later with `load`. |
| `autoPlay` | bool | Default `true`. |
| `doubleTapSeek` | bool | Default `true`. Double tap on the left or right ~35% of the view seeks back or forward by `seekStepMs`, with a YouTube-style ripple and a "10 seconds" label. Taps in the middle and single taps still reach the SDK controls. Repeated double taps stack (+10, +20, …). |
| `seekStepMs` | int | Default `10000`. |
| `swipeGestures` | bool | Default `true`. **Swipe down** emits `fullscreenExitRequested` while fullscreen, and **swipe up** emits `fullscreenRequested` while inline. **Android only**, and only while fullscreen: vertical swipe on the left half changes window brightness (this Activity only), and on the right half changes media volume, with a small native indicator. iOS: swipe up and down only. |
| `fullscreen` | bool | Initial fullscreen state (normally `false`). |

## Per-view method channel

Name: `bunny_stream_player/player_view_<viewId>` (`viewId` is the platform view id).

Dart → native:

| method | args | returns |
|---|---|---|
| `load` | config map | `null`. Replaces the current video in the same view (used by playlist / autoplay-next). Honors `startPositionMs`. |
| `play` / `pause` | — | `null` |
| `seekTo` | `{positionMs: int}` | `null` |
| `getState` | — | `{positionMs: int?, durationMs: int?, isPlaying: bool}` |
| `setFullscreen` | `{fullscreen: bool}` | `null`. Dart owns the layout. Native only updates its fullscreen button icon and gesture behavior. |
| `dispose` | — | `null`. Release the player. The view may be destroyed right after. |

Native → Dart (`invokeMethod('event', map)` on the same channel). The map has the same shape as
the global events, `{event, videoId, positionMs?, durationMs?, message?}`, plus `deltaMs` for
`seekGesture`.

| event | when |
|---|---|
| `ready` | Video loaded, duration known |
| `playing` / `paused` | Play state changed |
| `progress` | About once per second while playing |
| `completed` | Reached the end (once per video) |
| `error` | Load or playback error (`message`) |
| `fullscreenRequested` | User tapped the fullscreen button while inline, or swiped up |
| `fullscreenExitRequested` | User tapped the fullscreen button while fullscreen, or swiped down |
| `seekGesture` | Double-tap seek happened (`deltaMs`, ±) |

### Fullscreen button

Dart owns fullscreen: the same platform view grows to fill the screen, so playback never
restarts. The SDK's own fullscreen button opens a separate SDK screen (Android:
`FullScreenPlayerActivity`; iOS: a `fullScreenCover`). In the inline view it must therefore
either be **intercepted** and turned into `fullscreenRequested` / `fullscreenExitRequested`, or be
hidden and replaced by a native fullscreen button in the overlay. The button must look like the
SDK's controls and fade in and out with them if possible. Native implementers pick whichever the
SDK allows and document it.

## Constraints

- Android: the SDK shares one playback engine per process, so only **one** player at a time,
  inline or full-screen. If a second one is created, the newer one wins: the older view shows a
  poster or black and emits `error` with message `"replaced by another player"`. `play()` while an
  inline view is active pauses the inline view first. Implementers check what the SDK actually
  does and document it.
- Views must survive Flutter layout changes (resize from 16:9 inline to the whole screen) without
  re-creating the player.

## Clarifications (resolved during implementation)

1. **Fullscreen state is driven by Dart.** On a fullscreen button tap or swipe, native only emits
   `fullscreenRequested` / `fullscreenExitRequested`. It changes its button icon and gesture mode
   **only** when `setFullscreen` arrives, and repeated calls with the same value do nothing. Dart
   sends no `setFullscreen` if a request doesn't change its state.
2. **`load` has no `autoPlay` flag.** Native applies the creation-time `autoPlay` to every later
   `load` as well. `load` fully resets the player (completed flag, start seek, tracker) and emits
   `ready` again.
3. **`seekGesture.deltaMs`** is the running total of the current double-tap streak (+10000, +20000,
   …), and the event includes `positionMs` after the seek.
4. **Every playback event includes `videoId`.** Dart ignores playback events for a video other than
   the one currently loaded.
5. **`dispose`** may arrive before the view is destroyed, or not at all (a controller swap).
   Release on whichever comes first, `dispose` or view destruction, and only once.
6. Dart attaches an `EagerGestureRecognizer` by default, so every touch on the player area reaches
   native.
