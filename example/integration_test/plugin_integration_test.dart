// Integration smoke test: runs on a device/emulator against the real native
// plugin. Playback itself needs real Bunny credentials, so this only checks
// that the plugin is registered and responds on its method channel.

import 'package:bunny_stream_player/bunny_stream_player.dart';
import 'package:bunny_stream_player_example/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('app starts and dismiss() is a no-op when nothing is playing',
      (tester) async {
    await tester.pumpWidget(const MyApp());
    expect(find.text('Play'), findsOneWidget);
    await BunnyStreamPlayer.dismiss();
  });
}
