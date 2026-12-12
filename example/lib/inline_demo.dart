import 'dart:async';

import 'package:bunny_stream_player/bunny_stream_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Collects a library id and a comma-separated list of video ids, then opens
/// the YouTube-style page. Nothing is persisted.
class InlineSetupPage extends StatefulWidget {
  const InlineSetupPage({super.key});

  @override
  State<InlineSetupPage> createState() => _InlineSetupPageState();
}

class _InlineSetupPageState extends State<InlineSetupPage> {
  final _formKey = GlobalKey<FormState>();
  final _libraryId = TextEditingController();
  final _videoIds = TextEditingController();

  @override
  void dispose() {
    _libraryId.dispose();
    _videoIds.dispose();
    super.dispose();
  }

  static List<String> _parseIds(String raw) =>
      raw.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();

  void _open() {
    if (!_formKey.currentState!.validate()) return;
    final libraryId = int.parse(_libraryId.text.trim());
    final ids = _parseIds(_videoIds.text);
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => InlinePlayerPage(libraryId: libraryId, videoIds: ids),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('YouTube-style player')),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                'The native player plays inline at the top of the page. Rotate '
                'the device or tap the fullscreen button to go fullscreen. '
                'When a video ends, the next one starts after a 5 second countdown.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 16),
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
                controller: _videoIds,
                decoration: const InputDecoration(
                  labelText: 'Video IDs (comma-separated)',
                  hintText: 'guid-1, guid-2, guid-3',
                  border: OutlineInputBorder(),
                ),
                minLines: 1,
                maxLines: 4,
                validator: (v) =>
                    _parseIds(v ?? '').isEmpty ? 'Enter at least one video id' : null,
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _open,
                icon: const Icon(Icons.smart_display_outlined),
                label: const Text('Open player'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A YouTube-style watch page: inline player on top, details and an
/// "Up next" list below.
class InlinePlayerPage extends StatefulWidget {
  const InlinePlayerPage({super.key, required this.libraryId, required this.videoIds});

  final int libraryId;
  final List<String> videoIds;

  @override
  State<InlinePlayerPage> createState() => _InlinePlayerPageState();
}

class _InlinePlayerPageState extends State<InlinePlayerPage> {
  final BunnyPlayerController _controller = BunnyPlayerController();
  late final List<BunnyPlayerConfig> _playlist = [
    for (final (i, id) in widget.videoIds.indexed)
      BunnyPlayerConfig(libraryId: widget.libraryId, videoId: id, title: 'Video ${i + 1}'),
  ];
  final List<String> _log = <String>[];
  StreamSubscription<BunnyPlayerEvent>? _sub;

  @override
  void initState() {
    super.initState();
    _controller.setPlaylist(_playlist);
    _sub = _controller.events.listen((e) {
      if (e.type == BunnyPlayerEventType.progress) return;
      setState(() {
        _log.insert(0, e.delta == null ? e.type.name : '${e.type.name} ${e.delta!.inSeconds}s');
        if (_log.length > 5) _log.removeLast();
      });
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: BunnyPlayerLayout(
        controller: _controller,
        player: BunnyPlayerView(controller: _controller),
        body: ListenableBuilder(
          listenable: _controller,
          builder: (context, _) => _Details(
            controller: _controller,
            playlist: _playlist,
            log: _log,
            onAutoplayChanged: (v) => setState(() {
              _controller.autoplayNext = v;
              if (!v) _controller.cancelAutoplay();
            }),
          ),
        ),
      ),
    );
  }
}

class _Details extends StatelessWidget {
  const _Details({
    required this.controller,
    required this.playlist,
    required this.log,
    required this.onAutoplayChanged,
  });

  final BunnyPlayerController controller;
  final List<BunnyPlayerConfig> playlist;
  final List<String> log;
  final ValueChanged<bool> onAutoplayChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final value = controller.value;
    final current = value.config;
    final index = controller.currentIndex;

    final status = value.hasError
        ? 'Error: ${value.error}'
        : !value.isReady
            ? 'Loading…'
            : value.isCompleted
                ? 'Ended'
                : value.isPlaying
                    ? 'Playing'
                    : 'Paused';

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 16, 0),
          child: Row(
            children: [
              const BackButton(),
              Expanded(
                child: Text(
                  current?.title ?? 'No video',
                  style: theme.textTheme.titleLarge,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            '$status · ${_fmt(value.position)} / ${_fmtOrDash(value.duration)}',
            style: theme.textTheme.bodySmall,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(
            'Video ${current?.videoId ?? '—'} from library ${current?.libraryId ?? '—'}. '
            'Double tap the left or right side to seek 10 s. Swipe up for '
            'fullscreen and down to leave it.',
            style: theme.textTheme.bodyMedium,
          ),
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Wrap(
            spacing: 4,
            children: [
              IconButton(
                tooltip: 'Previous',
                onPressed: controller.hasPrevious ? controller.previous : null,
                icon: const Icon(Icons.skip_previous),
              ),
              IconButton(
                tooltip: value.isPlaying ? 'Pause' : 'Resume',
                onPressed: value.isPlaying ? controller.pause : controller.play,
                icon: Icon(value.isPlaying ? Icons.pause : Icons.play_arrow),
              ),
              IconButton(
                tooltip: 'Next',
                onPressed: controller.hasNext ? controller.next : null,
                icon: const Icon(Icons.skip_next),
              ),
              IconButton(
                tooltip: 'Fullscreen',
                onPressed: controller.enterFullscreen,
                icon: const Icon(Icons.fullscreen),
              ),
            ],
          ),
        ),
        SwitchListTile(
          title: const Text('Autoplay next'),
          value: controller.autoplayNext,
          onChanged: onAutoplayChanged,
        ),
        if (log.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'Events: ${log.join(', ')}',
              style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
            ),
          ),
        const Divider(height: 32),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text('Up next', style: theme.textTheme.titleMedium),
        ),
        for (final (i, item) in playlist.indexed)
          ListTile(
            selected: i == index,
            leading: Icon(i == index ? Icons.equalizer : Icons.play_circle_outline),
            title: Text(item.title ?? item.videoId),
            subtitle: Text(item.videoId, maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: i == index ? null : () => controller.jumpTo(i),
          ),
      ],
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
