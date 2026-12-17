import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mpv_kit_video/mpv_kit_video.dart';
import 'package:path/path.dart' as p;

import 'interface_theme.dart';
import 'native_locale.dart';
import 'script_drawer.dart' show Corner, IconSize, Palette, Space, Type;

const List<String> videoExtensions = [
  '.mp4',
  '.m4v',
  '.mkv',
  '.webm',
  '.mov',
  '.avi',
  '.wmv',
  '.flv',
  '.mpg',
  '.mpeg',
  '.ogv',
  '.3gp',
  '.m2ts',
  '.vob',
];

bool isVideoFile(String name) {
  final lower = name.toLowerCase();
  return videoExtensions.any((extension) => lower.endsWith(extension));
}

/// Full-width drawer that plays a video file using libmpv.
class VideoDrawer extends StatefulWidget {
  const VideoDrawer({
    super.key,
    required this.title,
    required this.path,
    required this.remote,
  });

  final String title;
  final String path;
  final bool remote;

  @override
  State<VideoDrawer> createState() => _VideoDrawerState();
}

class _VideoDrawerState extends State<VideoDrawer> {
  Player? _player;
  MpvVideoController? _video;
  StreamSubscription<MpvPlaybackError>? _errorSub;
  bool _loading = true;
  bool _disposed = false;
  String? _fatalError;
  String? _playbackError;

  @override
  void initState() {
    super.initState();
    if (widget.remote) {
      _loading = false;
      _fatalError = 'A reprodução de vídeo não é suportada em sessões SSH.';
      return;
    }
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    ensureMpvLocale();
    final player = Player(libraryPath: _bundledLibmpvPath());
    _player = player;
    _errorSub = player.errors.listen((error) {
      if (!mounted) return;
      setState(() {
        _playbackError = error.message.isEmpty
            ? 'Erro ao reproduzir o vídeo.'
            : error.message;
      });
    });

    try {
      final video = await MpvVideoController.create(player);
      if (_disposed) {
        unawaited(video.dispose());
        return;
      }
      _video = video;
      await player.open(Uri.file(widget.path).toString());
      if (!mounted) return;
      setState(() => _loading = false);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _fatalError = _video == null
            ? 'Não foi possível iniciar o reprodutor de vídeo.'
            : 'Não foi possível abrir o vídeo.';
      });
    }
  }

  /// On Linux the bundled libmpv lives next to the executable, under `lib/`.
  String? _bundledLibmpvPath() {
    if (!Platform.isLinux) return null;
    final candidate = p.join(
      p.dirname(Platform.resolvedExecutable),
      'lib',
      'libmpv.so.2',
    );
    return File(candidate).existsSync() ? candidate : null;
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_errorSub?.cancel());
    final player = _player;
    if (player != null) unawaited(player.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox.expand(
      child: Material(
        color: context.appColors.surface,
        elevation: 24,
        shadowColor: Colors.black,
        child: Container(
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: context.appColors.line)),
          ),
          child: Focus(
            autofocus: true,
            onKeyEvent: (node, event) {
              if (event is KeyDownEvent &&
                  event.logicalKey == LogicalKeyboardKey.escape) {
                Navigator.of(context).pop();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _titleBar(),
                Expanded(child: _body()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _titleBar() {
    return Material(
      color: context.appColors.bg,
      child: Container(
        padding: const EdgeInsets.fromLTRB(
          Space.pad,
          Space.gap,
          Space.gap,
          Space.gap,
        ),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: context.appColors.line)),
        ),
        child: Row(
          children: [
            Icon(
              Icons.movie_outlined,
              size: IconSize.base,
              color: context.appColors.muted,
            ),
            const SizedBox(width: Space.gap),
            Expanded(
              child: Tooltip(
                message: widget.path,
                waitDuration: const Duration(milliseconds: 500),
                child: Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: Type.base,
                    fontWeight: FontWeight.w600,
                    color: context.appColors.text,
                  ),
                ),
              ),
            ),
            _VideoIconButton(
              icon: Icons.close_rounded,
              tooltip: 'Fechar',
              onTap: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    final fatalError = _fatalError;
    if (fatalError != null) {
      return _messageBody(fatalError);
    }
    final player = _player;
    final video = _video;
    if (player == null || video == null) {
      return _messageBody('Não foi possível iniciar o reprodutor de vídeo.');
    }
    return _playerBody(player, video);
  }

  Widget _messageBody(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Space.pad),
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: Type.base,
            height: 1.5,
            color: context.appColors.muted,
          ),
        ),
      ),
    );
  }

  Widget _playerBody(Player player, MpvVideoController video) {
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _togglePlayback(player),
              child: MpvVideo(controller: video, fit: BoxFit.contain),
            ),
          ),
          StreamBuilder<bool>(
            stream: player.buffering.stream,
            initialData: player.buffering.value,
            builder: (context, snapshot) {
              if (snapshot.data != true) return const SizedBox.shrink();
              return const Center(
                child: SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                ),
              );
            },
          ),
          Column(
            children: [
              if (_playbackError != null)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: Space.pad,
                    vertical: Space.gap,
                  ),
                  color: context.appColors.danger.withValues(alpha: 0.85),
                  child: Text(
                    _playbackError!,
                    style: const TextStyle(
                      fontSize: Type.base,
                      fontFamily: Palette.mono,
                      color: Colors.white,
                    ),
                  ),
                ),
              const Spacer(),
              _VideoControls(player: player),
            ],
          ),
        ],
      ),
    );
  }
}

class _VideoControls extends StatefulWidget {
  const _VideoControls({required this.player});

  final Player player;

  @override
  State<_VideoControls> createState() => _VideoControlsState();
}

class _VideoControlsState extends State<_VideoControls> {
  double? _dragPositionMs;

  @override
  Widget build(BuildContext context) {
    final player = widget.player;
    return Container(
      padding: const EdgeInsets.fromLTRB(
        Space.pad,
        Space.gap,
        Space.pad,
        Space.gap,
      ),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.black.withValues(alpha: 0.8)],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          StreamBuilder<Duration>(
            stream: player.position.stream,
            initialData: player.position.value,
            builder: (context, positionSnapshot) {
              return StreamBuilder<Duration>(
                stream: player.duration.stream,
                initialData: player.duration.value,
                builder: (context, durationSnapshot) {
                  final position = positionSnapshot.data ?? Duration.zero;
                  final duration = durationSnapshot.data ?? Duration.zero;
                  final maxMs = math.max(1, duration.inMilliseconds).toDouble();
                  final shownMs =
                      _dragPositionMs ?? position.inMilliseconds.toDouble();
                  final value = shownMs.clamp(0.0, maxMs).toDouble();
                  return Row(
                    children: [
                      Text(
                        _formatDuration(
                          Duration(milliseconds: shownMs.round()),
                        ),
                        style: _timeStyle,
                      ),
                      Expanded(
                        child: SliderTheme(
                          data: _sliderTheme(context),
                          child: Slider(
                            value: value,
                            max: maxMs,
                            onChanged: duration.inMilliseconds > 0
                                ? (value) =>
                                      setState(() => _dragPositionMs = value)
                                : null,
                            onChangeEnd: duration.inMilliseconds > 0
                                ? (value) {
                                    setState(() => _dragPositionMs = null);
                                    unawaited(
                                      player.seek(
                                        Duration(milliseconds: value.round()),
                                      ),
                                    );
                                  }
                                : null,
                          ),
                        ),
                      ),
                      Text(_formatDuration(duration), style: _timeStyle),
                    ],
                  );
                },
              );
            },
          ),
          Row(
            children: [
              StreamBuilder<bool>(
                stream: player.paused.stream,
                initialData: player.paused.value,
                builder: (context, snapshot) {
                  final paused = snapshot.data ?? true;
                  return _VideoIconButton(
                    icon: paused
                        ? Icons.play_arrow_rounded
                        : Icons.pause_rounded,
                    tooltip: paused ? 'Reproduzir' : 'Pausar',
                    color: Colors.white,
                    onTap: () => _togglePlayback(player),
                  );
                },
              ),
              const SizedBox(width: Space.gap),
              StreamBuilder<bool>(
                stream: player.loopFile.stream,
                initialData: player.loopFile.value,
                builder: (context, snapshot) {
                  final looping = snapshot.data ?? false;
                  return _VideoIconButton(
                    icon: looping
                        ? Icons.repeat_one_on_rounded
                        : Icons.repeat_one_rounded,
                    tooltip: looping ? 'Desativar repetição' : 'Repetir vídeo',
                    color: looping ? context.appColors.accent : Colors.white,
                    onTap: () => player.setLoopFile(!looping),
                  );
                },
              ),
              const SizedBox(width: Space.gap),
              StreamBuilder<bool>(
                stream: player.muted.stream,
                initialData: player.muted.value,
                builder: (context, snapshot) {
                  final muted = snapshot.data ?? false;
                  return _VideoIconButton(
                    icon: muted
                        ? Icons.volume_off_rounded
                        : Icons.volume_up_rounded,
                    tooltip: muted ? 'Reativar som' : 'Silenciar',
                    color: Colors.white,
                    onTap: () => player.setMute(!muted),
                  );
                },
              ),
              StreamBuilder<double>(
                stream: player.volume.stream,
                initialData: player.volume.value,
                builder: (context, snapshot) {
                  final volume = (snapshot.data ?? 100)
                      .clamp(0.0, 100.0)
                      .toDouble();
                  return SizedBox(
                    width: 120,
                    child: SliderTheme(
                      data: _sliderTheme(context),
                      child: Slider(
                        value: volume,
                        max: 100,
                        onChanged: player.setVolume,
                      ),
                    ),
                  );
                },
              ),
              const Spacer(),
              StreamBuilder<bool>(
                stream: player.completed.stream,
                initialData: player.completed.value,
                builder: (context, snapshot) {
                  if (snapshot.data != true) return const SizedBox.shrink();
                  return Text('Finalizado', style: _timeStyle);
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  SliderThemeData _sliderTheme(BuildContext context) {
    final accent = context.appColors.accent;
    return SliderTheme.of(context).copyWith(
      trackHeight: 3,
      activeTrackColor: accent,
      inactiveTrackColor: Colors.white24,
      thumbColor: accent,
      overlayColor: accent.withValues(alpha: 0.15),
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
    );
  }

  TextStyle get _timeStyle => const TextStyle(
    fontSize: Type.base,
    fontFamily: Palette.mono,
    color: Colors.white70,
  );
}

void _togglePlayback(Player player) {
  if (player.paused.value && player.completed.value) {
    unawaited(player.seek(Duration.zero));
    player.play();
  } else {
    player.playOrPause();
  }
}

String _formatDuration(Duration duration) {
  final totalSeconds = duration.inSeconds < 0 ? 0 : duration.inSeconds;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  String two(int value) => value.toString().padLeft(2, '0');
  if (hours > 0) return '$hours:${two(minutes)}:${two(seconds)}';
  return '${two(minutes)}:${two(seconds)}';
}

class _VideoIconButton extends StatelessWidget {
  const _VideoIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.color,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(Corner.radius),
        hoverColor: color == Colors.white
            ? Colors.white12
            : context.appColors.hover,
        child: Padding(
          padding: const EdgeInsets.all(Space.gap),
          child: Icon(
            icon,
            size: IconSize.base,
            color: color ?? context.appColors.muted,
          ),
        ),
      ),
    );
  }
}
