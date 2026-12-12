import 'package:bunny_stream_player/bunny_stream_player.dart';
import 'package:bunny_stream_player_example/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  late MockStreamHandlerEventSink eventSink;

  // BunnyStreamPlayer.events is a cached broadcast stream, so the native
  // side is only listened to once per test run: register the handler once.
  setUpAll(() {
    messenger.setMockStreamHandler(
      BunnyStreamPlayer.eventChannel,
      MockStreamHandler.inline(
        onListen: (_, sink) {
          eventSink = sink;
        },
      ),
    );
  });

  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(BunnyStreamPlayer.methodChannel,
        (call) async {
      calls.add(call);
      final args = call.arguments as Map;
      if (args['videoId'] == 'busy') {
        throw PlatformException(code: 'ALREADY_PLAYING', message: 'busy');
      }
      return <String, Object?>{
        'positionMs': 65000,
        'durationMs': 120000,
        'completed': false,
      };
    });
  });

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MyApp());
  }

  Future<void> fillAndPlay(WidgetTester tester, String videoId) async {
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Library ID'), '42');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Video ID (GUID)'), videoId);
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
  }

  testWidgets('renders form', (tester) async {
    await pumpApp(tester);
    expect(find.text('Bunny Stream Player'), findsOneWidget);
    expect(find.text('Play'), findsOneWidget);
    expect(find.text('No events yet.'), findsOneWidget);
  });

  testWidgets('validates required fields', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('Play'));
    await tester.pump();
    expect(find.text('Required number'), findsOneWidget);
    expect(calls, isEmpty);
  });

  testWidgets('plays, shows result and resumes from it', (tester) async {
    await pumpApp(tester);
    await fillAndPlay(tester, 'abc');

    expect(calls.single.method, 'play');
    expect((calls.single.arguments as Map)['startPositionMs'], isNull);
    expect(find.text('Last playback result'), findsOneWidget);
    expect(find.textContaining('Position: 01:05'), findsOneWidget);

    await tester.tap(find.byType(Switch));
    await tester.pump();
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    expect((calls.last.arguments as Map)['startPositionMs'], 65000);
  });

  testWidgets('logs native events', (tester) async {
    await pumpApp(tester);
    await tester.pump();
    eventSink.success(<String, Object?>{'event': 'playing', 'videoId': 'abc'});
    // Platform messages are delivered on the real event loop.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(find.textContaining('BunnyPlayerEventType.playing'), findsOneWidget);
  });

  testWidgets('shows SnackBar on PlatformException', (tester) async {
    await pumpApp(tester);
    await fillAndPlay(tester, 'busy');
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.text('ALREADY_PLAYING: busy'), findsOneWidget);
  });
}
