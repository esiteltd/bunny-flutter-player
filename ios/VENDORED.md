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

* **Swift source patches: none.** Every `.swift` file under `Sources/BunnyStreamPlayer` and
  `Sources/BunnyStreamAPI` (apart from `Generated/`) is byte-for-byte the upstream file, with its
  original header.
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
   (`BunnyStreamPlayer(...)` init and `BunnyStreamPlayerController` callbacks).
4. Re-apply any source patches listed above (currently none).
5. Build the example with `flutter build ios --simulator --debug`.
