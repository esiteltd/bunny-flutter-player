import 'package:bunny_stream_player/bunny_stream_player.dart';
import 'package:bunny_stream_player_example/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _viewId = 1;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final viewCalls = <MethodCall>[];
  late BunnyPlatformViewParams created;

  setUp(() {
    viewCalls.clear();
    BunnyPlayerView.debugPlatformViewBuilder = (context, params) {
      created = params;
      return _FakeView(params);
    };
    messenger.setMockMethodCallHandler(
      MethodChannel(BunnyPlayerController.channelName(_viewId)),
      (call) async {
        viewCalls.add(call);
        return null;
      },
    );
    messenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
  });

  tearDown(() {
    BunnyPlayerView.debugPlatformViewBuilder = null;
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  Future<void> sendEvent(WidgetTester tester, Map<String, Object?> event) async {
    await messenger.handlePlatformMessage(
      BunnyPlayerController.channelName(_viewId),
      const StandardMethodCodec().encodeMethodCall(MethodCall('event', event)),
      (_) {},
    );
    await tester.pump();
  }

  Future<void> openInline(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.7;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MyApp());
    await tester.tap(find.text('YouTube-style'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Library ID'), '42');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Video IDs (comma-separated)'), 'aaa, bbb ,ccc,');
    await tester.tap(find.text('Open player'));
    await tester.pumpAndSettle();
  }

  testWidgets('setup validates input', (tester) async {
    await tester.pumpWidget(const MyApp());
    await tester.tap(find.text('YouTube-style'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open player'));
    await tester.pump();
    expect(find.text('Required number'), findsOneWidget);
    expect(find.text('Enter at least one video id'), findsOneWidget);
  });

  testWidgets('plays the playlist inline and loads tapped items', (tester) async {
    await openInline(tester);

    expect(find.byKey(const ValueKey('fake-view')), findsOneWidget);
    final config = created.creationParams['config'] as Map;
    expect(config['libraryId'], 42);
    expect(config['videoId'], 'aaa');
    expect(find.text('Up next'), findsOneWidget);
    expect(find.text('Video 1'), findsWidgets);
    expect(find.text('Video 3'), findsOneWidget);
    expect(viewCalls, isEmpty);

    await sendEvent(tester, {'event': 'ready', 'videoId': 'aaa', 'durationMs': 125000});
    await sendEvent(tester, {'event': 'playing', 'videoId': 'aaa', 'positionMs': 0});
    expect(find.textContaining('Playing · 00:00 / 02:05'), findsOneWidget);

    await tester.tap(find.widgetWithText(ListTile, 'Video 3'));
    await tester.pump();
    expect(viewCalls.single.method, 'load');
    expect((viewCalls.single.arguments as Map)['videoId'], 'ccc');
  });

  testWidgets('shows the up next card and autoplays', (tester) async {
    await openInline(tester);
    await sendEvent(tester, {'event': 'completed', 'videoId': 'aaa'});
    expect(find.text('Up next in 5'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.textContaining('Up next in'), findsNothing);
    expect((viewCalls.single.arguments as Map)['videoId'], 'bbb');
  });

  testWidgets('fullscreen hides the details; back exits fullscreen, then the page',
      (tester) async {
    await openInline(tester);
    await sendEvent(tester, {'event': 'fullscreenRequested'});
    expect(viewCalls.single.arguments, {'fullscreen': true});
    expect(find.text('Up next'), findsNothing);
    expect(tester.getSize(find.byKey(const ValueKey('fake-view'))),
        tester.view.physicalSize / tester.view.devicePixelRatio);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Up next'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Open player'), findsOneWidget);
    expect(viewCalls.last.method, 'dispose');
  });
}

class _FakeView extends StatefulWidget {
  const _FakeView(this.params);
  final BunnyPlatformViewParams params;

  @override
  State<_FakeView> createState() => _FakeViewState();
}

class _FakeViewState extends State<_FakeView> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.params.onCreated(_viewId));
  }

  @override
  Widget build(BuildContext context) =>
      const ColoredBox(key: ValueKey('fake-view'), color: Colors.black);
}
