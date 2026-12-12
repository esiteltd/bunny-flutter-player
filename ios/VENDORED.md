# Vendored Bunny Stream iOS SDK

| | |
|---|---|
| Upstream | https://github.com/BunnyWay/bunny-stream-ios |
| Tag | `1.0.5` |
| Commit | `c8b71fa945e5938e35f8c69207f7577627a7dd07` |
| License | MIT, Copyright (c) 2019 BunnyWay d.o.o. (copies in `bunny_stream_player/Sources/BunnyStreamPlayer/LICENSE` and `bunny_stream_player/Sources/BunnyStreamAPI/LICENSE`) |
| Targets vendored | `BunnyStreamPlayer`, `BunnyStreamAPI` (not the uploader or camera-upload targets) |

## Why it is vendored instead of being an SPM dependency

Upstream's `BunnyStreamAPI` target generates its REST client at build time with
Apple's `OpenAPIGenerator` **build-tool plugin**. That breaks Flutter apps in two ways:

1. `flutter build ios` and `flutter run` always pass `-sdk iphoneos` or `-sdk iphonesimulator` to
   `xcodebuild`. That compiles the generator's macOS host tool against the iOS SDK, so the build
   fails with `_OpenAPIGeneratorCore is only to be used by swift-openapi-generator itself`.
2. Xcode refuses to run any package plugin until it has been trusted interactively
   (`Plugin "OpenAPIGenerator" ... must be enabled before it can be used`), and Flutter cannot pass
   `-skipPackagePluginValidation`.

Vendoring the sources, with the client generated once and checked in, removes the plugin. The
upstream uploader dependencies (TUSKit, HaishinKit/libsrt) also drop out of the app.

## What differs from upstream

* **Swift source patches: one, the host fullscreen hook** (below). Apart from it, every `.swift`
  file under `Sources/BunnyStreamPlayer` and `Sources/BunnyStreamAPI` (and apart from
  `Generated/`) is byte-for-byte the upstream file, with its original header.
* `Sources/BunnyStreamAPI/Generated/{Client,Types}.swift` were produced by
  `swift-openapi-generator` 1.7.0 (the version upstream pins) from upstream's `openapi.yml` and
  `openapi-generator-config.yaml`. They are identical to the plugin's output in an Xcode build.
* The spec and generator config were moved to `bunny_stream_player/openapi/` so SPM doesn't treat
  them as unhandled files.
* Removed: the `*.docc` catalogs and upstream's checked-in `GeneratedSources/` folder. Upstream excludes it from its own build and it is out of date; the plugin-generated code above is what upstream actually compiles.
* `Package.swift` declares the upstream dependency pins for these two targets:
  swift-openapi-runtime 1.12.0, swift-openapi-urlsession 1.0.2, Kingfisher >= 8.2.0,
  SwiftSubtitles >= 1.8.2, GoogleInteractiveMediaAds 3.32.0. It also adds an explicit
  `swift-http-types` dependency, because the vendored code imports `HTTPTypes`, which upstream only
  gets transitively.

## Source patch: host-owned fullscreen (`0001-host-fullscreen-toggle.patch`)

The inline player view (`BunnyPlayerPlatformView`) lets Dart own fullscreen: the same platform
view grows to fill the screen, so playback never restarts. Upstream's fullscreen button always
toggles `VideoPlayerControlsViewModel.isFullScreen`, which presents a second `VideoPlayerView` in a
SwiftUI `fullScreenCover`. There is no public option to intercept it (`BunnyStreamPlayer`'s init,
`BunnyStreamPlayerController` and `PlayerIcons` don't touch it, and the `fullscreen` control can
only be hidden through the library's dashboard config), so the SDK is patched:

* New file `Sources/BunnyStreamPlayer/Patches/HostFullscreenToggle.swift`: a public
  `BunnyFullscreenToggle { isFullscreen, onToggle }` value, a SwiftUI environment key, and a public
  `View.bunnyFullscreenToggle(_:)` modifier.
* `Sources/BunnyStreamPlayer/Controls/VideoPlayerControls.swift`: reads that environment value.
  When it is set, `fullScreenButton()` shows its `isFullscreen` (same SDK icons and style, still
  fading with the controls) and calls `onToggle` instead of `toggleFullScreenMode`. When it is not
  set (the full-screen `BunnyPlayerViewController`), behavior is unchanged.

Both changes are marked `bunny_stream_player patch`. The patch lives in
`tool/patches/bunny-stream-ios/` and `tool/vendor_bunny_ios.sh` re-applies it after copying the
sources (it stops if the patch no longer applies). To change it, edit the vendored files, then
regenerate the patch from a pristine upstream copy with `diff -ruN a b` (paths relative to
`ios/bunny_stream_player/Sources`).

## Known limitation: module-name clash

The vendored modules keep their upstream names (`BunnyStreamPlayer`, `BunnyStreamAPI`) so they can
be re-synced unchanged. As a result, a host app **cannot also add `bunny-stream-ios` as a Swift
package**: the duplicate module and target names fail package resolution or linking. Apps that need
other parts of the SDK, such as the uploader, should open an issue. The fix would be to rename the
vendored modules.

## Re-syncing to a new SDK release

```sh
tool/vendor_bunny_ios.sh 1.0.6   # clones the tag, copies sources + LICENSE, regenerates the client
```

Then:

1. Update the tag and commit above (the script prints the SHA).
2. Compare upstream `Package.swift` for the two targets and update the pins and dependencies in
   `bunny_stream_player/Package.swift`.
3. Re-check the public API used by `Sources/bunny_stream_player/BunnyPlayerViewController.swift`
   and `BunnyPlayerPlatformView.swift` (`BunnyStreamPlayer(...)` init and
   `BunnyStreamPlayerController` callbacks), and the control layout that
   `BunnyGestureOverlay.swift` assumes (top row height, bottom controls height).
4. The script re-applies the patches in `tool/patches/bunny-stream-ios/`. If one fails, port it
   by hand (see the section above) and regenerate it.
5. Build the example with `flutter build ios --simulator --debug`.
