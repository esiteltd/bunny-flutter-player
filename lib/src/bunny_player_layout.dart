import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'bunny_player_controller.dart';
import 'bunny_player_view.dart';

/// A YouTube-style video page: the [player] inline at the top and [body]
/// below it, or the player alone filling the screen in fullscreen.
///
/// The player keeps its place in the element tree in both modes (only its
/// size changes), so the native view and playback are never re-created.
///
/// Fullscreen is entered with [BunnyPlayerController.enterFullscreen], the
/// native fullscreen button, a swipe up, or by rotating the device to
/// landscape ([autoFullscreenOnRotate]). It is left with
/// [BunnyPlayerController.exitFullscreen], the button, a swipe down, the
/// back button, or by rotating back to portrait.
///
/// While fullscreen, the system bars are hidden (`immersiveSticky`) and,
/// when fullscreen was not entered by rotating, the orientation is locked
/// to [fullscreenOrientations]. On exit the layout briefly locks portrait
/// ([portraitLockAfterExit]) and then restores [restoreOrientations].
/// System UI and orientations are restored when the layout is disposed.
///
/// Put it in a `Scaffold` body without an `AppBar`. The layout handles the
/// top safe area itself.
class BunnyPlayerLayout extends StatefulWidget {
  const BunnyPlayerLayout({
    super.key,
    required this.controller,
    required this.player,
    required this.body,
    this.aspectRatio,
    this.autoFullscreenOnRotate = true,
    this.fullscreenOrientations = const <DeviceOrientation>[
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ],
    this.restoreOrientations = const <DeviceOrientation>[
      DeviceOrientation.portraitUp,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ],
    this.portraitLockAfterExit = const Duration(seconds: 3),
    this.inlineSystemUiMode = SystemUiMode.edgeToEdge,
    this.backgroundColor = Colors.black,
  });

  final BunnyPlayerController controller;

  /// Normally a [BunnyPlayerView] using [controller].
  final Widget player;

  /// Shown below the inline player, for example a `ListView` with the title,
  /// description and related videos. Hidden but kept mounted (scroll
  /// position survives) while fullscreen.
  final Widget body;

  /// Inline player aspect ratio. Defaults to the [BunnyPlayerView]'s
  /// `aspectRatio`, or 16:9.
  final double? aspectRatio;

  /// Enter fullscreen when the device rotates to landscape and leave it when
  /// it rotates back to portrait.
  final bool autoFullscreenOnRotate;

  /// Orientations locked while fullscreen, when it was entered by a button,
  /// gesture or code rather than by rotating.
  final List<DeviceOrientation> fullscreenOrientations;

  /// Orientations restored when leaving fullscreen and on dispose. Should
  /// match what the app allows elsewhere.
  final List<DeviceOrientation> restoreOrientations;

  /// After leaving fullscreen from landscape by a button, gesture or back,
  /// portrait is locked for this long so the device can be turned back
  /// before rotation is unlocked again.
  final Duration portraitLockAfterExit;

  /// System UI mode applied when leaving fullscreen and on dispose.
  final SystemUiMode inlineSystemUiMode;

  /// Behind the player (fullscreen letterbox and the status bar area inline).
  final Color backgroundColor;

  @override
  State<BunnyPlayerLayout> createState() => _BunnyPlayerLayoutState();
}

enum _Lock { none, landscape, portrait }

class _BunnyPlayerLayoutState extends State<BunnyPlayerLayout> {
  final GlobalKey _playerKey = GlobalKey(debugLabel: 'BunnyPlayerLayout.player');

  late bool _fullscreen;
  Orientation? _orientation;
  bool _changeFromRotation = false;
  bool _touchedSystem = false;
  _Lock _lock = _Lock.none;
  Timer? _releaseTimer;

  @override
  void initState() {
    super.initState();
    _fullscreen = widget.controller.isFullscreen;
    widget.controller.addListener(_onController);
    if (_fullscreen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _fullscreen) _apply(true, fromRotation: false);
      });
    }
  }

  @override
  void didUpdateWidget(BunnyPlayerLayout oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onController);
      widget.controller.addListener(_onController);
      _onController();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final o = MediaQuery.maybeOrientationOf(context);
    if (o == null) return;
    final previous = _orientation;
    _orientation = o;
    if (!widget.autoFullscreenOnRotate || o == previous) return;
    // React to orientation *changes* only: right after a button-initiated
    // enter the screen is still portrait for a few frames (and landscape
    // right after an exit), which must not toggle fullscreen back.
    final enter = o == Orientation.landscape && _lock != _Lock.portrait;
    final exit = o == Orientation.portrait && previous != null && _lock != _Lock.landscape;
    if (!enter && !exit) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.controller.isDisposed || _orientation != o) return;
      if (enter && !widget.controller.isFullscreen) {
        _changeFromRotation = true;
        widget.controller.enterFullscreen();
      } else if (exit && widget.controller.isFullscreen) {
        _changeFromRotation = true;
        widget.controller.exitFullscreen();
      }
      _changeFromRotation = false;
    });
  }

  void _onController() {
    if (!mounted) return;
    final fs = widget.controller.isFullscreen;
    if (fs == _fullscreen) return;
    setState(() => _fullscreen = fs);
    _apply(fs, fromRotation: _changeFromRotation);
  }

  void _apply(bool fullscreen, {required bool fromRotation}) {
    _touchedSystem = true;
    _releaseTimer?.cancel();
    _releaseTimer = null;
    if (fullscreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      if (!fromRotation) {
        _lock = _Lock.landscape;
        SystemChrome.setPreferredOrientations(widget.fullscreenOrientations);
      } else {
        _lock = _Lock.none;
      }
      return;
    }

    SystemChrome.setEnabledSystemUIMode(widget.inlineSystemUiMode);
    final landscapeNow = _orientation == Orientation.landscape;
    if (!fromRotation && landscapeNow && widget.portraitLockAfterExit > Duration.zero) {
      // Like YouTube: turn the screen to portrait now, then let the sensor
      // take over again once the user had time to turn the device.
      _lock = _Lock.portrait;
      SystemChrome.setPreferredOrientations(const <DeviceOrientation>[DeviceOrientation.portraitUp]);
      _releaseTimer = Timer(widget.portraitLockAfterExit, () {
        _releaseTimer = null;
        if (!mounted) return;
        _lock = _Lock.none;
        SystemChrome.setPreferredOrientations(widget.restoreOrientations);
      });
    } else {
      _lock = _Lock.none;
      SystemChrome.setPreferredOrientations(widget.restoreOrientations);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onController);
    _releaseTimer?.cancel();
    if (_touchedSystem) {
      SystemChrome.setEnabledSystemUIMode(widget.inlineSystemUiMode);
      SystemChrome.setPreferredOrientations(widget.restoreOrientations);
    }
    super.dispose();
  }

  double get _aspectRatio {
    final explicit = widget.aspectRatio;
    if (explicit != null) return explicit;
    final player = widget.player;
    return player is BunnyPlayerView ? player.aspectRatio : 16 / 9;
  }

  @override
  Widget build(BuildContext context) {
    final fs = _fullscreen;
    final padding = MediaQuery.paddingOf(context);

    final content = LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final top = fs ? 0.0 : padding.top;
        final left = fs ? 0.0 : padding.left;
        final width = fs ? size.width : math.max(0.0, size.width - padding.left - padding.right);
        final height = fs
            ? size.height
            : math.max(0.0, math.min(width / _aspectRatio, size.height - top));

        // The child list has the same shape in both modes, so no element is
        // re-created; the GlobalKey makes the player's identity explicit.
        return Stack(
          children: <Widget>[
            Positioned.fill(
              child: ColoredBox(color: fs ? widget.backgroundColor : Colors.transparent),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: fs ? 0 : top + height,
              bottom: 0,
              child: Offstage(
                offstage: fs,
                child: TickerMode(
                  enabled: !fs,
                  child: MediaQuery.removePadding(
                    context: context,
                    removeTop: true,
                    child: widget.body,
                  ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: top,
              child: ColoredBox(color: widget.backgroundColor),
            ),
            Positioned(
              left: left,
              top: top,
              width: width,
              height: height,
              child: KeyedSubtree(key: _playerKey, child: widget.player),
            ),
          ],
        );
      },
    );

    return PopScope(
      canPop: !fs,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && widget.controller.isFullscreen) widget.controller.exitFullscreen();
      },
      child: content,
    );
  }
}
