# bunny_stream_player

Plays [Bunny Stream](https://bunny.net/stream/) videos, including DRM-protected ones, in the
**official native Bunny SDK players**: [bunny-stream-android](https://github.com/BunnyWay/bunny-stream-android)
on Android and [bunny-stream-ios](https://github.com/BunnyWay/bunny-stream-ios) on iOS.

There are two ways to play:

- **Full screen**: `BunnyStreamPlayer.play()` opens a full-screen native screen (an Android
  `Activity` or an iOS `UIViewController`) on top of your Flutter app. The returned `Future`
  completes when the user closes that screen.
- **Inline, YouTube-style**: `BunnyPlayerView` embeds the native player in the widget tree, and
  `BunnyPlayerLayout` shows it at the top of a page with your Flutter content below. Rotating or
  tapping fullscreen makes the same view fill the screen without restarting playback. See
  [Inline player (YouTube-style)](#inline-player-youtube-style).

Both use the native SDK players, so:

- **DRM works the way the SDKs expect.** Widevine and FairPlay need a native, secure video surface.
  Texture-based Flutter players can't use it. The inline view therefore uses Hybrid Composition on
  Android, which keeps a real `SurfaceView` in the window.
- **You get the SDKs' native UI**: controls, quality and caption menus, Picture-in-Picture and
  AirPlay where the SDK supports them.
- **Performance and battery use match the native SDKs**, with no frame copying through Flutter.

## Features

- Full-screen native playback on Android and iOS.
- Inline playback in the widget tree with a YouTube-style layout: rotate or tap to go fullscreen
  without restarting, double-tap to seek ±10 s, swipe gestures, and a playlist with an "Up next"
  autoplay countdown.
- Bunny Enterprise DRM: Widevine on Android, FairPlay on iOS.
- Embed view token authentication (`token` + `expires`).
- Referer and custom headers for hotlink-protected libraries (iOS. On Android the SDK sends its own fixed referer; see Platform notes).
- Start or resume from a position. `play()` returns the last position, the duration and whether
  the video completed.
- A stream of playback events (`opened`, `playing`, `paused`, `progress`, `completed`, `error`, `closed`).
- `dismiss()` closes the player from Dart.

## Platform requirements

### Android

| Requirement | Value |
| --- | --- |
| `minSdk` | 26 |
| `compileSdk` | 36 |
| Kotlin | 2.2+ |
| JDK | 17 |
| Core library desugaring | Must be enabled in the app |

The Bunny Android SDK uses Java 8+ APIs that need desugaring. Enable it in `android/app/build.gradle.kts`:

```kotlin
android {
    compileSdk = 36

    defaultConfig {
        minSdk = 26
    }

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
}
```

### iOS

- **Swift Package Manager is required.** The Bunny iOS SDK is distributed only as a Swift package,
  so this plugin can't be used through CocoaPods alone. Enable SPM support in Flutter:

  ```sh
  flutter config --enable-swift-package-manager
  ```

- **iOS 15.0+.** New Flutter apps target iOS 13, so raise the deployment target: set
  `IPHONEOS_DEPLOYMENT_TARGET = 15.0` in `ios/Runner.xcodeproj` (Runner target → General →
  Minimum Deployments).
- Optional: for Picture in Picture and background audio, add `audio` to `UIBackgroundModes` in
  `ios/Runner/Info.plist`.
- The Bunny iOS SDK (v1.0.5) is **bundled inside this plugin** as source code. See
  [`ios/VENDORED.md`](ios/VENDORED.md) for why. Don't also add `bunny-stream-ios` to your app,
  because the module names would clash.
- FairPlay content plays only on a **real device**, not on the Simulator.

## Installation

```yaml
dependencies:
  bunny_stream_player: ^0.1.0
```

Then complete the platform setup above.

## Usage

```dart
import 'package:bunny_stream_player/bunny_stream_player.dart';
```

### Basic

```dart
final result = await BunnyStreamPlayer.play(
  const BunnyPlayerConfig(
    libraryId: 123456,
    videoId: '7b1f8c9e-0000-0000-0000-000000000000',
  ),
);
print(result.position);  // last position when the user closed the player
print(result.completed); // true if playback reached the end
```

### Token authentication

If **Embed view token authentication** is enabled on the library, get a short-lived `token` and
`expires` from **your backend** (see [Security](#security)) and pass both together:

```dart
final auth = await myApi.getBunnyToken(videoId); // your own backend call

await BunnyStreamPlayer.play(
  BunnyPlayerConfig(
    libraryId: 123456,
    videoId: videoId,
    token: auth.token,
    expires: auth.expires, // unix seconds
  ),
);
```

`token` and `expires` must be passed together. Passing only one fails an assertion in debug
builds and throws a `PlatformException` with code `INVALID_ARGUMENTS` in release builds.

### Referer / hotlink protection

If the library uses **allowed referrers** or **Block direct URL file access**, send a referer that
the library allows:

```dart
BunnyPlayerConfig(
  libraryId: 123456,
  videoId: videoId,
  referer: 'https://www.example.com',
  headers: {'X-Custom': 'value'}, // optional. See Platform notes for Android support.
);
```

### Resume position

```dart
final last = await storage.readPosition(videoId); // Duration?

final result = await BunnyStreamPlayer.play(
  BunnyPlayerConfig(libraryId: 123456, videoId: videoId, startPosition: last),
);

if (result.completed) {
  await storage.clearPosition(videoId);
} else if (result.position != null) {
  await storage.writePosition(videoId, result.position!);
}
```

### Events

```dart
final sub = BunnyStreamPlayer.events.listen((event) {
  switch (event.type) {
    case BunnyPlayerEventType.progress:
      analytics.progress(event.videoId, event.position);
    case BunnyPlayerEventType.error:
      log('Player error: ${event.message}');
    default:
      break;
  }
});

// later
await sub.cancel();
```

`events` is a broadcast stream. Events are best-effort: use the `BunnyPlaybackResult` returned by
`play()` as the source of truth for the final position.

### Dismiss

```dart
await BunnyStreamPlayer.dismiss(); // closes the player if it is showing; no-op otherwise
```

The pending `play()` future then completes normally with the last known position.

### Error handling

```dart
try {
  await BunnyStreamPlayer.play(config);
} on PlatformException catch (e) {
  // e.code is one of the codes below
}
```

| Code | Meaning |
| --- | --- |
| `ALREADY_PLAYING` | A player is already showing. Only one can be open at a time. |
| `INVALID_ARGUMENTS` | Required arguments are missing or malformed (for example, `videoId` is empty, or `token` is given without `expires`). |
| `NO_UI` | No foreground Android `Activity` or iOS view controller to present from. For example, the app is in the background. |

Playback failures inside the native player, such as an expired token, a DRM license error or a
network error, are shown by the native UI and reported as `error` events. They do not throw from
`play()`.

## Inline player (YouTube-style)

The native player plays inline at the top of the page, and your Flutter content (title,
description, related videos) sits below it. Going fullscreen makes the **same** native view fill the
screen, so playback never restarts.

```dart
class WatchPage extends StatefulWidget {
  const WatchPage({super.key, required this.videos});
  final List<BunnyPlayerConfig> videos;

  @override
  State<WatchPage> createState() => _WatchPageState();
}

class _WatchPageState extends State<WatchPage> {
  final controller = BunnyPlayerController(); // autoplayNext: true, 5 s countdown

  @override
  void initState() {
    super.initState();
    controller.setPlaylist(widget.videos); // loads videos[0]
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // No AppBar: the layout handles the status bar area itself.
      body: BunnyPlayerLayout(
        controller: controller,
        player: BunnyPlayerView(controller: controller),
        body: ListenableBuilder(
          listenable: controller,
          builder: (context, _) => ListView(
            children: [
              ListTile(title: Text(controller.currentConfig?.title ?? '')),
              for (final (i, video) in widget.videos.indexed)
                ListTile(
                  selected: i == controller.currentIndex,
                  title: Text(video.title ?? video.videoId),
                  onTap: () => controller.jumpTo(i),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
```

`BunnyPlayerView` can also be used on its own, for example inside a list item, at its
`aspectRatio` (16:9 by default). Without a `BunnyPlayerLayout`, fullscreen requests only flip
`controller.isFullscreen` and you lay the page out yourself.

### Controller

| Member | Description |
| --- | --- |
| `load(config)` | Replaces the video in the same view. Honors `startPosition`. |
| `play()`, `pause()`, `seekTo(position)` | Playback. |
| `getState()` | Asks the native player for its position, duration and play state. |
| `value` | A `BunnyPlayerValue`: `config`, `position`, `duration`, `isPlaying`, `isReady`, `isCompleted`, `isFullscreen`, `error`, `upNextRemaining`. The controller is a `ChangeNotifier` and a `ValueListenable`. |
| `events` | A broadcast stream of `BunnyPlayerEvent`s from this view. |
| `enterFullscreen()`, `exitFullscreen()`, `toggleFullscreen()`, `isFullscreen` | Fullscreen. Dart owns this state. |
| `setPlaylist(items, startIndex: 0)`, `jumpTo(i)`, `next()`, `previous()` | Playlist. |
| `currentIndex`, `hasNext`, `hasPrevious`, `nextConfig`, `playlist` | Playlist state. |
| `autoplayNext` (default `true`), `autoplayCountdown` (default 5 s), `cancelAutoplay()` | "Up next" autoplay. |

The controller connects to the native view when the platform view is created. Calls made
before that are queued. For `load`, the latest call wins, and that video becomes the view's
initial video. After `dispose()`, calls are ignored.

`BunnyPlayerView` parameters: `controller`, `config` (the initial video. Changing it later loads
the new video), `autoPlay`, `doubleTapSeek`, `seekStep` (10 s), `swipeGestures`, `aspectRatio`
(16/9), `backgroundColor`, `placeholder` (drawn behind the native view until it renders),
`showUpNext` and `gestureRecognizers`.

### Fullscreen behavior

- **Enter:** tap the player's fullscreen button, swipe up on the video, rotate the device to
  landscape, or call `controller.enterFullscreen()`.
- **Exit:** tap the button again, swipe down, press back, rotate to portrait, or call
  `controller.exitFullscreen()`.
- The player stays in the same place in the element tree, and only its size changes. The body is
  hidden but stays mounted with `Offstage`, so its scroll position survives.
- While fullscreen, the system bars are hidden (`SystemUiMode.immersiveSticky`). On exit,
  `inlineSystemUiMode` (default `edgeToEdge`) is restored.
- **Rotation** (`autoFullscreenOnRotate`, default `true`): rotating to landscape enters
  fullscreen, and rotating back to portrait exits it. The orientation is not locked in this case.
- **Button, gesture or code:** the orientation is locked to `fullscreenOrientations` (landscape
  left and right). Turning the device doesn't exit, and the user leaves with the button, a swipe
  down or back. On exit from landscape, portrait is locked for `portraitLockAfterExit` (3 s) so
  the user can turn the device back. Then `restoreOrientations` is applied (default: portrait up,
  landscape left and right). If the device is still held in landscape when the lock is released,
  the page goes fullscreen again, the same way it does after any rotation.
- **Back** exits fullscreen before it pops the page (`PopScope`).
- When the layout is disposed, it restores the system UI mode and `restoreOrientations`. Set
  `restoreOrientations` to what the rest of your app allows.

### Gestures

| Gesture | Effect | Platforms |
| --- | --- | --- |
| Double tap on the left or right side | Seek back or forward 10 s (`seekStep`). Repeated taps stack. A ripple shows the amount. | Android, iOS |
| Swipe up (inline) / swipe down (fullscreen) | Enter or exit fullscreen | Android, iOS |
| Vertical swipe on the left or right half, while fullscreen | Brightness (left, this app only) or volume (right) | Android only |

Single taps and taps in the middle still reach the SDK's own controls. The view uses an
`EagerGestureRecognizer`, so touches on the player reach it even inside scroll views. Turn the
gestures off with `doubleTapSeek: false` / `swipeGestures: false`.

### Autoplay next and playlists

When a video completes and the playlist has a next item, an **"Up next in 5"** card appears over
the video. It shows the next item's `title` (and `thumbnailUrl`, if you set it on the
`BunnyPlayerConfig`), a countdown ring, **Cancel** and **Play now**. When the countdown ends, the
next item loads in the same view, so a fullscreen player stays fullscreen. Turn it off with
`controller.autoplayNext = false`. Change the delay with `autoplayCountdown`. The card is also
available as the `BunnyUpNextOverlay` widget.

### Platform notes for the inline player

- **Android uses Hybrid Composition** (`PlatformViewsService.initExpensiveAndroidView`). This is
  required: Widevine L1 needs a real `SurfaceView`, and texture-based platform view modes break DRM
  and video output. Hybrid Composition can cost some Flutter frame rate on older devices while the
  view is on screen.
- **Android: one player at a time.** The Bunny SDK shares one playback engine per process. Only one
  player, inline or full-screen, can exist at a time. Don't put several `BunnyPlayerView`s on
  screen, for example in a feed. Show a thumbnail and create the view for the active item only.
- Widget tests can't create platform views. Set `BunnyPlayerView.debugPlatformViewBuilder` to
  render a placeholder and call `params.onCreated(id)`, and mock the
  `bunny_stream_player/player_view_<id>` channel.

The Dart↔native contract is documented in [`doc/player_view_contract.md`](doc/player_view_contract.md).

## Events

| Type | When | Fields |
| --- | --- | --- |
| `opened` | The native screen was presented | `videoId` |
| `playing` | Playback started or resumed | `videoId`, `position` |
| `paused` | Playback paused | `videoId`, `position` |
| `progress` | Periodically during playback | `videoId`, `position`, `duration` |
| `completed` | Playback reached the end | `videoId`, `position`, `duration` |
| `error` | The player reported an error | `videoId`, `message` |
| `closed` | The native screen was dismissed | `videoId`, `position` |
| `ready` | Inline view: the video is loaded and its duration is known | `videoId`, `duration` |
| `fullscreenRequested` / `fullscreenExitRequested` | Inline view: fullscreen button or swipe | |
| `seekGesture` | Inline view: a double-tap seek | `videoId`, `position` (after the seek), `delta` (running total of the current double-tap streak, for example +10 s, +20 s; negative = back) |
| `unknown` | An event type this Dart version doesn't recognise | |

The full-screen player reports events on `BunnyStreamPlayer.events`. An inline view reports
them on its `controller.events`. Platform support may vary. See [Platform notes](#platform-notes).

## DRM

Bunny **Enterprise DRM** is set up in the **Bunny Stream library dashboard**, not in your app. Once
DRM is enabled for the library, the same `play()` call plays protected videos. You don't configure
any license URLs, certificates or keys in Flutter.

- **Android (Widevine):** The Bunny SDK uses Media3/ExoPlayer with Widevine. Devices with only
  **Widevine L3** (software security) are usually capped at **SD** resolution by the license policy.
  Devices below the minimum security level configured for the library are refused playback.
  Emulators are usually L3.
- **iOS (FairPlay):** FairPlay works only on **physical devices**. It doesn't work on the iOS
  Simulator. AirPlay and screen recording follow FairPlay's output protection rules.

## Security

- **Never ship your Bunny Stream API key or your token authentication key in the app.** Anything in
  the app binary can be extracted. `BunnyPlayerConfig.accessKey` exists only for special cases. Leave
  it `null` for playback.
- Generate **embed view tokens on your server** after you have authenticated and authorised the user.
  Keep them **short-lived, 1–5 minutes**. The token only has to be valid when playback starts.
- The token is the hex-encoded SHA-256 of the library's **token authentication key**, the video id
  and the expiry timestamp, concatenated in that order. The expiry is a unix time in seconds:

  ```
  token = SHA256_HEX(token_security_key + video_id + expires)
  ```

  Source: [Bunny docs: Embed view token authentication](https://docs.bunny.net/docs/stream-embed-token-authentication).
  The token authentication key is on the library's **Security** page. It is different from the
  library API key.

A minimal Node.js / TypeScript endpoint:

```ts
import { createHash } from "node:crypto";
import express from "express";

const app = express();
const TOKEN_KEY = process.env.BUNNY_TOKEN_AUTH_KEY!; // server-side only

app.get("/videos/:videoId/token", requireUser, (req, res) => {
  const { videoId } = req.params;
  // Check here that the user is allowed to watch this video.
  const expires = Math.floor(Date.now() / 1000) + 5 * 60; // 5 minutes
  const token = createHash("sha256")
    .update(TOKEN_KEY + videoId + expires)
    .digest("hex");
  res.json({ token, expires });
});
```

## Platform notes

<!-- PLATFORM_NOTES -->

| | Android | iOS |
|---|---|---|
| Native screen | `BunnyPlayerActivity` (full-screen, immersive, rotates without restarting playback) | `BunnyPlayerViewController` presented full screen (all orientations; status bar hidden) |
| Underlying SDK | `net.bunny:player` 4.2.2 (Maven Central) | `bunny-stream-ios` 1.0.5 (bundled, see `ios/VENDORED.md`) |
| DRM | Widevine | FairPlay (real devices only) |
| `referer` / `headers` | **Ignored.** The SDK always sends `Referer: https://iframe.mediadelivery.net/` and offers no way to add headers. A warning is logged. | Supported. Passed to the SDK's `headers:`. |
| `startPosition` | Seeks once the duration is known, so the first fraction of a second may play from 0 | Seeks once the player is ready. Skipped if it's within 1 s of the end. |
| PiP / AirPlay / Cast | PiP and Cast via the SDK controls (when they're enabled in the library settings) | PiP and AirPlay via the SDK controls. PiP needs the `audio` background mode. |
| `dismiss()` | Closes the plugin's screen. If the SDK's own fullscreen screen is on top, that screen stays open. | Closes the player, including the SDK's fullscreen view |
| Inline view (`BunnyPlayerView`) | Hybrid Composition platform view. The SDK's fullscreen button is intercepted, so Dart grows the same view and playback never restarts. | `UiKitView`. The SDK's fullscreen button is redirected to Dart by a small vendored patch (see `ios/VENDORED.md`). |
| Gestures | Double-tap ±10 s (streaks add up), swipe up or down for fullscreen, brightness (left) and volume (right) swipes in fullscreen | Double-tap ±10 s (streaks add up), swipe up or down for fullscreen. No brightness or volume swipes, as on YouTube for iOS. |
| Inline view + `play()` | The SDK has one engine per process. The inline view pauses and gives the engine to the full-screen player, then reloads **paused at its last position** when that closes. A second inline view replaces the first, which emits `error` "replaced by another player". | The inline view pauses while the full-screen player is shown. |

**Events**

| Event | Android | iOS |
|---|---|---|
| `opened`, `closed` | ✅ | ✅ |
| `playing`, `paused` | ✅ (not while the SDK's own fullscreen screen is open) | ✅ |
| `progress` (≈1/s while playing) | ✅ | ✅ |
| `completed` | ✅ (detected near the end) | ✅ |
| `error` | ✅ | ✅ |
| Inline only: `ready`, `fullscreenRequested`, `fullscreenExitRequested`, `seekGesture` | ✅ | ✅ |

Playback errors (network, 403, DRM license refused) arrive as `error` events, and the SDK also
shows its own error UI. `play()` still completes normally when the user closes the screen.
`play()` throws only for `ALREADY_PLAYING`, `INVALID_ARGUMENTS` and `NO_UI`.

**Other limitations**

- Android: only one player can be shown at a time, because the SDK shares one playback engine per
  process. The plugin enforces this with `ALREADY_PLAYING`.
- Android: if the OS kills the app process while the player is open, the restored player screen
  closes itself, because no Dart call is waiting for it any more.
- iOS: CocoaPods-only setups are not supported. `pod install` stops with a message.
- The plugin was not tested on devices against a real DRM library before 0.1.0. Please report issues.

**License**: this plugin is MIT licensed. It bundles BunnyWay's MIT-licensed iOS SDK sources (see
`ios/bunny_stream_player/Sources/BunnyStream*/LICENSE`).

<!-- /PLATFORM_NOTES -->

## Test videos

Bunny has no public demo library, so create your own:

1. Sign up for a bunny.net trial and create a **Stream** video library.
2. Upload a few Creative Commons open movies, for example **Big Buck Bunny**, **Sintel** or
   **Tears of Steel** (Blender Foundation, CC BY; credit the Blender Foundation). Use the library
   id and the video GUIDs in the example app. Several GUIDs, separated by commas, give the
   YouTube-style demo a playlist.
3. To test DRM, enable **Enterprise DRM** on a **separate** library and upload a video there.
   Then test Widevine on a real Android device and FairPlay on a real iPhone (not the
   Simulator).

## Example

See [`example/`](example/) for a complete demo app. It has two tabs:

- **Full screen**: fields for library, video, token and referer, a resume toggle and a live event
  log.
- **YouTube-style**: enter a library id and comma-separated video ids. The watch page has the
  inline player, the title and status, controls, an autoplay switch and an "Up next" list. Tap an
  item to load it.

> **Building the example on iOS from a clone:** with Flutter 3.47 / Xcode 27, Swift Package
> Manager can't resolve the example's plugin if the checkout folder isn't named after the
> package. Clone into a folder named `bunny_stream_player`:
> `git clone https://github.com/esiteltd/bunny-flutter-player bunny_stream_player`.
> Apps that depend on the plugin from pub, git or a path are not affected.

## Credits

Built on the official Bunny Stream SDKs:
[BunnyWay/bunny-stream-android](https://github.com/BunnyWay/bunny-stream-android) and
[BunnyWay/bunny-stream-ios](https://github.com/BunnyWay/bunny-stream-ios).

This is a community plugin. It is **not affiliated with or endorsed by bunny.net** (BunnyWay d.o.o.).
"Bunny", "bunny.net" and "Bunny Stream" are trademarks of their respective owner.
