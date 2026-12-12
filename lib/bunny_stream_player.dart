/// Flutter bindings for the native Bunny Stream video players.
///
/// Two ways to play:
///
/// - [BunnyStreamPlayer.play] opens a full-screen native screen (an Android
///   `Activity` / an iOS `UIViewController`) on top of the Flutter app.
/// - [BunnyPlayerView] embeds the native player in the widget tree, and
///   [BunnyPlayerLayout] gives it YouTube-style inline and fullscreen
///   playback, controlled by a [BunnyPlayerController].
///
/// Both use the SDKs' native UI, performance and DRM (Widevine / FairPlay).
library;

export 'src/bunny_player_config.dart';
export 'src/bunny_player_controller.dart';
export 'src/bunny_player_event.dart';
export 'src/bunny_player_layout.dart';
export 'src/bunny_player_view.dart';
export 'src/bunny_stream_player.dart';
