/// Flutter bindings for the native Bunny Stream video players.
///
/// Playback happens in a full-screen native screen (an Android `Activity` /
/// an iOS `UIViewController`) presented on top of the Flutter app, so you get
/// the SDK's native UI, performance and DRM (Widevine / FairPlay).
library;

export 'src/bunny_player_config.dart';
export 'src/bunny_player_event.dart';
export 'src/bunny_stream_player.dart';
