import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'bunny_player_config.dart';
import 'bunny_player_controller.dart';

/// What a [BunnyPlayerView.debugPlatformViewBuilder] receives.
@immutable
class BunnyPlatformViewParams {
  const BunnyPlatformViewParams({
    required this.viewType,
    required this.creationParams,
    required this.gestureRecognizers,
    required this.onCreated,
  });

  final String viewType;
  final Map<String, Object?> creationParams;
  final Set<Factory<OneSequenceGestureRecognizer>> gestureRecognizers;

  /// Call with the platform view id once the view exists.
  final void Function(int viewId) onCreated;
}

typedef BunnyPlatformViewBuilder = Widget Function(
    BuildContext context, BunnyPlatformViewParams params);

/// The native Bunny player embedded in the widget tree (inline playback).
///
/// On Android it uses Hybrid Composition, which DRM (Widevine L1) requires;
/// on iOS a `UiKitView`. Control it with a [BunnyPlayerController], and
/// put it in a [BunnyPlayerLayout] for YouTube-style inline and fullscreen
/// playback.
///
/// When a video completes and the controller has a next playlist item (and
/// [BunnyPlayerController.autoplayNext] is on), an "Up next" card counts
/// down over the video and then loads the next item.
///
/// Android: only one Bunny player can exist at a time (inline or full
/// screen). See the README.
class BunnyPlayerView extends StatefulWidget {
  const BunnyPlayerView({
    super.key,
    this.controller,
    this.config,
    this.autoPlay = true,
    this.doubleTapSeek = true,
    this.seekStep = const Duration(seconds: 10),
    this.swipeGestures = true,
    this.aspectRatio = 16 / 9,
    this.backgroundColor = Colors.black,
    this.placeholder,
    this.showUpNext = true,
    this.gestureRecognizers,
  });

  /// The platform view type registered by the native side.
  static const String viewType = 'bunny_stream_player/player_view';

  /// Replaces the platform view, for widget tests. When set, it is called
  /// instead of creating an `AndroidView` / `UiKitView`.
  @visibleForTesting
  static BunnyPlatformViewBuilder? debugPlatformViewBuilder;

  /// Controls the player. If `null`, the view creates and owns one.
  final BunnyPlayerController? controller;

  /// The initial video. Ignored if [controller] already has a video. Changing
  /// it to another video later loads that video.
  final BunnyPlayerConfig? config;

  final bool autoPlay;

  /// Double tap on the left or right side of the video to seek by
  /// [seekStep].
  final bool doubleTapSeek;

  final Duration seekStep;

  /// Swipe up to enter fullscreen and down to exit. Android also changes
  /// brightness (left half) and volume (right half) with vertical swipes
  /// while fullscreen.
  final bool swipeGestures;

  /// Used when the view isn't given a tight size (inline). [BunnyPlayerLayout]
  /// uses it for the inline player height.
  final double aspectRatio;

  /// Painted behind the native view.
  final Color backgroundColor;

  /// Shown behind the native view until it draws (for example a thumbnail).
  final Widget? placeholder;

  /// Show the "Up next" autoplay card.
  final bool showUpNext;

  /// Gestures the native view should win inside scrollables. Defaults to an
  /// [EagerGestureRecognizer], so taps and drags on the player always reach
  /// the native controls.
  final Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers;

  @override
  State<BunnyPlayerView> createState() => _BunnyPlayerViewState();
}

class _BunnyPlayerViewState extends State<BunnyPlayerView> {
  BunnyPlayerController? _ownController;
  int? _viewId;
  BunnyPlayerConfig? _createdWith;
  bool _createdFullscreen = false;

  BunnyPlayerController get _controller => widget.controller ?? _ownController!;

  static final Set<Factory<OneSequenceGestureRecognizer>> _eager =
      <Factory<OneSequenceGestureRecognizer>>{
    Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
  };

  @override
  void initState() {
    super.initState();
    if (widget.controller == null) _ownController = BunnyPlayerController();
    final config = widget.config;
    if (config != null) _controller.adoptInitialConfig(config);
  }

  @override
  void didUpdateWidget(BunnyPlayerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      final old = oldWidget.controller ?? _ownController!;
      final oldConfig = old.isDisposed ? null : old.currentConfig;
      final id = _viewId;
      if (id != null) old.detach(id, release: false);
      if (widget.controller != null) {
        _ownController?.dispose();
        _ownController = null;
      } else {
        _ownController ??= BunnyPlayerController();
      }
      final config = widget.config;
      if (config != null) _controller.adoptInitialConfig(config);
      if (id != null) _controller.attach(id, createdWith: oldConfig);
    }
    final config = widget.config;
    if (config != null &&
        (oldWidget.config?.videoId != config.videoId ||
            oldWidget.config?.libraryId != config.libraryId) &&
        _controller.currentConfig?.videoId != config.videoId) {
      _controller.load(config);
    }
  }

  @override
  void dispose() {
    final id = _viewId;
    if (id != null) _controller.detach(id);
    _ownController?.dispose();
    super.dispose();
  }

  Map<String, Object?>? _params;

  // Computed once: the native view reads creation params only when it is
  // created, and attach() needs to know what it was created with.
  Map<String, Object?> _creationParams() => _params ??= _computeParams();

  Map<String, Object?> _computeParams() {
    _createdWith = _controller.currentConfig;
    _createdFullscreen = _controller.isFullscreen;
    return <String, Object?>{
      'config': _createdWith?.toMap(),
      'autoPlay': widget.autoPlay,
      'doubleTapSeek': widget.doubleTapSeek,
      'seekStepMs': widget.seekStep.inMilliseconds,
      'swipeGestures': widget.swipeGestures,
      'fullscreen': _createdFullscreen,
    };
  }

  void _onCreated(int id) {
    if (!mounted) return;
    _viewId = id;
    _controller.attach(id, createdWith: _createdWith, createdFullscreen: _createdFullscreen);
  }

  Widget _platformView(BuildContext context) {
    final recognizers = widget.gestureRecognizers ?? _eager;
    const viewType = BunnyPlayerView.viewType;

    final debugBuilder = BunnyPlayerView.debugPlatformViewBuilder;
    if (debugBuilder != null) {
      return debugBuilder(
        context,
        BunnyPlatformViewParams(
          viewType: viewType,
          creationParams: _creationParams(),
          gestureRecognizers: recognizers,
          onCreated: _onCreated,
        ),
      );
    }

    if (kIsWeb) return _unsupported('web');
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return PlatformViewLink(
          viewType: viewType,
          surfaceFactory: (context, controller) => AndroidViewSurface(
            controller: controller as AndroidViewController,
            gestureRecognizers: recognizers,
            hitTestBehavior: PlatformViewHitTestBehavior.opaque,
          ),
          onCreatePlatformView: (params) {
            // Hybrid Composition: required for Widevine L1 (secure SurfaceView).
            return PlatformViewsService.initExpensiveAndroidView(
              id: params.id,
              viewType: viewType,
              layoutDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
              creationParams: _creationParams(),
              creationParamsCodec: const StandardMessageCodec(),
              onFocus: () => params.onFocusChanged(true),
            )
              ..addOnPlatformViewCreatedListener(params.onPlatformViewCreated)
              ..addOnPlatformViewCreatedListener(_onCreated)
              ..create();
          },
        );
      case TargetPlatform.iOS:
        return UiKitView(
          viewType: viewType,
          creationParams: _creationParams(),
          creationParamsCodec: const StandardMessageCodec(),
          gestureRecognizers: recognizers,
          onPlatformViewCreated: _onCreated,
        );
      default:
        return _unsupported(defaultTargetPlatform.name);
    }
  }

  Widget _unsupported(String platform) => Center(
        child: Text(
          'BunnyPlayerView is not supported on $platform',
          style: const TextStyle(color: Colors.white70),
          textAlign: TextAlign.center,
        ),
      );

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: widget.aspectRatio,
      child: ColoredBox(
        color: widget.backgroundColor,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            if (widget.placeholder != null) widget.placeholder!,
            _platformView(context),
            if (widget.showUpNext) BunnyUpNextOverlay(controller: _controller),
          ],
        ),
      ),
    );
  }
}

/// The YouTube-style "Up next in N" card shown by [BunnyPlayerView] while the
/// controller's autoplay countdown runs. Exposed so you can reuse it.
class BunnyUpNextOverlay extends StatelessWidget {
  const BunnyUpNextOverlay({super.key, required this.controller});

  final BunnyPlayerController controller;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<BunnyPlayerValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final remaining = value.upNextRemaining;
        final next = controller.nextConfig;
        if (remaining == null || next == null || !controller.autoplayNext) {
          return const SizedBox.shrink();
        }
        return _UpNextCard(
          next: next,
          remaining: remaining,
          total: controller.autoplayCountdown,
          onCancel: controller.cancelAutoplay,
          onPlayNow: controller.next,
        );
      },
    );
  }
}

class _UpNextCard extends StatelessWidget {
  const _UpNextCard({
    required this.next,
    required this.remaining,
    required this.total,
    required this.onCancel,
    required this.onPlayNow,
  });

  final BunnyPlayerConfig next;
  final Duration remaining;
  final Duration total;
  final VoidCallback onCancel;
  final VoidCallback onPlayNow;

  @override
  Widget build(BuildContext context) {
    final seconds = (remaining.inMilliseconds / 1000).ceil();
    final fraction = total.inMilliseconds <= 0
        ? 0.0
        : (remaining.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
    const white = Colors.white;
    final thumb = next.thumbnailUrl;

    final card = Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text('Up next in $seconds',
            style: const TextStyle(color: Colors.white70, fontSize: 13)),
        const SizedBox(height: 8),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (thumb != null) ...<Widget>[
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(
                  width: 96,
                  height: 54,
                  child: Image.network(
                    thumb,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const ColoredBox(color: Colors.white12),
                  ),
                ),
              ),
              const SizedBox(width: 12),
            ],
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: Text(
                next.title ?? 'Next video',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: white, fontSize: 16, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextButton(
              onPressed: onCancel,
              style: TextButton.styleFrom(foregroundColor: white),
              child: const Text('Cancel'),
            ),
            const SizedBox(width: 16),
            Semantics(
              button: true,
              label: 'Play now',
              child: InkResponse(
                onTap: onPlayNow,
                radius: 32,
                child: SizedBox(
                  width: 56,
                  height: 56,
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      TweenAnimationBuilder<double>(
                        tween: Tween<double>(end: fraction),
                        duration: const Duration(milliseconds: 900),
                        builder: (_, v, _) => CircularProgressIndicator(
                          value: v,
                          strokeWidth: 3,
                          color: white,
                          backgroundColor: Colors.white24,
                        ),
                      ),
                      const Icon(Icons.play_arrow_rounded, color: white, size: 32),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 16),
            TextButton(
              onPressed: onPlayNow,
              style: TextButton.styleFrom(foregroundColor: white),
              child: const Text('Play now'),
            ),
          ],
        ),
      ],
    );

    return Material(
      color: Colors.black.withValues(alpha: 0.72),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: FittedBox(fit: BoxFit.scaleDown, child: card),
        ),
      ),
    );
  }
}
