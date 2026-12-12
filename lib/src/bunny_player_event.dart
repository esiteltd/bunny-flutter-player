import 'package:flutter/foundation.dart';

/// Kinds of events the native player can report.
///
/// The full-screen [BunnyStreamPlayer] reports `opened`, `playing`, `paused`,
/// `progress`, `completed`, `error` and `closed`. The inline
/// `BunnyPlayerView` additionally reports `ready`, `fullscreenRequested`,
/// `fullscreenExitRequested` and `seekGesture`.
enum BunnyPlayerEventType {
  opened,
  playing,
  paused,
  progress,
  completed,
  error,
  closed,

  /// Inline view: the video is loaded and its duration is known.
  ready,

  /// Inline view: the user tapped the fullscreen button or swiped up while
  /// the player is inline.
  fullscreenRequested,

  /// Inline view: the user tapped the fullscreen button or swiped down while
  /// the player is fullscreen.
  fullscreenExitRequested,

  /// Inline view: a double-tap seek happened. See [BunnyPlayerEvent.delta].
  seekGesture,

  /// An event type this Dart version doesn't recognise.
  unknown;

  static BunnyPlayerEventType parse(Object? raw) => BunnyPlayerEventType.values
      .firstWhere((e) => e.name == raw, orElse: () => BunnyPlayerEventType.unknown);
}

/// A best-effort event from the native player. Not every platform reports
/// every type (see README "Events").
@immutable
class BunnyPlayerEvent {
  const BunnyPlayerEvent({
    required this.type,
    this.videoId,
    this.position,
    this.duration,
    this.message,
    this.delta,
  });

  /// Parses a native event map. Unknown event names become
  /// [BunnyPlayerEventType.unknown] and fields of an unexpected type are
  /// ignored, so newer native code never breaks older Dart code.
  factory BunnyPlayerEvent.fromMap(Map<Object?, Object?> map) {
    Duration? ms(Object? v) => v is num ? Duration(milliseconds: v.toInt()) : null;
    String? str(Object? v) => v is String ? v : null;
    return BunnyPlayerEvent(
      type: BunnyPlayerEventType.parse(map['event']),
      videoId: str(map['videoId']),
      position: ms(map['positionMs']),
      duration: ms(map['durationMs']),
      message: str(map['message']),
      delta: ms(map['deltaMs']),
    );
  }

  final BunnyPlayerEventType type;
  final String? videoId;
  final Duration? position;
  final Duration? duration;
  final String? message;

  /// For [BunnyPlayerEventType.seekGesture]: the running total of the
  /// current double-tap streak (+10 s, +20 s, ...), as actually applied.
  /// Negative when seeking back. [position] is the position after the seek.
  final Duration? delta;

  @override
  String toString() => 'BunnyPlayerEvent($type, videoId: $videoId, position: $position'
      '${delta == null ? '' : ', delta: $delta'}, message: $message)';
}
