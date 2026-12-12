import 'dart:async';

import 'package:bunny_stream_player/bunny_stream_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'inline_demo.dart';

void main() => runApp(const MyApp());

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Bunny Stream Player',
      theme: ThemeData(
        colorSchemeSeed: Colors.orange,
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorSchemeSeed: Colors.orange,
        brightness: Brightness.dark,
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

/// Two demos: the full-screen native screen ([BunnyStreamPlayer.play]) and the
/// YouTube-style inline player ([BunnyPlayerLayout]).
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _tab,
        children: const [PlayerDemoPage(), InlineSetupPage()],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.fullscreen), label: 'Full screen'),
          NavigationDestination(
            icon: Icon(Icons.smart_display_outlined),
            label: 'YouTube-style',
          ),
        ],
      ),
    );
  }
}

class PlayerDemoPage extends StatefulWidget {
  const PlayerDemoPage({super.key});

  @override
  State<PlayerDemoPage> createState() => _PlayerDemoPageState();
}

class _PlayerDemoPageState extends State<PlayerDemoPage> {
  final _formKey = GlobalKey<FormState>();
  final _libraryId = TextEditingController();
  final _videoId = TextEditingController();
  final _token = TextEditingController();
  final _expires = TextEditingController();
  final _referer = TextEditingController();

  final List<String> _log = <String>[];
  StreamSubscription<BunnyPlayerEvent>? _eventsSub;

  bool _resume = false;
  bool _playing = false;
  BunnyPlaybackResult? _lastResult;

  @override
  void initState() {
    super.initState();
    _eventsSub = BunnyStreamPlayer.events.listen(
      (event) => _addLog(event.toString()),
      onError: (Object e) => _addLog('event stream error: $e'),
    );
  }

  @override
  void dispose() {
    _eventsSub?.cancel();
    for (final c in [_libraryId, _videoId, _token, _expires, _referer]) {
      c.dispose();
    }
    super.dispose();
  }

  void _addLog(String line) {
    if (!mounted) return;
    final now = TimeOfDay.now().format(context);
    setState(() => _log.insert(0, '[$now] $line'));
  }

  String? _trimmed(TextEditingController c) {
    final v = c.text.trim();
    return v.isEmpty ? null : v;
  }

  Future<void> _play() async {
    if (!_formKey.currentState!.validate()) return;

    final token = _trimmed(_token);
    final startPosition = _resume ? _lastResult?.position : null;
    final config = BunnyPlayerConfig(
      libraryId: int.parse(_libraryId.text.trim()),
      videoId: _videoId.text.trim(),
      token: token,
      expires: token == null ? null : int.parse(_expires.text.trim()),
      referer: _trimmed(_referer),
      startPosition: startPosition,
    );

    setState(() => _playing = true);
    _addLog('play(${config.videoId}, start: $startPosition)');
    try {
      final result = await BunnyStreamPlayer.play(config);
      _addLog('result: $result');
      if (mounted) setState(() => _lastResult = result);
    } on PlatformException catch (e) {
      _addLog('PlatformException ${e.code}: ${e.message}');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${e.code}: ${e.message ?? 'playback failed'}')),
        );
      }
    } finally {
      if (mounted) setState(() => _playing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final result = _lastResult;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Bunny Stream Player'),
        actions: [
          IconButton(
            tooltip: 'Clear log',
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: _log.isEmpty ? null : () => setState(_log.clear),
          ),
        ],
      ),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              TextFormField(
                controller: _libraryId,
                decoration: const InputDecoration(
                  labelText: 'Library ID',
                  border: OutlineInputBorder(),
                ),
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                validator: (v) =>
                    int.tryParse(v?.trim() ?? '') == null ? 'Required number' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _videoId,
                decoration: const InputDecoration(
                  labelText: 'Video ID (GUID)',
                  border: OutlineInputBorder(),
                ),
                validator: (v) => (v?.trim().isEmpty ?? true) ? 'Required' : null,
              ),
              const SizedBox(height: 20),
              Text('Token authentication (optional)', style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              Text(
                'Tokens must be generated by your backend. Never ship the token '
                'security key in the app.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _token,
                decoration: const InputDecoration(
                  labelText: 'Token',
                  border: OutlineInputBorder(),
                ),
                validator: (v) => (v?.trim().isNotEmpty ?? false) &&
                        _expires.text.trim().isEmpty
                    ? 'Expires is required with a token'
                    : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _expires,
                decoration: const InputDecoration(
                  labelText: 'Expires (unix seconds)',
                  border: OutlineInputBorder(),
                ),
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                validator: (v) => (v?.trim().isNotEmpty ?? false) &&
                        _token.text.trim().isEmpty
                    ? 'Token is required with expires'
                    : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _referer,
                decoration: const InputDecoration(
                  labelText: 'Referer (optional, hotlink protection)',
                  hintText: 'https://example.com',
                  border: OutlineInputBorder(),
                ),
                keyboardType: TextInputType.url,
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Resume from last position'),
                subtitle: Text(
                  result?.position == null
                      ? 'No saved position yet'
                      : 'Start at ${_fmt(result!.position!)}',
                ),
                value: _resume,
                onChanged: (v) => setState(() => _resume = v),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: _playing ? null : _play,
                icon: const Icon(Icons.play_arrow),
                label: Text(_playing ? 'Playing…' : 'Play'),
              ),
              if (result != null) ...[
                const SizedBox(height: 16),
                Card(
                  child: ListTile(
                    leading: Icon(
                      result.completed ? Icons.check_circle : Icons.history,
                    ),
                    title: const Text('Last playback result'),
                    subtitle: Text(
                      'Position: ${_fmtOrDash(result.position)}\n'
                      'Duration: ${_fmtOrDash(result.duration)}\n'
                      'Completed: ${result.completed}',
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Text('Event log', style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              if (_log.isEmpty)
                Text('No events yet.', style: theme.textTheme.bodySmall)
              else
                for (final line in _log)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text(
                      line,
                      style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }

  static String _fmtOrDash(Duration? d) => d == null ? '—' : _fmt(d);

  static String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }
}
