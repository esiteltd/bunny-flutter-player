import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'bunny_player_config.dart';
import 'bunny_player_event.dart';

/// The state of an inline player, as reported by the native view.
@immutable
class BunnyPlayerValue {
  const BunnyPlayerValue({
    this.config,
    this.position = Duration.zero,
    this.duration,
    this.isPlaying = false,
    this.isReady = false,
    this.isCompleted = false,
    this.isFullscreen = false,
    this.error,
    this.upNextRemaining,
  });

  /// The video currently loaded (or about to be loaded).
  final BunnyPlayerConfig? config;

  /// Last known position.
  final Duration position;

  /// Duration, once the video is [isReady].
  final Duration? duration;

  final bool isPlaying;

  /// The video is loaded and its duration is known.
  final bool isReady;

  /// Playback reached the end of the current video.
  final bool isCompleted;

  /// Whether the player is in fullscreen. Dart owns this state: see
  /// [BunnyPlayerController.enterFullscreen].
  final bool isFullscreen;

  /// Last playback error message, cleared by the next load or `ready`.
  final String? error;

  /// While the "Up next" autoplay countdown runs: the time left before the
  /// next playlist item loads. `null` when no countdown is running.
  final Duration? upNextRemaining;

  bool get hasError => error != null;

  BunnyPlayerValue copyWith({
    BunnyPlayerConfig? config,
    Duration? position,
    Duration? duration,
    bool? isPlaying,
    bool? isReady,
    bool? isCompleted,
    bool? isFullscreen,
    ValueGetter<String?>? error,
    ValueGetter<Duration?>? upNextRemaining,
  }) =>
      BunnyPlayerValue(
        config: config ?? this.config,
        position: position ?? this.position,
        duration: duration ?? this.duration,
        isPlaying: isPlaying ?? this.isPlaying,
        isReady: isReady ?? this.isReady,
        isCompleted: isCompleted ?? this.isCompleted,
        isFullscreen: isFullscreen ?? this.isFullscreen,
        error: error == null ? this.error : error(),
        upNextRemaining: upNextRemaining == null ? this.upNextRemaining : upNextRemaining(),
      );

  @override
  String toString() => 'BunnyPlayerValue(videoId: ${config?.videoId}, position: $position, '
      'duration: $duration, isPlaying: $isPlaying, isReady: $isReady, '
      'isCompleted: $isCompleted, isFullscreen: $isFullscreen, error: $error, '
      'upNextRemaining: $upNextRemaining)';
}

class _PendingCall {
  _PendingCall(this.method, this.arguments);
  final String method;
  final Object? arguments;
  final Completer<void> completer = Completer<void>();
}

/// Controls an inline `BunnyPlayerView`: playback, fullscreen and a playlist
/// with YouTube-style "Up next" autoplay.
///
/// The controller attaches to the view's native channel when the platform
/// view is created. Calls made before that are queued and sent once it is
/// attached; for [load], only the latest call is kept.
///
/// Dispose the controller when you no longer need it. Calls after [dispose]
/// are ignored.
class BunnyPlayerController extends ChangeNotifier implements ValueListenable<BunnyPlayerValue> {
  BunnyPlayerController({
    this.autoplayNext = true,
    this.autoplayCountdown = const Duration(seconds: 5),
  });

  /// Name of the per-view method channel (see `doc/player_view_contract.md`).
  @visibleForTesting
  static String channelName(int viewId) => 'bunny_stream_player/player_view_$viewId';

  /// Whether the next playlist item starts automatically, after
  /// [autoplayCountdown], when a video completes.
  bool autoplayNext;

  /// How long the "Up next" card counts down before the next video loads.
  Duration autoplayCountdown;

  BunnyPlayerValue _value = const BunnyPlayerValue();

  @override
  BunnyPlayerValue get value => _value;

  set _set(BunnyPlayerValue v) {
    if (_disposed) return;
    _value = v;
    notifyListeners();
  }

  final StreamController<BunnyPlayerEvent> _events = StreamController<BunnyPlayerEvent>.broadcast();

  /// Events from the native view (broadcast).
  Stream<BunnyPlayerEvent> get events => _events.stream;

  MethodChannel? _channel;
  int? _viewId;
  final List<_PendingCall> _queue = <_PendingCall>[];
  bool _disposed = false;
  Timer? _countdown;

  List<BunnyPlayerConfig> _playlist = const <BunnyPlayerConfig>[];
  int _index = -1;

  /// The platform view id this controller is attached to, if any.
  int? get viewId => _viewId;

  bool get isAttached => _channel != null;

  bool get isDisposed => _disposed;

  BunnyPlayerConfig? get currentConfig => _value.config;

  bool get isFullscreen => _value.isFullscreen;

  /// The playlist set with [setPlaylist] (unmodifiable). Empty if none.
  List<BunnyPlayerConfig> get playlist => _playlist;

  /// Index of the current item in [playlist], or -1 without a playlist.
  int get currentIndex => _index;

  bool get hasNext => _index >= 0 && _index < _playlist.length - 1;

  bool get hasPrevious => _index > 0;

  /// The playlist item after the current one, if any.
  BunnyPlayerConfig? get nextConfig => hasNext ? _playlist[_index + 1] : null;

  // ---------------------------------------------------------------------------
  // Playback

  /// Loads [config] in the same view, replacing the current video. Honors
  /// [BunnyPlayerConfig.startPosition].
  ///
  /// Before the view exists, only the latest load is kept, and it becomes
  /// the view's initial video.
  Future<void> load(BunnyPlayerConfig config) {
    _validate(config);
    if (_disposed) return Future<void>.value();
    _cancelCountdown(notify: false);
    final i = _playlist.indexWhere((c) => identical(c, config));
    if (i >= 0) _index = i;
    _set = BunnyPlayerValue(
      config: config,
      position: config.startPosition ?? Duration.zero,
      isFullscreen: _value.isFullscreen,
    );
    if (!isAttached) {
      // Latest load wins; seeks queued for the previous video are stale.
      _drop((c) => c.method == 'load' || c.method == 'seekTo');
      return Future<void>.value();
    }
    return _invoke('load', config.toMap());
  }

  Future<void> play() => _invoke('play');

  Future<void> pause() => _invoke('pause');

  Future<void> seekTo(Duration position) {
    if (!_disposed) _set = _value.copyWith(position: position);
    return _invoke('seekTo', <String, Object?>{'positionMs': position.inMilliseconds});
  }

  /// Queries the native player and updates [value]. Returns the current value
  /// without a native call if the view isn't attached yet.
  Future<BunnyPlayerValue> getState() async {
    final channel = _channel;
    if (channel == null || _disposed) return _value;
    final map = await channel.invokeMapMethod<Object?, Object?>('getState');
    if (map != null && !_disposed) {
      Duration? ms(Object? v) => v is num ? Duration(milliseconds: v.toInt()) : null;
      _set = _value.copyWith(
        position: ms(map['positionMs']),
        duration: ms(map['durationMs']),
        isPlaying: map['isPlaying'] == true,
      );
    }
    return _value;
  }

  // ---------------------------------------------------------------------------
  // Fullscreen

  /// Asks the layout (`BunnyPlayerLayout`) to show the player fullscreen and
  /// tells the native view, so it updates its fullscreen button.
  Future<void> enterFullscreen() => _setFullscreen(true);

  Future<void> exitFullscreen() => _setFullscreen(false);

  Future<void> toggleFullscreen() => _setFullscreen(!_value.isFullscreen);

  Future<void> _setFullscreen(bool fullscreen) {
    if (_disposed || _value.isFullscreen == fullscreen) return Future<void>.value();
    _set = _value.copyWith(isFullscreen: fullscreen);
    _drop((c) => c.method == 'setFullscreen');
    return _invoke('setFullscreen', <String, Object?>{'fullscreen': fullscreen});
  }

  // ---------------------------------------------------------------------------
  // Playlist

  /// Sets the playlist and loads the item at [startIndex].
  Future<void> setPlaylist(List<BunnyPlayerConfig> items, {int startIndex = 0}) {
    if (_disposed) return Future<void>.value();
    if (items.isEmpty) {
      _playlist = const <BunnyPlayerConfig>[];
      _index = -1;
      _cancelCountdown();
      return Future<void>.value();
    }
    RangeError.checkValidIndex(startIndex, items, 'startIndex');
    _playlist = List<BunnyPlayerConfig>.unmodifiable(items);
    _index = startIndex;
    return load(_playlist[startIndex]);
  }

  /// Loads playlist item [index].
  Future<void> jumpTo(int index) {
    if (_disposed) return Future<void>.value();
    RangeError.checkValidIndex(index, _playlist, 'index');
    _index = index;
    return load(_playlist[index]);
  }

  /// Loads the next playlist item. No-op without one.
  Future<void> next() => hasNext ? jumpTo(_index + 1) : Future<void>.value();

  /// Loads the previous playlist item. No-op without one.
  Future<void> previous() => hasPrevious ? jumpTo(_index - 1) : Future<void>.value();

  /// Stops the "Up next" countdown, if one is running.
  void cancelAutoplay() => _cancelCountdown();

  void _startCountdown() {
    _cancelCountdown(notify: false);
    if (!autoplayNext || !hasNext) return;
    if (autoplayCountdown <= Duration.zero) {
      unawaited(_safe(next()));
      return;
    }
    _set = _value.copyWith(upNextRemaining: () => autoplayCountdown);
    _countdown = Timer.periodic(const Duration(seconds: 1), (t) {
      final left = (_value.upNextRemaining ?? Duration.zero) - const Duration(seconds: 1);
      if (left <= Duration.zero) {
        _cancelCountdown(notify: false);
        unawaited(_safe(next()));
      } else {
        _set = _value.copyWith(upNextRemaining: () => left);
      }
    });
  }

  void _cancelCountdown({bool notify = true}) {
    _countdown?.cancel();
    _countdown = null;
    if (_value.upNextRemaining == null) return;
    if (notify) {
      _set = _value.copyWith(upNextRemaining: () => null);
    } else {
      _value = _value.copyWith(upNextRemaining: () => null);
    }
  }

  // ---------------------------------------------------------------------------
  // View attachment (called by BunnyPlayerView)

  /// Adopts [config] as the current video if none was loaded yet, without
  /// notifying listeners. Used by the view for its initial `config`.
  @internal
  void adoptInitialConfig(BunnyPlayerConfig config) {
    if (_disposed || _value.config != null) return;
    final i = _playlist.indexWhere((c) => identical(c, config));
    if (i >= 0) _index = i;
    _value = _value.copyWith(config: config, position: config.startPosition);
  }

  /// Connects to the native view [viewId]. [createdWith] and
  /// [createdFullscreen] are the creation params the view was created with,
  /// so they are not sent twice.
  @internal
  void attach(
    int viewId, {
    BunnyPlayerConfig? createdWith,
    bool createdFullscreen = false,
  }) {
    if (_disposed) return;
    if (_viewId != null && _viewId != viewId) detach(_viewId!);
    final ch = MethodChannel(channelName(viewId));
    _viewId = viewId;
    _channel = ch;
    ch.setMethodCallHandler(_handleNativeCall);

    // Queued loads and fullscreen changes collapse into the current state,
    // compared with what the view was created with.
    _drop((c) => c.method == 'load' || c.method == 'setFullscreen');
    final pending = List<_PendingCall>.of(_queue);
    _queue.clear();
    final config = _value.config;
    if (config != null && !identical(config, createdWith)) {
      unawaited(_safe(ch.invokeMethod<void>('load', config.toMap())));
    }
    if (_value.isFullscreen != createdFullscreen) {
      unawaited(_safe(ch.invokeMethod<void>(
          'setFullscreen', <String, Object?>{'fullscreen': _value.isFullscreen})));
    }
    for (final call in pending) {
      ch.invokeMethod<void>(call.method, call.arguments).then(
        (_) => call.completer.complete(),
        onError: (Object e, StackTrace s) => call.completer.completeError(e, s),
      );
    }
  }

  /// Disconnects from the native view [viewId] (if it is the attached one).
  /// With [release], asks the native view to release its player (the view is
  /// about to be destroyed).
  @internal
  void detach(int viewId, {bool release = true}) {
    if (_viewId != viewId) return;
    final ch = _channel;
    _channel = null;
    _viewId = null;
    if (ch != null) {
      ch.setMethodCallHandler(null);
      if (release) unawaited(_safe(ch.invokeMethod<void>('dispose')));
    }
    if (!_disposed && (_value.isPlaying || _value.isReady)) {
      _value = _value.copyWith(isPlaying: false, isReady: false);
    }
  }

  Future<Object?> _handleNativeCall(MethodCall call) async {
    if (_disposed || call.method != 'event' || call.arguments is! Map) return null;
    handleEvent(BunnyPlayerEvent.fromMap(call.arguments as Map<Object?, Object?>));
    return null;
  }

  /// Applies a native event to [value] and forwards it to [events].
  @visibleForTesting
  void handleEvent(BunnyPlayerEvent e) {
    if (_disposed) return;
    _events.add(e);

    switch (e.type) {
      case BunnyPlayerEventType.fullscreenRequested:
        unawaited(_safe(enterFullscreen()));
        return;
      case BunnyPlayerEventType.fullscreenExitRequested:
        unawaited(_safe(exitFullscreen()));
        return;
      default:
        break;
    }

    // Ignore late playback events from a video that was replaced by load().
    final current = _value.config?.videoId;
    if (e.videoId != null && current != null && e.videoId != current) return;

    var v = _value;
    if (e.position != null) v = v.copyWith(position: e.position);
    if (e.duration != null) v = v.copyWith(duration: e.duration);
    switch (e.type) {
      case BunnyPlayerEventType.ready:
        v = v.copyWith(isReady: true, isCompleted: false, error: () => null);
      case BunnyPlayerEventType.playing:
        _cancelCountdownSilently();
        v = v.copyWith(isPlaying: true, isCompleted: false, upNextRemaining: () => null);
      case BunnyPlayerEventType.paused:
        v = v.copyWith(isPlaying: false);
      case BunnyPlayerEventType.completed:
        v = v.copyWith(
          isPlaying: false,
          isCompleted: true,
          position: e.position ?? v.duration ?? v.position,
        );
      case BunnyPlayerEventType.error:
        v = v.copyWith(isPlaying: false, error: () => e.message ?? 'Playback error');
      default:
        break;
    }
    final wasCompleted = _value.isCompleted;
    _set = v;
    if (e.type == BunnyPlayerEventType.completed && !wasCompleted) _startCountdown();
  }

  void _cancelCountdownSilently() {
    _countdown?.cancel();
    _countdown = null;
  }

  // ---------------------------------------------------------------------------
  // Plumbing

  Future<void> _invoke(String method, [Object? arguments]) {
    if (_disposed) return Future<void>.value();
    final ch = _channel;
    if (ch != null) return ch.invokeMethod<void>(method, arguments);
    final call = _PendingCall(method, arguments);
    _queue.add(call);
    return call.completer.future;
  }

  void _drop(bool Function(_PendingCall) test) {
    _queue.removeWhere((c) {
      if (!test(c)) return false;
      c.completer.complete();
      return true;
    });
  }

  /// Swallows errors of calls the user didn't make directly (autoplay, native
  /// fullscreen requests, attach flush, dispose).
  static Future<void> _safe(Future<void> f) => f.catchError((Object e) {
        debugPrint('bunny_stream_player: $e');
      });

  static void _validate(BunnyPlayerConfig config) {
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
  }

  @override
  void dispose() {
    if (_disposed) return;
    final id = _viewId;
    if (id != null) detach(id);
    _countdown?.cancel();
    _countdown = null;
    _disposed = true;
    for (final c in _queue) {
      c.completer.complete();
    }
    _queue.clear();
    unawaited(_events.close());
    super.dispose();
  }
}
