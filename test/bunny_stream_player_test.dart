import 'package:bunny_stream_player/bunny_stream_player.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(BunnyStreamPlayer.methodChannel, (call) async {
      calls.add(call);
      if (call.method == 'play') {
        return <String, Object?>{'positionMs': 4200, 'durationMs': 60000, 'completed': false};
      }
      return null;
    });
  });

  test('play sends config and parses result', () async {
    final result = await BunnyStreamPlayer.play(const BunnyPlayerConfig(
      libraryId: 42,
      videoId: 'abc',
      token: 't',
      expires: 1700000000,
      startPosition: Duration(seconds: 3),
    ));
    expect(calls.single.method, 'play');
    final args = calls.single.arguments as Map;
    expect(args['libraryId'], 42);
    expect(args['videoId'], 'abc');
    expect(args['token'], 't');
    expect(args['expires'], 1700000000);
    expect(args['startPositionMs'], 3000);
    expect(result.position, const Duration(milliseconds: 4200));
    expect(result.duration, const Duration(minutes: 1));
    expect(result.completed, isFalse);
  });

  test('dismiss', () async {
    await BunnyStreamPlayer.dismiss();
    expect(calls.single.method, 'dismiss');
  });

  test('event parsing', () {
    final e = BunnyPlayerEvent.fromMap({'event': 'error', 'message': 'x', 'positionMs': 5});
    expect(e.type, BunnyPlayerEventType.error);
    expect(e.position, const Duration(milliseconds: 5));
    expect(BunnyPlayerEventType.parse('nope'), BunnyPlayerEventType.unknown);
  });
}
