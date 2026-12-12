import 'package:bunny_stream_player/bunny_stream_player.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _a = BunnyPlayerConfig(libraryId: 1, videoId: 'a', title: 'A');
const _b = BunnyPlayerConfig(libraryId: 1, videoId: 'b', title: 'B');
const _c = BunnyPlayerConfig(libraryId: 1, videoId: 'c', title: 'C');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const viewId = 7;
  final channelName = BunnyPlayerController.channelName(viewId);
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(MethodChannel(channelName), (call) async {
      calls.add(call);
      if (call.method == 'getState') {
        return <String, Object?>{'positionMs': 1500, 'durationMs': 90000, 'isPlaying': true};
      }
      return null;
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(MethodChannel(channelName), null));

  void sendEvent(Map<String, Object?> event) {
    messenger.handlePlatformMessage(
      channelName,
      const StandardMethodCodec().encodeMethodCall(MethodCall('event', event)),
      (_) {},
    );
  }

  List<String> methods() => calls.map((c) => c.method).toList();

  test('channel name matches the contract', () {
    expect(BunnyPlayerController.channelName(3), 'bunny_stream_player/player_view_3');
  });

  test('calls before attach are queued, latest load wins', () {
    fakeAsync((async) {
      final c = BunnyPlayerController();
      var playDone = false;
      c.load(_a);
      c.seekTo(const Duration(seconds: 3)); // dropped by the next load
      c.load(_b);
      c.play().then((_) => playDone = true);
      async.flushMicrotasks();
      expect(calls, isEmpty);
      expect(playDone, isFalse);
      expect(c.currentConfig, same(_b));

      c.attach(viewId); // created without a config
      async.flushMicrotasks();
      expect(methods(), <String>['load', 'play']);
      expect((calls.first.arguments as Map)['videoId'], 'b');
      expect(playDone, isTrue);
      c.dispose();
    });
  });

  test('no duplicate load when the view was created with the config', () {
    fakeAsync((async) {
      final c = BunnyPlayerController();
      c.load(_a);
      c.pause();
      c.attach(viewId, createdWith: c.currentConfig);
      async.flushMicrotasks();
      expect(methods(), <String>['pause']);
      c.dispose();
    });
  });

  test('load, play, pause, seekTo and getState after attach', () {
    fakeAsync((async) {
      final c = BunnyPlayerController()..attach(viewId);
      c.load(_a.copyWith(startPosition: const Duration(seconds: 12)));
      c.play();
      c.pause();
      c.seekTo(const Duration(milliseconds: 4200));
      BunnyPlayerValue? state;
      c.getState().then((v) => state = v);
      async.flushMicrotasks();

      expect(methods(), <String>['load', 'play', 'pause', 'seekTo', 'getState']);
      final load = calls.first.arguments as Map;
      expect(load['videoId'], 'a');
      expect(load['startPositionMs'], 12000);
      expect(calls[3].arguments, <String, Object?>{'positionMs': 4200});
      expect(state!.position, const Duration(milliseconds: 1500));
      expect(state!.duration, const Duration(seconds: 90));
      expect(state!.isPlaying, isTrue);
      c.dispose();
    });
  });

  test('load validates the config', () {
    final c = BunnyPlayerController();
    expect(
      () => c.load(const BunnyPlayerConfig(libraryId: 0, videoId: 'x')),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'INVALID_ARGUMENTS')),
    );
    c.dispose();
  });

  test('native events update the value and are forwarded', () {
    fakeAsync((async) {
      final c = BunnyPlayerController()..attach(viewId);
      c.load(_a);
      final events = <BunnyPlayerEvent>[];
      c.events.listen(events.add);
      var notified = 0;
      c.addListener(() => notified++);

      sendEvent({'event': 'ready', 'videoId': 'a', 'durationMs': 60000});
      async.flushMicrotasks();
      expect(c.value.isReady, isTrue);
      expect(c.value.duration, const Duration(minutes: 1));

      sendEvent({'event': 'playing', 'videoId': 'a', 'positionMs': 0});
      sendEvent({'event': 'progress', 'videoId': 'a', 'positionMs': 5000, 'durationMs': 60000});
      async.flushMicrotasks();
      expect(c.value.isPlaying, isTrue);
      expect(c.value.position, const Duration(seconds: 5));

      // A late event from a replaced video doesn't touch the state.
      sendEvent({'event': 'progress', 'videoId': 'old', 'positionMs': 99000});
      async.flushMicrotasks();
      expect(c.value.position, const Duration(seconds: 5));

      sendEvent({'event': 'seekGesture', 'videoId': 'a', 'deltaMs': -10000, 'positionMs': 1000});
      sendEvent({'event': 'paused', 'videoId': 'a'});
      sendEvent({'event': 'error', 'videoId': 'a', 'message': 'boom'});
      sendEvent({'event': 'somethingNew', 'videoId': 'a', 'deltaMs': 'not a number'});
      async.flushMicrotasks();
      expect(c.value.isPlaying, isFalse);
      expect(c.value.error, 'boom');
      expect(c.value.position, const Duration(seconds: 1));

      expect(events.map((e) => e.type), <BunnyPlayerEventType>[
        BunnyPlayerEventType.ready,
        BunnyPlayerEventType.playing,
        BunnyPlayerEventType.progress,
        BunnyPlayerEventType.progress,
        BunnyPlayerEventType.seekGesture,
        BunnyPlayerEventType.paused,
        BunnyPlayerEventType.error,
        BunnyPlayerEventType.unknown,
      ]);
      expect(events[4].delta, const Duration(seconds: -10));
      expect(events.last.delta, isNull);
      expect(notified, greaterThan(0));
      c.dispose();
    });
  });

  test('event parsing covers the inline event types', () {
    for (final name in ['ready', 'fullscreenRequested', 'fullscreenExitRequested', 'seekGesture']) {
      expect(BunnyPlayerEventType.parse(name).name, name);
    }
    final e = BunnyPlayerEvent.fromMap({'event': 'seekGesture', 'deltaMs': 20000, 'videoId': 3});
    expect(e.delta, const Duration(seconds: 20));
    expect(e.videoId, isNull);
  });

  test('fullscreen toggles call setFullscreen', () {
    fakeAsync((async) {
      final c = BunnyPlayerController()..attach(viewId);
      c.enterFullscreen();
      c.enterFullscreen(); // no-op
      expect(c.isFullscreen, isTrue);
      c.toggleFullscreen();
      expect(c.isFullscreen, isFalse);
      c.exitFullscreen(); // no-op
      async.flushMicrotasks();
      expect(calls.map((c) => c.arguments), <Object?>[
        {'fullscreen': true},
        {'fullscreen': false},
      ]);
      expect(methods(), everyElement('setFullscreen'));
      c.dispose();
    });
  });

  test('native fullscreen requests flip the state', () {
    fakeAsync((async) {
      final c = BunnyPlayerController()..attach(viewId);
      sendEvent({'event': 'fullscreenRequested'});
      async.flushMicrotasks();
      expect(c.isFullscreen, isTrue);
      sendEvent({'event': 'fullscreenExitRequested'});
      async.flushMicrotasks();
      expect(c.isFullscreen, isFalse);
      expect(methods(), <String>['setFullscreen', 'setFullscreen']);
      c.dispose();
    });
  });

  test('fullscreen before attach is sent once on attach', () {
    fakeAsync((async) {
      final c = BunnyPlayerController();
      c.enterFullscreen();
      c.toggleFullscreen();
      c.toggleFullscreen();
      c.attach(viewId);
      async.flushMicrotasks();
      expect(calls.single.method, 'setFullscreen');
      expect(calls.single.arguments, {'fullscreen': true});

      // Created fullscreen: nothing to send.
      calls.clear();
      final d = BunnyPlayerController()..enterFullscreen();
      d.attach(viewId, createdFullscreen: true);
      async.flushMicrotasks();
      expect(calls, isEmpty);
      c.dispose();
      d.dispose();
    });
  });

  test('playlist next / previous', () {
    fakeAsync((async) {
      final c = BunnyPlayerController()..attach(viewId);
      c.setPlaylist(const [_a, _b, _c], startIndex: 1);
      expect(c.currentIndex, 1);
      expect(c.hasNext, isTrue);
      expect(c.hasPrevious, isTrue);
      expect(c.nextConfig, same(_c));
      c.next();
      expect(c.currentIndex, 2);
      expect(c.hasNext, isFalse);
      c.next(); // no-op
      c.previous();
      c.jumpTo(0);
      expect(c.hasPrevious, isFalse);
      async.flushMicrotasks();
      expect(
        calls.map((c) => (c.arguments as Map)['videoId']),
        <String>['b', 'c', 'b', 'a'],
      );
      expect(() => c.jumpTo(5), throwsRangeError);
      c.dispose();
    });
  });

  test('completed starts the up-next countdown and autoplays the next item', () {
    fakeAsync((async) {
      final c = BunnyPlayerController()..attach(viewId);
      c.setPlaylist(const [_a, _b]);
      async.flushMicrotasks();
      calls.clear();

      sendEvent({'event': 'completed', 'videoId': 'a', 'positionMs': 60000});
      async.flushMicrotasks();
      expect(c.value.isCompleted, isTrue);
      expect(c.value.upNextRemaining, const Duration(seconds: 5));

      async.elapse(const Duration(seconds: 1));
      expect(c.value.upNextRemaining, const Duration(seconds: 4));
      async.elapse(const Duration(seconds: 3));
      expect(c.value.upNextRemaining, const Duration(seconds: 1));
      expect(calls, isEmpty);

      async.elapse(const Duration(seconds: 1));
      expect(c.value.upNextRemaining, isNull);
      expect(c.currentIndex, 1);
      expect(c.currentConfig, same(_b));
      expect(c.value.isCompleted, isFalse);
      expect(calls.single.method, 'load');
      expect((calls.single.arguments as Map)['videoId'], 'b');

      // Last item: no countdown.
      sendEvent({'event': 'completed', 'videoId': 'b'});
      async.flushMicrotasks();
      expect(c.value.upNextRemaining, isNull);
      c.dispose();
    });
  });

  test('cancelAutoplay, autoplayNext = false and custom countdown', () {
    fakeAsync((async) {
      final c = BunnyPlayerController(autoplayCountdown: const Duration(seconds: 2))
        ..attach(viewId);
      c.setPlaylist(const [_a, _b, _c]);
      async.flushMicrotasks();
      calls.clear();

      sendEvent({'event': 'completed', 'videoId': 'a'});
      async.flushMicrotasks();
      expect(c.value.upNextRemaining, const Duration(seconds: 2));
      c.cancelAutoplay();
      expect(c.value.upNextRemaining, isNull);
      async.elapse(const Duration(seconds: 10));
      expect(calls, isEmpty);

      // Replaying after completion cancels a countdown too.
      c.jumpTo(1);
      async.flushMicrotasks();
      sendEvent({'event': 'completed', 'videoId': 'b'});
      async.flushMicrotasks();
      sendEvent({'event': 'playing', 'videoId': 'b'});
      async.flushMicrotasks();
      expect(c.value.upNextRemaining, isNull);
      async.elapse(const Duration(seconds: 10));
      expect(c.currentIndex, 1);

      c.autoplayNext = false;
      sendEvent({'event': 'completed', 'videoId': 'b'});
      async.flushMicrotasks();
      expect(c.value.upNextRemaining, isNull);
      async.elapse(const Duration(seconds: 10));
      expect(c.currentIndex, 1);
      c.dispose();
    });
  });

  test('dispose releases the native player and ignores later calls', () {
    fakeAsync((async) {
      final c = BunnyPlayerController()..attach(viewId);
      c.dispose();
      async.flushMicrotasks();
      expect(methods(), <String>['dispose']);
      expect(c.isAttached, isFalse);

      calls.clear();
      c.play();
      c.load(_a);
      c.enterFullscreen();
      c.dispose();
      sendEvent({'event': 'playing'});
      async.flushMicrotasks();
      expect(calls, isEmpty);
    });
  });

  test('queued calls complete when disposed before attach', () {
    fakeAsync((async) {
      final c = BunnyPlayerController();
      var done = false;
      c.play().then((_) => done = true);
      c.dispose();
      async.flushMicrotasks();
      expect(done, isTrue);
    });
  });
}
