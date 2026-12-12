import 'package:bunny_stream_player/bunny_stream_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Stands in for the native view: records creation and reports the id.
class _FakePlatformView extends StatefulWidget {
  const _FakePlatformView(this.params);
  final BunnyPlatformViewParams params;

  static int nextId = 1;
  static final List<_FakePlatformViewState> created = <_FakePlatformViewState>[];

  @override
  State<_FakePlatformView> createState() => _FakePlatformViewState();
}

class _FakePlatformViewState extends State<_FakePlatformView> {
  late final int id = _FakePlatformView.nextId++;

  @override
  void initState() {
    super.initState();
    _FakePlatformView.created.add(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.params.onCreated(id));
  }

  @override
  Widget build(BuildContext context) => const ColoredBox(
        key: ValueKey<String>('fake-platform-view'),
        color: Colors.black,
      );
}

const _a = BunnyPlayerConfig(libraryId: 1, videoId: 'a', title: 'Video A');
const _b = BunnyPlayerConfig(libraryId: 1, videoId: 'b', title: 'Video B');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final systemCalls = <MethodCall>[];
  final viewCalls = <MethodCall>[];

  setUp(() {
    systemCalls.clear();
    viewCalls.clear();
    _FakePlatformView.created.clear();
    BunnyPlayerView.debugPlatformViewBuilder = (context, params) => _FakePlatformView(params);
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      systemCalls.add(call);
      return null;
    });
  });

  tearDown(() {
    BunnyPlayerView.debugPlatformViewBuilder = null;
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  void mockView(int id) {
    messenger.setMockMethodCallHandler(
      MethodChannel(BunnyPlayerController.channelName(id)),
      (call) async {
        viewCalls.add(call);
        return null;
      },
    );
  }

  Future<void> sendEvent(WidgetTester tester, int id, Map<String, Object?> event) async {
    await messenger.handlePlatformMessage(
      BunnyPlayerController.channelName(id),
      const StandardMethodCodec().encodeMethodCall(MethodCall('event', event)),
      (_) {},
    );
    await tester.pump();
  }

  void portrait(WidgetTester tester) {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 24);
  }

  void landscape(WidgetTester tester) {
    tester.view.physicalSize = const Size(800, 400);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = FakeViewPadding.zero;
  }

  List<Object?> orientationCalls() => systemCalls
      .where((c) => c.method == 'SystemChrome.setPreferredOrientations')
      .map((c) => c.arguments)
      .toList();

  List<Object?> uiModeCalls() => systemCalls
      .where((c) => c.method == 'SystemChrome.setEnabledSystemUIMode')
      .map((c) => c.arguments)
      .toList();

  const landscapeLock = ['DeviceOrientation.landscapeLeft', 'DeviceOrientation.landscapeRight'];
  const restored = [
    'DeviceOrientation.portraitUp',
    'DeviceOrientation.landscapeLeft',
    'DeviceOrientation.landscapeRight',
  ];

  /// Pumps a page with the layout and returns the platform view id.
  Future<int> pumpPage(
    WidgetTester tester,
    BunnyPlayerController controller, {
    ScrollController? scroll,
    bool autoRotate = true,
  }) async {
    final id = _FakePlatformView.nextId;
    mockView(id);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: BunnyPlayerLayout(
          controller: controller,
          autoFullscreenOnRotate: autoRotate,
          player: BunnyPlayerView(controller: controller, config: _a),
          body: ListView.builder(
            controller: scroll,
            itemCount: 50,
            itemBuilder: (_, i) => SizedBox(height: 60, child: Text('Item $i')),
          ),
        ),
      ),
    ));
    await tester.pump(); // post-frame onCreated
    return id;
  }

  Rect playerRect(WidgetTester tester) =>
      tester.getRect(find.byKey(const ValueKey<String>('fake-platform-view')));

  testWidgets('inline: 16:9 player below the status bar, body below it', (tester) async {
    portrait(tester);
    final controller = BunnyPlayerController();
    addTearDown(controller.dispose);
    final id = await pumpPage(tester, controller);

    expect(controller.isAttached, isTrue);
    expect(controller.viewId, id);
    expect(playerRect(tester), const Rect.fromLTWH(0, 24, 400, 225));
    expect(tester.getTopLeft(find.text('Item 0')).dy, 24 + 225);
    final params = _FakePlatformView.created.single.widget.params;
    expect(params.viewType, 'bunny_stream_player/player_view');
    expect((params.creationParams['config'] as Map)['videoId'], 'a');
    expect(params.creationParams['autoPlay'], isTrue);
    expect(params.creationParams['doubleTapSeek'], isTrue);
    expect(params.creationParams['seekStepMs'], 10000);
    expect(params.creationParams['swipeGestures'], isTrue);
    expect(params.creationParams['fullscreen'], isFalse);
    expect(params.gestureRecognizers, isNotEmpty);
    // Created with the config: no extra load.
    expect(viewCalls, isEmpty);
    expect(orientationCalls(), isEmpty);
    expect(uiModeCalls(), isEmpty);
  });

  testWidgets('button fullscreen keeps the same view, hides the body, locks landscape',
      (tester) async {
    portrait(tester);
    final controller = BunnyPlayerController();
    addTearDown(controller.dispose);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await pumpPage(tester, controller, scroll: scroll);
    scroll.jumpTo(300);
    await tester.pump();
    final viewState = _FakePlatformView.created.single;

    await controller.enterFullscreen();
    await tester.pump();
    expect(viewCalls.single.method, 'setFullscreen');
    expect(viewCalls.single.arguments, {'fullscreen': true});
    expect(uiModeCalls().last, 'SystemUiMode.immersiveSticky');
    expect(orientationCalls().last, landscapeLock);
    // Still portrait for a moment: must not auto-exit.
    await tester.pump(const Duration(milliseconds: 100));
    expect(controller.isFullscreen, isTrue);
    expect(playerRect(tester), const Rect.fromLTWH(0, 0, 400, 800));
    expect(find.text('Item 5'), findsNothing);
    expect(find.text('Item 5', skipOffstage: false), findsOneWidget);

    // The forced rotation happens.
    landscape(tester);
    await tester.pump();
    await tester.pump();
    expect(controller.isFullscreen, isTrue);
    expect(playerRect(tester), const Rect.fromLTWH(0, 0, 800, 400));

    // Same platform view the whole time.
    expect(_FakePlatformView.created, hasLength(1));
    expect(identical(_FakePlatformView.created.single, viewState), isTrue);
    expect(viewState.mounted, isTrue);

    // Back exits fullscreen instead of popping.
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(controller.isFullscreen, isFalse);
    expect(uiModeCalls().last, 'SystemUiMode.edgeToEdge');
    expect(orientationCalls().last, ['DeviceOrientation.portraitUp']);
    expect(viewCalls.last.arguments, {'fullscreen': false});

    // Portrait arrives: stays inline; then rotation is released.
    portrait(tester);
    await tester.pump();
    await tester.pump();
    expect(controller.isFullscreen, isFalse);
    await tester.pump(const Duration(seconds: 3));
    expect(orientationCalls().last, restored);
    expect(scroll.offset, 300);
    expect(identical(_FakePlatformView.created.single, viewState), isTrue);
    expect(find.text('Item 5'), findsOneWidget);
  });

  testWidgets('rotating to landscape enters, rotating back exits', (tester) async {
    portrait(tester);
    final controller = BunnyPlayerController();
    addTearDown(controller.dispose);
    await pumpPage(tester, controller);

    landscape(tester);
    await tester.pump();
    await tester.pump();
    expect(controller.isFullscreen, isTrue);
    expect(uiModeCalls().last, 'SystemUiMode.immersiveSticky');
    expect(orientationCalls(), isEmpty, reason: 'rotation-driven: no lock');

    portrait(tester);
    await tester.pump();
    await tester.pump();
    expect(controller.isFullscreen, isFalse);
    expect(uiModeCalls().last, 'SystemUiMode.edgeToEdge');
    expect(orientationCalls().last, restored);
    expect(_FakePlatformView.created, hasLength(1));
  });

  testWidgets('autoFullscreenOnRotate: false ignores rotation', (tester) async {
    portrait(tester);
    final controller = BunnyPlayerController();
    addTearDown(controller.dispose);
    await pumpPage(tester, controller, autoRotate: false);
    landscape(tester);
    await tester.pump();
    await tester.pump();
    expect(controller.isFullscreen, isFalse);
  });

  testWidgets('native fullscreen requests switch the layout', (tester) async {
    portrait(tester);
    final controller = BunnyPlayerController();
    addTearDown(controller.dispose);
    final id = await pumpPage(tester, controller);

    await sendEvent(tester, id, {'event': 'fullscreenRequested'});
    expect(controller.isFullscreen, isTrue);
    expect(playerRect(tester).size, const Size(400, 800));
    expect(orientationCalls().last, landscapeLock);

    await sendEvent(tester, id, {'event': 'fullscreenExitRequested'});
    expect(controller.isFullscreen, isFalse);
    // Exited while still portrait: no portrait lock needed.
    expect(orientationCalls().last, restored);
    expect(playerRect(tester), const Rect.fromLTWH(0, 24, 400, 225));
  });

  testWidgets('dispose restores system UI and orientations', (tester) async {
    portrait(tester);
    final controller = BunnyPlayerController();
    addTearDown(controller.dispose);
    final id = await pumpPage(tester, controller);
    await controller.enterFullscreen();
    await tester.pump();
    systemCalls.clear();
    viewCalls.clear();

    await tester.pumpWidget(const SizedBox());
    expect(uiModeCalls().last, 'SystemUiMode.edgeToEdge');
    expect(orientationCalls().last, restored);
    // The view released its native player.
    expect(viewCalls.single.method, 'dispose');
    expect(controller.isAttached, isFalse);
    expect(id, isPositive);
  });

  testWidgets('up next card counts down, can be cancelled, then autoplays', (tester) async {
    portrait(tester);
    final controller = BunnyPlayerController();
    addTearDown(controller.dispose);
    final id = await pumpPage(tester, controller);
    await controller.setPlaylist(const [_a, _b]);
    await tester.pump();
    viewCalls.clear();

    await sendEvent(tester, id, {'event': 'completed', 'videoId': 'a'});
    expect(find.text('Up next in 5'), findsOneWidget);
    expect(find.text('Video B'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Up next in 4'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(find.textContaining('Up next'), findsNothing);
    await tester.pump(const Duration(seconds: 6));
    expect(viewCalls, isEmpty);

    // Replay and complete again, then let it run out.
    await sendEvent(tester, id, {'event': 'playing', 'videoId': 'a'});
    await sendEvent(tester, id, {'event': 'completed', 'videoId': 'a'});
    expect(find.text('Up next in 5'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.textContaining('Up next'), findsNothing);
    expect(viewCalls.single.method, 'load');
    expect((viewCalls.single.arguments as Map)['videoId'], 'b');
    expect(controller.currentIndex, 1);
  });

  testWidgets('play now loads the next item immediately', (tester) async {
    portrait(tester);
    final controller = BunnyPlayerController();
    addTearDown(controller.dispose);
    final id = await pumpPage(tester, controller);
    await controller.setPlaylist(const [_a, _b]);
    await tester.pump();
    viewCalls.clear();
    await sendEvent(tester, id, {'event': 'completed', 'videoId': 'a'});
    await tester.tap(find.text('Play now'));
    await tester.pump();
    expect((viewCalls.single.arguments as Map)['videoId'], 'b');
    expect(find.textContaining('Up next'), findsNothing);
  });

  testWidgets('view without a controller owns one and loads a new config', (tester) async {
    portrait(tester);
    final id = _FakePlatformView.nextId;
    mockView(id);
    Widget app(BunnyPlayerConfig config) => MaterialApp(home: BunnyPlayerView(config: config));
    await tester.pumpWidget(app(_a));
    await tester.pump();
    expect(viewCalls, isEmpty);
    await tester.pumpWidget(app(_b));
    await tester.pump();
    expect(viewCalls.single.method, 'load');
    expect((viewCalls.single.arguments as Map)['videoId'], 'b');
    await tester.pumpWidget(const SizedBox());
    expect(viewCalls.last.method, 'dispose');
  });
}
