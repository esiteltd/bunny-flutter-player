import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'bunny_player_config.dart';
import 'bunny_player_event.dart';

/// Opens Bunny Stream videos in the native full-screen player.
class BunnyStreamPlayer {
  BunnyStreamPlayer._();

  @visibleForTesting
  static const MethodChannel methodChannel = MethodChannel('bunny_stream_player');

  @visibleForTesting
  static const EventChannel eventChannel = EventChannel('bunny_stream_player/events');

  static Stream<BunnyPlayerEvent>? _events;

  /// Best-effort playback events from the native screen.
  static Stream<BunnyPlayerEvent> get events => _events ??= eventChannel
      .receiveBroadcastStream()
      .where((e) => e is Map)
      .map((e) => BunnyPlayerEvent.fromMap(e as Map<Object?, Object?>))
      .asBroadcastStream();

  /// Presents the native player on top of the app and completes when the
  /// user closes it (or [dismiss] is called).
  ///
  /// Throws a [PlatformException] with code `ALREADY_PLAYING`,
  /// `INVALID_ARGUMENTS` or `NO_UI` (no foreground Activity/ViewController).
  static Future<BunnyPlaybackResult> play(BunnyPlayerConfig config) async {
    if (config.videoId.isEmpty || config.libraryId <= 0) {
      throw PlatformException(
        code: 'INVALID_ARGUMENTS',
        message: 'libraryId must be > 0 and videoId must not be empty',
      );
    }
    if ((config.token == null) != (config.expires == null)) {
      throw PlatformException(
        code: 'INVALID_ARGUMENTS',
        message: 'token and expires must be provided together',
      );
    }
    final result = await methodChannel.invokeMapMethod<Object?, Object?>(
      'play',
      config.toMap(),
    );
    return BunnyPlaybackResult.fromMap(result);
  }

  /// Closes the native player if it is showing.
  static Future<void> dismiss() => methodChannel.invokeMethod<void>('dismiss');
}
