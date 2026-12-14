import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'file_content.dart';
import 'interface_theme.dart';
import 'script_drawer.dart' show Corner, IconSize, Palette, Space, Type;
import 'terminal_controller.dart';

/// Right-side drawer that previews images from the active shell.
///
/// It can show a single image or a vertical list. In list mode only the
/// centered image and its immediate neighbours are kept decoded, so large
/// folders never load every picture at once.
class ImageDrawer extends StatefulWidget {
  const ImageDrawer({
    super.key,
    required this.controller,
    required this.title,
    required this.initialPath,
    required this.images,
    required this.remote,
  });

  final TerminalController controller;
  final String title;
  final String initialPath;
  final List<String> images;
  final bool remote;

  @override
  State<ImageDrawer> createState() => _ImageDrawerState();
}

enum _ImageMode { single, list }

class _ImageDrawerState extends State<ImageDrawer> {
  /// Decode at most this width; the viewer never needs more than the drawer.
  static const int _decodeWidth = 2048;

  late final List<String> _images;
  late int _currentIndex;
  final ScrollController _listScroll = ScrollController();
  final Map<int, ImageProvider> _providers = {};
  final Set<int> _loading = {};
  final Map<int, String> _errors = {};
  _ImageMode _mode = _ImageMode.single;
  bool _listReady = false;

  @override
  void initState() {
    super.initState();
    _images = List.of(widget.images);
    if (!_images.contains(widget.initialPath)) {
      _images.insert(0, widget.initialPath);
    }
    final index = _images.indexOf(widget.initialPath);
    _currentIndex = index < 0 ? 0 : index;
    _listScroll.addListener(_onScroll);
    _updateWindow();
  }

  @override
  void dispose() {
    _listScroll.dispose();
    for (final provider in _providers.values) {
      unawaited(provider.evict());
    }
    _providers.clear();
    super.dispose();
  }

  String get _currentName => p.basename(_images[_currentIndex]);

  String get _currentPath => _images[_currentIndex];

  Set<int> _windowFor(int center) {
    if (_mode == _ImageMode.single) return {center};
    return {
      if (center > 0) center - 1,
      center,
      if (center + 1 < _images.length) center + 1,
    };
  }

  /// Drops providers outside the active window and loads the missing ones.
  void _updateWindow() {
    final window = _windowFor(_currentIndex);
    final stale = [
      for (final index in _providers.keys)
        if (!window.contains(index)) index,
    ];
    for (final index in stale) {
      final provider = _providers.remove(index);
      if (provider != null) unawaited(provider.evict());
    }
    _errors.removeWhere((index, _) => !window.contains(index));
    for (final index in window) {
      unawaited(_ensureLoaded(index));
    }
  }

  Future<void> _ensureLoaded(int index) async {
    if (_providers.containsKey(index) || _loading.contains(index)) return;
    _loading.add(index);
    try {
      final bytes = await readBinaryFile(
        controller: widget.controller,
        path: _images[index],
        remote: widget.remote,
      );
      if (bytes.isEmpty) throw StateError('empty image');
      if (!mounted) return;
      if (!_windowFor(_currentIndex).contains(index)) return;
      final provider = ResizeImage.resizeIfNeeded(
        _decodeWidth,
        null,
        MemoryImage(bytes),
      );
      setState(() => _providers[index] = provider);
    } catch (_) {
      if (!mounted) return;
      if (!_windowFor(_currentIndex).contains(index)) return;
      setState(() => _errors[index] = 'Não foi possível carregar a imagem.');
    } finally {
      _loading.remove(index);
    }
  }

  void _onScroll() {
    if (_mode != _ImageMode.list || !_listScroll.hasClients) return;
    final position = _listScroll.position;
    if (position.viewportDimension <= 0) return;
    final center = (position.pixels / position.viewportDimension).round().clamp(
      0,
      _images.length - 1,
    );
    if (center == _currentIndex) return;
    setState(() => _currentIndex = center);
    _updateWindow();
  }

  void _setMode(_ImageMode mode) {
    if (_mode == mode) return;
    setState(() {
      _mode = mode;
      _listReady = false;
    });
    _updateWindow();
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1280),
        child: SizedBox(
          width: double.infinity,
          height: double.infinity,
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
                    _pathBar(),
                    Expanded(child: _body()),
                  ],
                ),
              ),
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
              Icons.image_outlined,
              size: IconSize.base,
              color: context.appColors.muted,
            ),
            const SizedBox(width: Space.gap),
            Expanded(
              child: Text(
                _currentName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: Type.base,
                  fontWeight: FontWeight.w600,
                  color: context.appColors.text,
                ),
              ),
            ),
            Text(
              '${_currentIndex + 1} / ${_images.length}',
              style: TextStyle(
                fontSize: Type.base,
                fontFamily: Palette.mono,
                color: context.appColors.muted,
              ),
            ),
            const SizedBox(width: Space.pad),
            _ImageModeButton(
              icon: Icons.image_outlined,
              tooltip: 'Imagem única',
              selected: _mode == _ImageMode.single,
              onTap: () => _setMode(_ImageMode.single),
            ),
            const SizedBox(width: 4),
            _ImageModeButton(
              icon: Icons.view_agenda_outlined,
              tooltip: 'Lista de imagens',
              selected: _mode == _ImageMode.list,
              onTap: () => _setMode(_ImageMode.list),
            ),
            const SizedBox(width: Space.gap),
            _ImageModeButton(
              icon: Icons.close_rounded,
              tooltip: 'Fechar',
              selected: false,
              onTap: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pathBar() {
    return Material(
      color: context.appColors.panel,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: Space.pad,
          vertical: Space.gap,
        ),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: context.appColors.line)),
        ),
        child: Tooltip(
          message: _currentPath,
          waitDuration: const Duration(milliseconds: 500),
          child: Text(
            _currentPath,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: Type.base,
              fontFamily: Palette.mono,
              color: context.appColors.text,
            ),
          ),
        ),
      ),
    );
  }

  Widget _body() {
    if (_mode == _ImageMode.single) {
      return _stage(_currentIndex);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final extent = constraints.maxHeight;
        if (!_listReady && extent > 0) {
          _listReady = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !_listScroll.hasClients) return;
            final target = (_currentIndex * extent).clamp(
              0.0,
              _listScroll.position.maxScrollExtent,
            );
            if ((_listScroll.offset - target).abs() > 0.5) {
              _listScroll.jumpTo(target);
            }
          });
        }
        return ListView.builder(
          controller: _listScroll,
          itemExtent: extent,
          cacheExtent: 0,
          itemCount: _images.length,
          itemBuilder: (context, index) => _stage(index),
        );
      },
    );
  }

  Widget _stage(int index) {
    return _ImageStage(
      name: p.basename(_images[index]),
      caption: '${index + 1} / ${_images.length}',
      provider: _providers[index],
      error: _errors[index],
    );
  }
}

class _ImageStage extends StatelessWidget {
  const _ImageStage({
    required this.name,
    required this.caption,
    required this.provider,
    required this.error,
  });

  final String name;
  final String caption;
  final ImageProvider? provider;
  final String? error;

  @override
  Widget build(BuildContext context) {
    Widget content;
    if (provider != null) {
      content = Image(
        image: provider!,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
      );
    } else if (error != null) {
      content = Padding(
        padding: const EdgeInsets.all(Space.pad),
        child: Text(
          error!,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: Type.base,
            height: 1.5,
            color: context.appColors.muted,
          ),
        ),
      );
    } else {
      content = const SizedBox(
        width: 24,
        height: 24,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }

    return Padding(
      padding: const EdgeInsets.all(Space.pad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: context.appColors.panel,
                borderRadius: BorderRadius.circular(Corner.radius),
                border: Border.all(color: context.appColors.line),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(Corner.radius - 1),
                child: Center(child: content),
              ),
            ),
          ),
          const SizedBox(height: Space.gap),
          Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: Type.base,
                    fontFamily: Palette.mono,
                    color: context.appColors.text,
                  ),
                ),
              ),
              const SizedBox(width: Space.gap),
              Text(
                caption,
                style: TextStyle(
                  fontSize: Type.base,
                  fontFamily: Palette.mono,
                  color: context.appColors.muted,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ImageModeButton extends StatelessWidget {
  const _ImageModeButton({
    required this.icon,
    required this.tooltip,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(Corner.radius),
        hoverColor: context.appColors.hover,
        child: Container(
          padding: const EdgeInsets.all(Space.gap),
          decoration: selected
              ? BoxDecoration(
                  color: context.appColors.hover,
                  borderRadius: BorderRadius.circular(Corner.radius),
                )
              : null,
          child: Icon(
            icon,
            size: IconSize.base,
            color: selected
                ? context.appColors.accent
                : context.appColors.muted,
          ),
        ),
      ),
    );
  }
}
