import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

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

enum _ImageZoomBase { height, width }

class _ImageDisplaySettings {
  const _ImageDisplaySettings({
    required this.zoomPercent,
    required this.zoomBase,
  });

  final double zoomPercent;
  final _ImageZoomBase zoomBase;
}

class _ImageDrawerState extends State<ImageDrawer> {
  /// Decode at most this width; the viewer never needs more than the drawer.
  static const int _decodeWidth = 2048;

  late final List<String> _images;
  late int _currentIndex;
  final ScrollController _listScroll = ScrollController();
  final ScrollController _listHorizontalScroll = ScrollController();
  final Map<int, ImageProvider> _providers = {};
  final Map<int, double> _aspectRatios = {};
  final Map<int, Future<void>> _loading = {};
  final Map<int, String> _errors = {};
  _ImageMode _mode = _ImageMode.single;
  double _zoomPercent = 100;
  _ImageZoomBase _zoomBase = _ImageZoomBase.height;
  bool _listReady = false;
  bool _suppressListIndexUpdate = false;
  int _listResetToken = 0;
  double _listViewportWidth = 0;
  double _listViewportHeight = 0;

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
    _listHorizontalScroll.dispose();
    for (final provider in _providers.values) {
      unawaited(provider.evict());
    }
    _providers.clear();
    super.dispose();
  }

  String get _currentName => p.basename(_images[_currentIndex]);

  Set<int> _windowFor(int center) {
    if (_mode == _ImageMode.single) return {center};
    if (_listViewportWidth <= 0 || _listViewportHeight <= 0) {
      return {
        if (center > 0) center - 1,
        center,
        if (center + 1 < _images.length) center + 1,
      };
    }
    final scrollOffset = _listScroll.hasClients ? _listScroll.offset : 0.0;
    final start = math.max(0.0, scrollOffset - _listViewportHeight);
    final end = scrollOffset + 2 * _listViewportHeight;
    final indices = <int>{
      center,
      if (center - 1 >= 0) center - 1,
      if (center + 1 < _images.length) center + 1,
      if (center - 2 >= 0) center - 2,
      if (center + 2 < _images.length) center + 2,
    };
    var offset = 0.0;
    for (var index = 0; index < _images.length; index++) {
      final itemHeight = _listItemHeightFor(
        index,
        _listViewportWidth,
        _listViewportHeight,
      );
      final itemEnd = offset + itemHeight;
      if (itemEnd >= start && offset <= end) indices.add(index);
      offset = itemEnd;
      if (offset > end && indices.isNotEmpty) {
        if (index + 1 < _images.length) indices.add(index + 1);
        break;
      }
    }
    return indices;
  }

  /// Drops providers outside the active window when the cache grows beyond a
  /// reasonable size, and loads the missing ones.
  void _updateWindow() {
    final window = _windowFor(_currentIndex);
    const maxCachedProviders = 24;
    if (_providers.length > maxCachedProviders) {
      final candidates =
          _providers.keys
              .where((index) => !window.contains(index) && index != 0)
              .toList()
            ..sort(
              (a, b) => (b - _currentIndex).abs().compareTo(
                (a - _currentIndex).abs(),
              ),
            );
      var removeCount = _providers.length - maxCachedProviders;
      for (final index in candidates) {
        if (removeCount <= 0) break;
        final provider = _providers.remove(index);
        if (provider != null) unawaited(provider.evict());
        removeCount--;
      }
    }
    _errors.removeWhere((index, _) => !window.contains(index));
    for (final index in window) {
      unawaited(_ensureLoaded(index));
    }
  }

  Future<void> _ensureLoaded(int index) {
    if (_providers.containsKey(index)) return Future<void>.value();
    final pending = _loading[index];
    if (pending != null) return pending;
    late final Future<void> future;
    future = _loadImage(index).whenComplete(() {
      if (identical(_loading[index], future)) _loading.remove(index);
    });
    _loading[index] = future;
    return future;
  }

  Future<void> _loadImage(int index) async {
    try {
      final bytes = await readBinaryFile(
        controller: widget.controller,
        path: _images[index],
        remote: widget.remote,
      );
      if (bytes.isEmpty) throw StateError('empty image');
      if (!mounted) return;
      final aspectRatio = (await _readAspectRatio(bytes)) ?? 1.0;
      if (!mounted) return;
      final oldRatio = _aspectRatios[index] ?? 1.0;
      final hadViewport = _listViewportWidth > 0 && _listViewportHeight > 0;
      final oldHeight = hadViewport
          ? _contentSizeForRatio(
              oldRatio,
              _listViewportWidth,
              _listViewportHeight,
              listMode: true,
            ).height
          : 0.0;
      final newHeight = hadViewport
          ? _contentSizeForRatio(
              aspectRatio,
              _listViewportWidth,
              _listViewportHeight,
              listMode: true,
            ).height
          : 0.0;
      final provider = ResizeImage.resizeIfNeeded(
        _decodeWidth,
        null,
        MemoryImage(bytes),
      );
      setState(() {
        _providers[index] = provider;
        _aspectRatios[index] = aspectRatio;
      });
      if (_mode == _ImageMode.list &&
          index < _currentIndex &&
          hadViewport &&
          (newHeight - oldHeight).abs() > 0.5) {
        final delta = newHeight - oldHeight;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_listScroll.hasClients) return;
          final target = (_listScroll.offset + delta).clamp(
            0.0,
            _listScroll.position.maxScrollExtent,
          );
          _listScroll.jumpTo(target);
        });
      }
    } catch (_) {
      if (!mounted) return;
      if (!_windowFor(_currentIndex).contains(index)) return;
      setState(() => _errors[index] = 'Não foi possível carregar a imagem.');
    }
  }

  Future<double?> _readAspectRatio(Uint8List bytes) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      if (descriptor.width <= 0 || descriptor.height <= 0) return null;
      return descriptor.width / descriptor.height;
    } catch (_) {
      return null;
    } finally {
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  Size _contentSizeForRatio(
    double ratio,
    double viewportWidth,
    double viewportHeight, {
    required bool listMode,
  }) {
    final safeRatio = ratio > 0 ? ratio : 1.0;
    final zoom = _zoomPercent / 100;
    const margin = Space.gap;
    final horizontalExtra = 2 * margin + 2 * Space.gap;
    final verticalExtra = 2 * margin + (listMode ? 0 : 2 * Space.gap);
    if (_zoomBase == _ImageZoomBase.height) {
      final totalHeight = math.max(verticalExtra + 1, viewportHeight * zoom);
      final imageHeight = math.max(1.0, totalHeight - verticalExtra);
      final imageWidth = imageHeight * safeRatio;
      return Size(imageWidth + horizontalExtra, totalHeight);
    }
    final totalWidth = math.max(horizontalExtra + 1, viewportWidth * zoom);
    final imageWidth = math.max(1.0, totalWidth - horizontalExtra);
    final imageHeight = imageWidth / safeRatio;
    return Size(totalWidth, imageHeight + verticalExtra);
  }

  double _listItemHeightFor(
    int index,
    double viewportWidth,
    double viewportHeight,
  ) {
    return _contentSizeForRatio(
      _aspectRatios[index] ?? 1.0,
      viewportWidth,
      viewportHeight,
      listMode: true,
    ).height;
  }

  double _imageWidthFor(
    int index,
    double viewportWidth,
    double viewportHeight,
  ) {
    return _contentSizeForRatio(
      _aspectRatios[index] ?? 1.0,
      viewportWidth,
      viewportHeight,
      listMode: true,
    ).width;
  }

  double _listOffsetForIndex(int index, double width, double height) {
    var offset = 0.0;
    for (var i = 0; i < index && i < _images.length; i++) {
      offset += _listItemHeightFor(i, width, height);
    }
    return offset;
  }

  void _onScroll() {
    if (_suppressListIndexUpdate) return;
    if (_mode != _ImageMode.list || !_listScroll.hasClients) return;
    final position = _listScroll.position;
    if (position.viewportDimension <= 0) return;
    if (_listViewportWidth <= 0 || _listViewportHeight <= 0) return;
    final top = position.pixels;
    var offset = 0.0;
    var index = 0;
    for (; index < _images.length - 1; index++) {
      final itemHeight = _listItemHeightFor(
        index,
        _listViewportWidth,
        _listViewportHeight,
      );
      if (top < offset + itemHeight) break;
      offset += itemHeight;
    }
    if (index == _currentIndex) return;
    setState(() => _currentIndex = index);
    _updateWindow();
  }

  void _setMode(_ImageMode mode) {
    _listResetToken++;
    if (_mode == mode) return;
    setState(() {
      _mode = mode;
      _listReady = false;
      _suppressListIndexUpdate = false;
    });
    _updateWindow();
  }

  Future<void> _openDisplaySettings() async {
    final settings = await showDialog<_ImageDisplaySettings>(
      context: context,
      barrierColor: context.appColors.scrim,
      builder: (_) => _ImageDisplaySettingsDialog(
        zoomPercent: _zoomPercent,
        zoomBase: _zoomBase,
      ),
    );
    if (settings == null || !mounted) return;
    final changed =
        settings.zoomPercent != _zoomPercent || settings.zoomBase != _zoomBase;
    if (!changed) return;
    final wasList = _mode == _ImageMode.list;
    final token = ++_listResetToken;
    setState(() {
      _zoomPercent = settings.zoomPercent;
      _zoomBase = settings.zoomBase;
      _suppressListIndexUpdate = false;
      if (wasList) {
        _currentIndex = 0;
        _mode = _ImageMode.single;
        _listReady = false;
      }
    });
    if (wasList) {
      unawaited(_resetListFromFirstImage(token));
    }
  }

  /// Em modo lista, remonta a visualização a partir da primeira imagem:
  /// carrega o índice 0 em modo único e só então volta programaticamente para
  /// a lista, garantindo que o primeiro item seja exibido e ajustado.
  Future<void> _resetListFromFirstImage(int token) async {
    await _ensureLoaded(0);
    if (!mounted || token != _listResetToken || _mode != _ImageMode.single) {
      return;
    }
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || token != _listResetToken || _mode != _ImageMode.single) {
      return;
    }
    setState(() {
      _currentIndex = 0;
      _mode = _ImageMode.list;
      _listReady = false;
      _suppressListIndexUpdate = false;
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
              icon: Icons.tune_rounded,
              tooltip: 'Configuração de exibição',
              selected: false,
              onTap: _openDisplaySettings,
            ),
            const SizedBox(width: 4),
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

  Widget _body() {
    if (_mode == _ImageMode.single) {
      return _stage(_currentIndex);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        final viewportChanged =
            (_listViewportWidth - width).abs() > 0.5 ||
            (_listViewportHeight - height).abs() > 0.5;
        _listViewportWidth = width;
        _listViewportHeight = height;
        if (viewportChanged && width > 0 && height > 0) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _updateWindow();
          });
        }
        if (!_listReady && width > 0 && height > 0) {
          _listReady = true;
          final target = _listOffsetForIndex(_currentIndex, width, height);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            _suppressListIndexUpdate = true;
            if (_listScroll.hasClients) {
              final clamped = target.clamp(
                0.0,
                _listScroll.position.maxScrollExtent,
              );
              if ((_listScroll.offset - clamped).abs() > 0.5) {
                _listScroll.jumpTo(clamped);
              }
            }
            _suppressListIndexUpdate = false;
            _updateWindow();
          });
        }
        var maxImageWidth = 0.0;
        for (var index = 0; index < _images.length; index++) {
          final imageWidth = _imageWidthFor(index, width, height);
          if (imageWidth > maxImageWidth) maxImageWidth = imageWidth;
        }
        final contentWidth = math.max(width, maxImageWidth);
        return SingleChildScrollView(
          controller: _listHorizontalScroll,
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: contentWidth,
            height: height,
            child: ListView.builder(
              controller: _listScroll,
              cacheExtent: 0,
              itemCount: _images.length,
              itemBuilder: (context, index) {
                final itemHeight = _listItemHeightFor(index, width, height);
                return SizedBox(
                  height: itemHeight,
                  child: _stage(
                    index,
                    referenceWidth: width,
                    referenceHeight: height,
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _stage(int index, {double? referenceWidth, double? referenceHeight}) {
    if (_providers[index] == null && _errors[index] == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_ensureLoaded(index));
      });
    }
    return _ImageStage(
      provider: _providers[index],
      aspectRatio: _aspectRatios[index] ?? 1.0,
      error: _errors[index],
      zoomPercent: _zoomPercent,
      zoomBase: _zoomBase,
      listMode: _mode == _ImageMode.list,
      referenceWidth: referenceWidth,
      referenceHeight: referenceHeight,
    );
  }
}

class _ImageStage extends StatefulWidget {
  const _ImageStage({
    required this.provider,
    required this.aspectRatio,
    required this.error,
    required this.zoomPercent,
    required this.zoomBase,
    required this.listMode,
    this.referenceWidth,
    this.referenceHeight,
  });

  final ImageProvider? provider;
  final double aspectRatio;
  final String? error;
  final double zoomPercent;
  final _ImageZoomBase zoomBase;
  final bool listMode;
  final double? referenceWidth;
  final double? referenceHeight;

  @override
  State<_ImageStage> createState() => _ImageStageState();
}

class _ImageStageState extends State<_ImageStage> {
  final ScrollController _verticalScroll = ScrollController();
  final ScrollController _horizontalScroll = ScrollController();

  @override
  void dispose() {
    _verticalScroll.dispose();
    _horizontalScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = widget.provider;
    if (image == null) {
      Widget content;
      if (widget.error != null) {
        content = Padding(
          padding: const EdgeInsets.all(Space.pad),
          child: Text(
            widget.error!,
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
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: context.appColors.panel,
            borderRadius: BorderRadius.circular(Corner.radius),
            border: Border.all(color: context.appColors.line),
          ),
          child: SizedBox.expand(child: Center(child: content)),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportWidth = constraints.maxWidth;
        final viewportHeight = constraints.maxHeight;
        final referenceWidth = widget.referenceWidth ?? viewportWidth;
        final referenceHeight = widget.referenceHeight ?? viewportHeight;
        final ratio = widget.aspectRatio > 0 ? widget.aspectRatio : 1.0;
        final zoom = widget.zoomPercent / 100;
        final byHeight = widget.zoomBase == _ImageZoomBase.height;
        const margin = Space.gap;
        final horizontalExtra = 2 * margin + 2 * Space.gap;
        final verticalExtra =
            2 * margin + (widget.listMode ? 0 : 2 * Space.gap);
        final double contentWidth;
        final double contentHeight;
        final double imageWidth;
        final double imageHeight;
        if (byHeight) {
          contentHeight = math.max(verticalExtra + 1, referenceHeight * zoom);
          imageHeight = math.max(1.0, contentHeight - verticalExtra);
          imageWidth = imageHeight * ratio;
          contentWidth = imageWidth + horizontalExtra;
        } else {
          contentWidth = math.max(horizontalExtra + 1, referenceWidth * zoom);
          imageWidth = math.max(1.0, contentWidth - horizontalExtra);
          imageHeight = imageWidth / ratio;
          contentHeight = imageHeight + verticalExtra;
        }
        final block = SizedBox(
          width: imageWidth,
          height: imageHeight,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              border: Border.all(color: context.appColors.line),
            ),
            child: Image(
              image: image,
              fit: BoxFit.fill,
              gaplessPlayback: true,
              filterQuality: FilterQuality.medium,
            ),
          ),
        );
        final framed = Padding(
          padding: const EdgeInsets.all(margin),
          child: block,
        );
        final containerPadding = widget.listMode
            ? const EdgeInsets.symmetric(horizontal: Space.gap)
            : const EdgeInsets.all(Space.gap);
        final container = Padding(padding: containerPadding, child: framed);
        final overflowsHorizontally = contentWidth > viewportWidth + 0.5;
        final overflowsVertically = contentHeight > viewportHeight + 0.5;
        if (!overflowsHorizontally && !overflowsVertically) {
          return Center(child: container);
        }
        final sceneWidth = math.max(contentWidth, viewportWidth);
        final sceneHeight = math.max(contentHeight, viewportHeight);
        Widget scrollable = SizedBox(
          width: sceneWidth,
          height: sceneHeight,
          child: Center(child: container),
        );
        scrollable = SingleChildScrollView(
          controller: _horizontalScroll,
          scrollDirection: Axis.horizontal,
          physics: overflowsHorizontally
              ? null
              : const NeverScrollableScrollPhysics(),
          child: scrollable,
        );
        if (overflowsHorizontally) {
          scrollable = Scrollbar(
            controller: _horizontalScroll,
            thumbVisibility: true,
            scrollbarOrientation: ScrollbarOrientation.bottom,
            child: scrollable,
          );
        }
        scrollable = SingleChildScrollView(
          controller: _verticalScroll,
          physics: overflowsVertically
              ? null
              : const NeverScrollableScrollPhysics(),
          child: scrollable,
        );
        if (overflowsVertically) {
          scrollable = Scrollbar(
            controller: _verticalScroll,
            thumbVisibility: true,
            child: scrollable,
          );
        }
        return scrollable;
      },
    );
  }
}

class _ImageDisplaySettingsDialog extends StatefulWidget {
  const _ImageDisplaySettingsDialog({
    required this.zoomPercent,
    required this.zoomBase,
  });

  final double zoomPercent;
  final _ImageZoomBase zoomBase;

  @override
  State<_ImageDisplaySettingsDialog> createState() =>
      _ImageDisplaySettingsDialogState();
}

class _ImageDisplaySettingsDialogState
    extends State<_ImageDisplaySettingsDialog> {
  late double _zoomPercent = widget.zoomPercent;
  late _ImageZoomBase _zoomBase = widget.zoomBase;

  @override
  Widget build(BuildContext context) {
    final accent = context.appColors.accent;
    return Dialog(
      insetPadding: const EdgeInsets.all(Space.gap),
      backgroundColor: context.appColors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 16,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corner.radius),
        side: BorderSide(color: context.appColors.line),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: context.appColors.bg,
              padding: const EdgeInsets.all(Space.pad),
              child: Text(
                'Configuração de exibição',
                style: TextStyle(
                  fontSize: Type.base,
                  fontWeight: FontWeight.w600,
                  color: context.appColors.text,
                ),
              ),
            ),
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            Padding(
              padding: const EdgeInsets.all(Space.pad),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Zoom',
                          style: TextStyle(
                            fontSize: Type.base,
                            fontWeight: FontWeight.w600,
                            color: context.appColors.muted,
                          ),
                        ),
                      ),
                      Text(
                        '${_zoomPercent.round()}%',
                        style: TextStyle(
                          fontSize: Type.base,
                          fontFamily: Palette.mono,
                          color: context.appColors.text,
                        ),
                      ),
                    ],
                  ),
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      activeTrackColor: accent,
                      inactiveTrackColor: context.appColors.line,
                      thumbColor: accent,
                      overlayColor: accent.withValues(alpha: 0.15),
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 6,
                      ),
                      overlayShape: const RoundSliderOverlayShape(
                        overlayRadius: 12,
                      ),
                    ),
                    child: Slider(
                      value: _zoomPercent,
                      min: 10,
                      max: 400,
                      divisions: 78,
                      onChanged: (value) =>
                          setState(() => _zoomPercent = value),
                    ),
                  ),
                  const SizedBox(height: Space.pad),
                  Text(
                    'Base do zoom',
                    style: TextStyle(
                      fontSize: Type.base,
                      fontWeight: FontWeight.w600,
                      color: context.appColors.muted,
                    ),
                  ),
                  const SizedBox(height: Space.gap),
                  Container(
                    decoration: BoxDecoration(
                      color: context.appColors.panel,
                      borderRadius: BorderRadius.circular(Corner.radius),
                      border: Border.all(color: context.appColors.line),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        _ImageZoomBaseRow(
                          label: 'Em relação à altura',
                          selected: _zoomBase == _ImageZoomBase.height,
                          onTap: () =>
                              setState(() => _zoomBase = _ImageZoomBase.height),
                        ),
                        Divider(
                          height: 1,
                          thickness: 1,
                          color: context.appColors.line,
                        ),
                        _ImageZoomBaseRow(
                          label: 'Em relação à largura',
                          selected: _zoomBase == _ImageZoomBase.width,
                          onTap: () =>
                              setState(() => _zoomBase = _ImageZoomBase.width),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            Container(
              color: context.appColors.panel,
              padding: const EdgeInsets.all(Space.pad),
              child: Row(
                children: [
                  Expanded(
                    child: _ImageDialogButton(
                      label: 'CANCELAR',
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: Space.gap),
                  Expanded(
                    child: _ImageDialogButton(
                      label: 'SALVAR',
                      onTap: () => Navigator.of(context).pop(
                        _ImageDisplaySettings(
                          zoomPercent: _zoomPercent,
                          zoomBase: _zoomBase,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImageZoomBaseRow extends StatelessWidget {
  const _ImageZoomBaseRow({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      mouseCursor: SystemMouseCursors.click,
      hoverColor: context.appColors.hover,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(
          horizontal: Space.pad,
          vertical: Space.gap,
        ),
        color: selected ? context.appColors.selection : Colors.transparent,
        child: Row(
          children: [
            Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected
                      ? context.appColors.accent
                      : context.appColors.line,
                  width: 2,
                ),
              ),
              child: selected
                  ? Center(
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: context.appColors.accent,
                        ),
                      ),
                    )
                  : null,
            ),
            const SizedBox(width: Space.pad),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: Type.base,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: context.appColors.text,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImageDialogButton extends StatelessWidget {
  const _ImageDialogButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onTap,
      style:
          OutlinedButton.styleFrom(
            foregroundColor: context.appColors.text,
            side: BorderSide(color: context.appColors.line),
            minimumSize: const Size(0, 48),
            padding: const EdgeInsets.symmetric(horizontal: Space.pad),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Corner.radius),
            ),
            textStyle: const TextStyle(
              fontSize: Type.base,
              fontWeight: FontWeight.w500,
            ),
          ).copyWith(
            mouseCursor: const WidgetStatePropertyAll(SystemMouseCursors.click),
          ),
      child: Text(label),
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
