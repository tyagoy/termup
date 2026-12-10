import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'script_drawer.dart' show Corner, IconSize, Palette, Space, Type;
import 'interface_theme.dart';

/// Right-side drawer that lists the folder of the active shell and lets the
/// user navigate the file system with the mouse.
class FilesDrawer extends StatefulWidget {
  const FilesDrawer({
    super.key,
    required this.initialPath,
    required this.visible,
    required this.onApplyPath,
  });

  final String initialPath;
  final bool visible;
  final ValueChanged<String> onApplyPath;

  @override
  State<FilesDrawer> createState() => _FilesDrawerState();
}

class _FilesDrawerState extends State<FilesDrawer> {
  late String _path = widget.initialPath;
  List<_FileEntry> _entries = const [];
  bool _loading = true;
  String? _error;
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant FilesDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final opened = !oldWidget.visible && widget.visible;
    final pathChanged =
        widget.visible && oldWidget.initialPath != widget.initialPath;
    if (opened || pathChanged) {
      _path = widget.initialPath;
      _loading = true;
      _error = null;
      _load();
    }
  }

  Future<void> _load() async {
    final target = _path;
    final id = ++_requestId;
    _loading = true;
    _error = null;

    try {
      final entries = await _listDirectory(target);
      if (!mounted || id != _requestId) return;
      setState(() {
        _entries = entries;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || id != _requestId) return;
      setState(() {
        _entries = const [];
        _error = 'Não foi possível abrir a pasta.';
        _loading = false;
      });
    }
  }

  Future<List<_FileEntry>> _listDirectory(String path) async {
    final entries = <_FileEntry>[];
    await for (final entity in Directory(path).list(followLinks: false)) {
      final name = p.basename(entity.path);
      if (name.isEmpty) continue;
      final FileSystemEntityType type;
      try {
        type = (await entity.stat()).type;
      } catch (_) {
        continue;
      }
      if (type != FileSystemEntityType.directory &&
          type != FileSystemEntityType.file) {
        continue;
      }
      entries.add(
        _FileEntry(
          path: entity.path,
          name: name,
          isDirectory: type == FileSystemEntityType.directory,
        ),
      );
    }
    entries.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return entries;
  }

  void _openFolder(String path) {
    if (!mounted) return;
    setState(() {
      _path = path;
      _loading = true;
      _error = null;
    });
    _load();
  }

  void _goUp() {
    final parent = p.dirname(_path);
    if (parent == _path) return;
    _openFolder(parent);
  }

  bool get _canGoUp => p.dirname(_path) != _path;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.appColors.panel,
      elevation: 24,
      shadowColor: Colors.black,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(),
          Expanded(child: _body()),
        ],
      ),
    );
  }

  Widget _header() {
    return Container(
      padding: const EdgeInsets.fromLTRB(
        Space.pad,
        Space.gap,
        Space.gap,
        Space.gap,
      ),
      decoration: BoxDecoration(
        color: context.appColors.surface,
        border: Border(bottom: BorderSide(color: context.appColors.line)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Tooltip(
              message: '$_path\nAplicar no Shell',
              waitDuration: const Duration(milliseconds: 500),
              child: InkWell(
                onTap: () => widget.onApplyPath(_path),
                mouseCursor: SystemMouseCursors.click,
                borderRadius: BorderRadius.circular(Corner.radius),
                hoverColor: context.appColors.hover,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: Space.gap,
                    vertical: Space.gap,
                  ),
                  child: Text(
                    _path,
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
            ),
          ),
          const SizedBox(width: Space.gap),
          _FilesIconButton(
            icon: Icons.arrow_upward_rounded,
            tooltip: 'Subir',
            onTap: _canGoUp ? _goUp : null,
          ),
        ],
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
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.all(Space.pad),
        child: Text(
          _error!,
          style: TextStyle(
            fontSize: Type.base,
            color: context.appColors.danger,
          ),
        ),
      );
    }
    if (_entries.isEmpty) {
      return Center(
        child: Text(
          'Pasta Vazia',
          style: TextStyle(fontSize: Type.base, color: context.appColors.muted),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: Space.gap),
      itemCount: _entries.length,
      separatorBuilder: (_, _) =>
          Divider(height: 1, thickness: 1, color: context.appColors.line),
      itemBuilder: (context, index) {
        final entry = _entries[index];
        return _FileRow(
          entry: entry,
          onTap: entry.isDirectory ? () => _openFolder(entry.path) : null,
        );
      },
    );
  }
}

class _FileEntry {
  const _FileEntry({
    required this.path,
    required this.name,
    required this.isDirectory,
  });

  final String path;
  final String name;
  final bool isDirectory;
}

class _FileRow extends StatelessWidget {
  const _FileRow({required this.entry, required this.onTap});

  final _FileEntry entry;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: Space.gap,
        vertical: Space.gap,
      ),
      child: Row(
        children: [
          Icon(
            entry.isDirectory
                ? Icons.folder_outlined
                : Icons.insert_drive_file_outlined,
            size: IconSize.base,
            color: entry.isDirectory
                ? context.appColors.accent
                : context.appColors.muted,
          ),
          const SizedBox(width: Space.gap),
          Expanded(
            child: Text(
              entry.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: Type.base,
                fontFamily: Palette.mono,
                color: entry.isDirectory
                    ? context.appColors.text
                    : context.appColors.muted,
              ),
            ),
          ),
        ],
      ),
    );

    if (onTap == null) return content;

    return InkWell(
      onTap: onTap,
      mouseCursor: SystemMouseCursors.click,
      hoverColor: context.appColors.hover,
      child: content,
    );
  }
}

class _FilesIconButton extends StatelessWidget {
  const _FilesIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        mouseCursor: enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        borderRadius: BorderRadius.circular(Corner.radius),
        hoverColor: context.appColors.hover,
        child: Padding(
          padding: const EdgeInsets.all(Space.gap),
          child: Icon(
            icon,
            size: IconSize.base,
            color: enabled
                ? context.appColors.muted
                : context.appColors.muted.withValues(alpha: 0.35),
          ),
        ),
      ),
    );
  }
}
