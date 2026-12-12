# bunny_stream_player_example

Demo app for [`bunny_stream_player`](../README.md).

Enter a library id and video id, plus an optional embed view token, its
`expires` timestamp and a referer, then tap **Play**. The video opens in the
native full-screen Bunny player. When the player closes, the app shows the
returned `BunnyPlaybackResult`. Turn on **Resume from last position** to pass
that position back as `startPosition` the next time you tap Play. Native player
events are listed in the event log.

The token must come from your backend. See "Security" in the plugin README.

```sh
flutter run          # on a real device for DRM content (FairPlay needs one)
flutter test         # widget tests (mocked platform channels)
flutter test integration_test   # on a device/emulator
```

Android needs core library desugaring and iOS needs Swift Package Manager
support. See the plugin README for both.
