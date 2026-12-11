import 'package:flutter/foundation.dart';

/// Kinds of events the native player can report.
enum BunnyPlayerEventType {
  opened,
  playing,
  paused,
  progress,
  completed,
  error,
  closed,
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
  });

  factory BunnyPlayerEvent.fromMap(Map<Object?, Object?> map) {
    Duration? ms(Object? v) => v is int ? Duration(milliseconds: v) : null;
    return BunnyPlayerEvent(
      type: BunnyPlayerEventType.parse(map['event']),
      videoId: map['videoId'] as String?,
      position: ms(map['positionMs']),
      duration: ms(map['durationMs']),
      message: map['message'] as String?,
    );
  }

  final BunnyPlayerEventType type;
  final String? videoId;
  final Duration? position;
  final Duration? duration;
  final String? message;

  @override
  String toString() =>
      'BunnyPlayerEvent($type, videoId: $videoId, position: $position, message: $message)';
}
