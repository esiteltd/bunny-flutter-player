# bunny_stream_player

Plays [Bunny Stream](https://bunny.net/stream/) videos, including DRM-protected ones, in the
**official native Bunny SDK players**: [bunny-stream-android](https://github.com/BunnyWay/bunny-stream-android)
on Android and [bunny-stream-ios](https://github.com/BunnyWay/bunny-stream-ios) on iOS.

The player is not embedded in the widget tree. `BunnyStreamPlayer.play()` opens a full-screen native
screen (an Android `Activity` or an iOS `UIViewController`) on top of your Flutter app. The returned
`Future` completes when the user closes that screen. This approach is deliberate:

- **DRM works the way the SDKs expect.** Widevine and FairPlay need a native, secure video surface.
  Platform views and texture-based Flutter players either can't use it or can be screen-captured.
- **You get the SDKs' native UI**: controls, quality and caption menus, Picture-in-Picture and
  AirPlay where the SDK supports them.
- **Performance and battery use match the native SDKs**, with no frame copying through Flutter.

## Features

- Full-screen native playback on Android and iOS.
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
| `unknown` | An event type this Dart version doesn't recognise | |

Platform support may vary. See [Platform notes](#platform-notes).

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

**Events**

| Event | Android | iOS |
|---|---|---|
| `opened`, `closed` | ✅ | ✅ |
| `playing`, `paused` | ✅ (not while the SDK's own fullscreen screen is open) | ✅ |
| `progress` (≈1/s while playing) | ✅ | ✅ |
| `completed` | ✅ (detected near the end) | ✅ |
| `error` | ✅ | ✅ |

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

## Example

See [`example/`](example/) for a complete demo app. It has fields for library, video, token and
referer, a resume toggle and a live event log.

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
