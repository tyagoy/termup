import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:path/path.dart' as p;

import 'clipboard_drawer.dart';
import 'clipboard_store.dart';
import 'code_viewer_drawer.dart';
import 'favorites_store.dart';
import 'image_drawer.dart';
import 'interface_theme.dart';
import 'markdown_drawer.dart';
import 'script_drawer.dart' show Corner, IconSize, Palette, Space, Type;
import 'script_store.dart' show defaultHomeDirectory;
import 'settings_store.dart' show FilesLayout, FilesSettings;
import 'terminal_controller.dart';
import 'video_drawer.dart';

/// Right-side drawer that lists the folder of the active shell and lets the
/// user navigate the file system with the mouse.
class FilesDrawer extends StatefulWidget {
  const FilesDrawer({
    super.key,
    required this.controller,
    required this.path,
    required this.visible,
    required this.onNavigate,
    required this.onClose,
    this.onOpenGit,
    this.onOpenDocker,
    this.favoritesStore,
    this.clipboard,
    this.filesSettings = const FilesSettings(),
    this.onFilesSettingsChanged,
  });

  final TerminalController controller;
  final String path;
  final bool visible;
  final ValueChanged<String> onNavigate;
  final VoidCallback onClose;
  final ValueChanged<String>? onOpenGit;
  final ValueChanged<String>? onOpenDocker;
  final FavoritesStore? favoritesStore;
  final ClipboardStore? clipboard;
  final FilesSettings filesSettings;
  final ValueChanged<FilesSettings>? onFilesSettingsChanged;

  @override
  State<FilesDrawer> createState() => _FilesDrawerState();
}

class _FilesDrawerState extends State<FilesDrawer> {
  late String _path;
  List<_FileEntry> _entries = const [];
  bool _loading = true;
  bool _remote = false;
  late FilesSettings _filesSettings = widget.filesSettings;
  String? _error;
  int _requestId = 0;
  final ScrollController _gridScroll = ScrollController();
  late final FavoritesStore _favoritesStore =
      widget.favoritesStore ?? FavoritesStore();
  late final ClipboardStore _clipboard = widget.clipboard ?? ClipboardStore();
  List<_Volume> _volumes = const [];
  List<FavoriteEntry> _favorites = const [];
  String _activeHome = defaultHomeDirectory();
  int _sidebarRequestId = 0;

  @override
  void initState() {
    super.initState();
    _path = widget.path;
    _load();
  }

  @override
  void didUpdateWidget(covariant FilesDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filesSettings != widget.filesSettings) {
      _filesSettings = widget.filesSettings;
    }
    final opened = !oldWidget.visible && widget.visible;
    final controllerChanged = oldWidget.controller != widget.controller;
    final pathChanged = widget.visible && oldWidget.path != widget.path;
    if (opened || controllerChanged || pathChanged) {
      _path = widget.path;
      _loading = true;
      _error = null;
      _load();
    }
  }

  Future<void> _load() async {
    final id = ++_requestId;
    _loading = true;
    _error = null;

    var remote = _remote;
    try {
      remote = await widget.controller.isRemoteShell(force: true);
      final target = _path;

      final List<_FileEntry> entries;
      if (remote) {
        final shellEntries = await _listShellDirectory(target);
        if (shellEntries == null) {
          throw StateError('shell listing unavailable');
        }
        entries = shellEntries;
      } else {
        entries = await _listDirectory(target);
      }

      if (!mounted || id != _requestId) return;
      final remoteChanged = remote != _remote;
      setState(() {
        _remote = remote;
        _entries = entries;
        _loading = false;
      });
      if (remoteChanged || _volumes.isEmpty) {
        unawaited(_loadSidebar(remote));
      }
    } catch (_) {
      if (!mounted || id != _requestId) return;
      final remoteChanged = remote != _remote;
      setState(() {
        _remote = remote;
        _entries = const [];
        _error = remote
            ? 'Não foi possível listar a pasta pelo shell.'
            : 'Não foi possível abrir a pasta.';
        _loading = false;
      });
      if (remoteChanged || _volumes.isEmpty) {
        unawaited(_loadSidebar(remote));
      }
    }
  }

  Future<void> _loadSidebar(bool remote) async {
    final id = ++_sidebarRequestId;
    final activeHome = await _resolveActiveHome(remote);
    final favorites = await _favoritesStore.load();
    final volumes = await _loadVolumes(remote, activeHome);
    if (!mounted || id != _sidebarRequestId) return;
    setState(() {
      _activeHome = activeHome;
      _favorites = favorites;
      _volumes = volumes;
    });
  }

  Future<String> _resolveActiveHome(bool remote) async {
    if (!remote) return defaultHomeDirectory();
    final output = await widget.controller.runShellCommand(
      'printf %s "\$HOME"',
      hideTrailingPrompt: true,
      timeout: const Duration(seconds: 5),
    );
    final value = output?.trim();
    if (value != null && value.isNotEmpty) return value;
    final cwd = widget.controller.currentDirectory;
    return cwd.isNotEmpty ? cwd : '/';
  }

  Future<List<_Volume>> _loadVolumes(bool remote, String activeHome) async {
    String? raw;
    if (remote) {
      raw = await widget.controller.runShellCommand(
        'cat /proc/mounts 2>/dev/null',
        hideTrailingPrompt: true,
        timeout: const Duration(seconds: 8),
      );
    } else if (Platform.isLinux) {
      try {
        raw = await File('/proc/self/mounts').readAsString();
      } catch (_) {
        try {
          raw = await File('/proc/mounts').readAsString();
        } catch (_) {}
      }
    }

    final byPath = <String, _Volume>{};
    if (raw != null) {
      for (final line in raw.split('\n')) {
        final fields = line.split(' ');
        if (fields.length < 3) continue;
        final mount = _unescapeMount(fields[1]);
        final fstype = fields[2];
        final options = fields.length > 3 ? fields[3] : '';
        if (fstype == 'btrfs' &&
            (options.contains('subvol=') || options.contains('subvolid=')) &&
            mount != '/' &&
            mount != '/home') {
          continue;
        }
        if (!_isRealVolume(mount, fstype)) continue;
        if (!remote && !FileSystemEntity.isDirectorySync(mount)) continue;
        byPath[mount] = _Volume(
          label: _volumeLabel(mount, activeHome),
          path: mount,
          icon: _volumeIcon(mount, activeHome),
        );
      }
    }

    if (byPath.isEmpty) {
      byPath['/'] = const _Volume(
        label: 'Sistema',
        path: '/',
        icon: Icons.storage_rounded,
      );
      if (activeHome.isNotEmpty && activeHome != '/') {
        byPath[activeHome] = _Volume(
          label: 'Home',
          path: activeHome,
          icon: Icons.home_rounded,
        );
      }
    }

    final volumes = byPath.values.toList()
      ..sort((a, b) {
        if (a.path == '/') return -1;
        if (b.path == '/') return 1;
        if (a.path == activeHome) return -1;
        if (b.path == activeHome) return 1;
        return a.path.compareTo(b.path);
      });
    return volumes;
  }

  bool _isRealVolume(String mount, String fstype) {
    if (!mount.startsWith('/')) return false;
    if (mount == '/') return true;
    const pseudo = {
      'proc',
      'sysfs',
      'devtmpfs',
      'devpts',
      'tmpfs',
      'cgroup',
      'cgroup2',
      'securityfs',
      'pstore',
      'bpf',
      'tracefs',
      'debugfs',
      'configfs',
      'fusectl',
      'mqueue',
      'hugetlbfs',
      'nsfs',
      'autofs',
      'binfmt_misc',
      'rpc_pipefs',
      'efivarfs',
      'fuse.gvfsd-fuse',
      'fuse.portal',
    };
    if (pseudo.contains(fstype)) return false;
    if (const {'nfs', 'nfs4', 'cifs', 'smb3', 'fuse.sshfs'}.contains(fstype)) {
      return true;
    }
    if (mount == '/home') return true;
    if (mount.startsWith('/media/') ||
        mount.startsWith('/run/media/') ||
        mount.startsWith('/mnt/')) {
      return true;
    }

    const systemPaths = [
      '/boot',
      '/etc',
      '/usr',
      '/var',
      '/opt',
      '/srv',
      '/root',
      '/tmp',
      '/run',
      '/snap',
      '/proc',
      '/sys',
      '/dev',
    ];
    for (final prefix in systemPaths) {
      if (mount == prefix || mount.startsWith('$prefix/')) return false;
    }

    return mount.split('/').where((segment) => segment.isNotEmpty).length == 1;
  }

  String _unescapeMount(String value) {
    return value.replaceAllMapped(RegExp(r'\\([0-7]{3})'), (match) {
      return String.fromCharCode(int.parse(match.group(1)!, radix: 8));
    });
  }

  String _volumeLabel(String mount, String activeHome) {
    if (mount == '/') return 'Sistema';
    if (mount == activeHome || mount == '/home') return 'Home';
    if (mount.startsWith('/media/') ||
        mount.startsWith('/run/media/') ||
        mount.startsWith('/mnt/')) {
      final base = p.basename(mount);
      return base.isEmpty ? mount : base;
    }
    return mount;
  }

  IconData _volumeIcon(String mount, String activeHome) {
    if (mount == '/') return Icons.storage_rounded;
    if (mount == activeHome || mount == '/home') return Icons.home_rounded;
    if (mount.startsWith('/media/') || mount.startsWith('/run/media/')) {
      return Icons.usb_rounded;
    }
    return Icons.folder_rounded;
  }

  String _favoritePath(FavoriteEntry favorite) {
    final localHome = defaultHomeDirectory();
    final path = favorite.path;
    if (_activeHome == localHome) return path;
    if (path == localHome) return _activeHome;
    final prefix = '$localHome${p.separator}';
    if (path.startsWith(prefix)) {
      return '$_activeHome${path.substring(localHome.length)}';
    }
    return path;
  }

  Widget _favoriteRow(FavoriteEntry favorite) {
    final path = _favoritePath(favorite);
    return _SidebarRow(
      icon: Icons.star_rounded,
      label: favorite.name,
      tooltip: path,
      selected: path == _path,
      onTap: () => _openFolder(path),
    );
  }

  bool get _isCurrentFavorite =>
      _favorites.any((favorite) => _favoritePath(favorite) == _path);

  String _defaultFavoriteName() {
    final base = p.basename(_path);
    return base.isEmpty ? _path : base;
  }

  Future<void> _showFavoritesDialog() async {
    FavoriteEntry? existing;
    for (final favorite in _favorites) {
      if (_favoritePath(favorite) == _path) {
        existing = favorite;
        break;
      }
    }

    final request = await showDialog<_FavoriteRequest>(
      context: context,
      barrierColor: context.appColors.scrim,
      builder: (_) => _FavoriteDialog(
        currentPath: _path,
        initialName: existing?.name ?? _defaultFavoriteName(),
        initialPath: _path,
        initialEnabled: existing != null,
        remote: _remote,
      ),
    );
    if (request == null || !mounted) return;

    final updated = [
      for (final favorite in _favorites)
        if (_favoritePath(favorite) != _path &&
            (!request.enabled || _favoritePath(favorite) != request.path))
          favorite,
    ];
    if (request.enabled) {
      updated.add(FavoriteEntry(name: request.name, path: request.path));
    }

    await _favoritesStore.save(updated);
    if (!mounted) return;
    setState(() => _favorites = updated);
  }

  Widget _sidebarSection({
    required String title,
    required String empty,
    required List<Widget> rows,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            Space.pad,
            Space.gap,
            Space.pad,
            Space.gap,
          ),
          child: Text(
            title,
            style: TextStyle(
              fontSize: Type.base,
              fontWeight: FontWeight.w600,
              color: context.appColors.muted,
            ),
          ),
        ),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.pad),
            child: Text(
              empty,
              style: TextStyle(
                fontSize: Type.base,
                color: context.appColors.muted,
              ),
            ),
          )
        else
          Container(
            decoration: BoxDecoration(
              color: context.appColors.panel,
              borderRadius: BorderRadius.circular(Corner.radius),
              border: Border.all(color: context.appColors.line),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var i = 0; i < rows.length; i++) ...[
                  rows[i],
                  if (i < rows.length - 1)
                    Divider(
                      height: 1,
                      thickness: 1,
                      color: context.appColors.line,
                    ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Future<List<_FileEntry>?> _listShellDirectory(String path) async {
    final shellEntries = await widget.controller.listShellDirectory(path);
    if (shellEntries == null) return null;
    final entries = [
      for (final entry in shellEntries)
        _FileEntry(
          path: p.join(path, entry.name),
          name: entry.name,
          isDirectory: entry.isDirectory,
          modified: entry.modified,
        ),
    ];
    entries.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return entries;
  }

  Future<List<_FileEntry>> _listDirectory(String path) async {
    final entries = <_FileEntry>[];
    await for (final entity in Directory(path).list(followLinks: false)) {
      final name = p.basename(entity.path);
      if (name.isEmpty) continue;
      final FileStat stat;
      try {
        stat = await entity.stat();
      } catch (_) {
        continue;
      }
      final type = stat.type;
      if (type != FileSystemEntityType.directory &&
          type != FileSystemEntityType.file) {
        continue;
      }
      entries.add(
        _FileEntry(
          path: entity.path,
          name: name,
          isDirectory: type == FileSystemEntityType.directory,
          modified: stat.modified,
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
    if (_gridScroll.hasClients) _gridScroll.jumpTo(0);
    if (path == _path) {
      setState(() {
        _loading = true;
        _error = null;
      });
      _load();
      return;
    }
    widget.onNavigate(path);
  }

  Future<void> _showDisplaySettingsDialog() async {
    final settings = await showDialog<FilesSettings>(
      context: context,
      barrierColor: context.appColors.scrim,
      builder: (_) => _DisplaySettingsDialog(initial: _filesSettings),
    );
    if (settings == null || !mounted) return;
    setState(() => _filesSettings = settings);
    widget.onFilesSettingsChanged?.call(settings);
  }

  Future<void> _showDetails(_FileEntry entry) async {
    await showDialog<void>(
      context: context,
      barrierColor: context.appColors.scrim,
      builder: (_) => _FileDetailsDialog(
        entry: entry,
        controller: widget.controller,
        remote: _remote,
      ),
    );
    if (mounted) _load();
  }

  bool _isMarkdown(String name) {
    final lower = name.toLowerCase();
    const extensions = ['.md', '.markdown', '.mdown', '.mkd'];
    return extensions.any((extension) => lower.endsWith(extension));
  }

  Future<void> _openMarkdown(_FileEntry entry) async {
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Markdown',
      barrierColor: context.appColors.scrim,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, _, _) => MarkdownDrawer(
        controller: widget.controller,
        title: entry.name,
        path: entry.path,
        remote: _remote,
      ),
      transitionBuilder: (_, animation, _, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        );
      },
    );
  }

  Future<void> _openCode(_FileEntry entry) async {
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Código',
      barrierColor: context.appColors.scrim,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, _, _) => CodeViewerDrawer(
        controller: widget.controller,
        title: entry.name,
        path: entry.path,
        remote: _remote,
      ),
      transitionBuilder: (_, animation, _, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        );
      },
    );
  }

  Future<void> _openImage(_FileEntry entry) async {
    final images = [
      for (final item in _visibleEntries)
        if (!item.isDirectory && _isImageFile(item.name)) item.path,
    ];
    if (images.isEmpty) images.add(entry.path);

    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Imagem',
      barrierColor: context.appColors.scrim,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, _, _) => ImageDrawer(
        controller: widget.controller,
        title: entry.name,
        initialPath: entry.path,
        images: images,
        remote: _remote,
      ),
      transitionBuilder: (_, animation, _, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        );
      },
    );
  }

  Future<void> _openVideo(_FileEntry entry) async {
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Vídeo',
      barrierColor: context.appColors.scrim,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, _, _) =>
          VideoDrawer(title: entry.name, path: entry.path, remote: _remote),
      transitionBuilder: (_, animation, _, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        );
      },
    );
  }

  Future<void> _openClipboard() async {
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Área de transferência',
      barrierColor: context.appColors.scrim,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, _, _) => ClipboardDrawer(
        controller: widget.controller,
        directory: _path,
        remote: _remote,
        store: _clipboard,
        onChanged: () {
          if (mounted) unawaited(_load());
        },
      ),
      transitionBuilder: (_, animation, _, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        );
      },
    );
  }

  void _addToClipboard(_FileEntry entry, ClipboardOperation operation) {
    _clipboard.add(
      ClipboardItem(
        name: entry.name,
        path: entry.path,
        isDirectory: entry.isDirectory,
        operation: operation,
        remote: _remote,
      ),
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          operation == ClipboardOperation.copy
              ? '${entry.name} adicionado à área de transferência (copiar).'
              : '${entry.name} adicionado à área de transferência (mover).',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _showFileMenu(_FileEntry entry, Offset globalPosition) async {
    const menuWidth = 220.0;
    const menuHeight = 3 * 44.0 + 1 + 16;
    final media = MediaQuery.sizeOf(context);
    final left = math.max(
      Space.gap,
      math.min(globalPosition.dx, media.width - menuWidth - Space.gap),
    );
    final top = math.max(
      Space.gap,
      math.min(globalPosition.dy, media.height - menuHeight - Space.gap),
    );
    final action = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Ações do arquivo',
      barrierColor: Colors.transparent,
      transitionDuration: Duration.zero,
      pageBuilder: (dialogContext, _, _) {
        return Focus(
          autofocus: true,
          onKeyEvent: (node, event) {
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.escape) {
              Navigator.of(dialogContext).pop();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Stack(
            children: [
              Positioned(
                left: left,
                top: top,
                child: _FileContextMenu(
                  onAction: (value) => Navigator.of(dialogContext).pop(value),
                ),
              ),
            ],
          ),
        );
      },
      transitionBuilder: (_, _, _, child) => child,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'copy':
        _addToClipboard(entry, ClipboardOperation.copy);
      case 'move':
        _addToClipboard(entry, ClipboardOperation.move);
      case 'details':
        unawaited(_showDetails(entry));
    }
  }

  Future<void> _showCreateDialog() async {
    final request = await showDialog<_CreateRequest>(
      context: context,
      barrierColor: context.appColors.scrim,
      builder: (_) => const _CreateEntryDialog(),
    );
    if (request == null || !mounted) return;

    final kind = request.kind;
    final name = request.name;
    final target = _remote ? p.posix.join(_path, name) : p.join(_path, name);
    final label = switch (kind) {
      _CreateKind.folder => 'o diretório',
      _CreateKind.file => 'o arquivo',
      _CreateKind.link => 'o símbolo',
    };
    final failure = 'Não foi possível criar $label.';
    String? error;

    try {
      if (_remote) {
        if (await widget.controller.shellPathExists(target)) {
          error = 'Já existe um item com esse nome.';
        } else {
          final command = switch (kind) {
            _CreateKind.folder => 'mkdir -- ${_quoteShellPath(target)}',
            _CreateKind.file => 'touch -- ${_quoteShellPath(target)}',
            _CreateKind.link =>
              'ln -s -- ${_quoteShellPath(request.target ?? '')} '
                  '${_quoteShellPath(target)}',
          };
          final output = await widget.controller.runShellCommand(
            '$command && printf "__TERMUP_CREATE_OK__"',
            hideTrailingPrompt: true,
          );
          if (output == null || !output.contains('__TERMUP_CREATE_OK__')) {
            error = failure;
          }
        }
      } else if (await FileSystemEntity.type(target) !=
          FileSystemEntityType.notFound) {
        error = 'Já existe um item com esse nome.';
      } else {
        switch (kind) {
          case _CreateKind.folder:
            await Directory(target).create();
          case _CreateKind.file:
            await File(target).create(exclusive: true);
          case _CreateKind.link:
            await Link(target).create(request.target ?? '');
        }
      }
    } catch (_) {
      error = failure;
    }

    if (!mounted) return;
    if (error != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error)));
      return;
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.appColors.surface,
      elevation: 24,
      shadowColor: Colors.black,
      child: Container(
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: context.appColors.line)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(width: 260, child: _leftPane()),
                  Expanded(child: _rightPane()),
                ],
              ),
            ),
            _actionBar(),
          ],
        ),
      ),
    );
  }

  Widget _leftPane() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _leftTitleBar(),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(Space.gap),
            children: [
              _sidebarSection(
                title: 'Favoritos',
                empty: 'Nenhum favorito',
                rows: [
                  for (final favorite in _favorites) _favoriteRow(favorite),
                ],
              ),
              const SizedBox(height: Space.pad),
              _sidebarSection(
                title: 'Volumes',
                empty: 'Nenhum volume',
                rows: [
                  for (final volume in _volumes)
                    _SidebarRow(
                      icon: volume.icon,
                      label: volume.label,
                      tooltip: volume.path,
                      selected: volume.path == _path,
                      onTap: () => _openFolder(volume.path),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _leftTitleBar() {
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
        child: SizedBox(
          height: 40,
          child: Row(
            children: [
              Icon(
                Icons.folder_outlined,
                size: IconSize.base,
                color: context.appColors.muted,
              ),
              const SizedBox(width: Space.gap),
              Text(
                'Arquivos',
                style: TextStyle(
                  fontSize: Type.base,
                  fontWeight: FontWeight.w600,
                  color: context.appColors.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _rightPane() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _rightTitleBar(),
        Expanded(child: _body()),
      ],
    );
  }

  Widget _rightTitleBar() {
    return Material(
      color: context.appColors.bg,
      child: Container(
        padding: const EdgeInsets.fromLTRB(
          Space.gap,
          Space.gap,
          Space.gap,
          Space.gap,
        ),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: context.appColors.line)),
        ),
        child: Row(
          children: [
            Expanded(child: _breadcrumbs()),
            _FilesIconButton(
              icon: Icons.close_rounded,
              tooltip: 'Fechar',
              onTap: widget.onClose,
            ),
          ],
        ),
      ),
    );
  }

  Widget _breadcrumbs() {
    final crumbs = _breadcrumbSegments();
    if (crumbs.isEmpty) {
      return Text(
        '—',
        style: TextStyle(
          fontSize: Type.base,
          fontFamily: Palette.mono,
          color: context.appColors.text,
        ),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < crumbs.length; i++) ...[
            if (i > 0)
              ExcludeSemantics(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Text(
                    '›',
                    style: TextStyle(
                      fontSize: 16,
                      height: 1,
                      fontFamily: Palette.mono,
                      color: context.appColors.muted,
                    ),
                  ),
                ),
              ),
            _Breadcrumb(
              label: crumbs[i].label,
              icon: i == 0 ? Icons.storage_rounded : null,
              path: crumbs[i].path,
              current: i == crumbs.length - 1,
              onTap: () => _openFolder(crumbs[i].path),
            ),
          ],
        ],
      ),
    );
  }

  List<_BreadcrumbSegment> _breadcrumbSegments() {
    final path = _path;
    if (path.isEmpty) return const [];

    if (path.startsWith('/')) {
      final crumbs = <_BreadcrumbSegment>[const _BreadcrumbSegment('/', '/')];
      var current = '';
      for (final segment in path.split('/')) {
        if (segment.isEmpty) continue;
        current = '$current/$segment';
        crumbs.add(_BreadcrumbSegment(segment, current));
      }
      return crumbs;
    }

    final root = p.rootPrefix(path);
    final crumbs = <_BreadcrumbSegment>[
      _BreadcrumbSegment(
        root.isEmpty ? path : root,
        root.isEmpty ? path : root,
      ),
    ];
    var current = root;
    final rest = root.isEmpty ? path : path.substring(root.length);
    for (final segment in p.split(rest)) {
      if (segment.isEmpty) continue;
      current = current.isEmpty ? segment : p.join(current, segment);
      crumbs.add(_BreadcrumbSegment(segment, current));
    }
    return crumbs;
  }

  Widget _actionBar() {
    return Material(
      color: context.appColors.panel,
      child: Container(
        padding: const EdgeInsets.fromLTRB(
          Space.pad,
          Space.gap,
          Space.gap,
          Space.gap,
        ),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: context.appColors.line)),
        ),
        child: Align(
          alignment: Alignment.centerRight,
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: Space.gap,
            runSpacing: Space.gap,
            children: [
              _groupedActions([
                _FilesGroupedActionButton(
                  icon: Icons.add_rounded,
                  tooltip: 'Adicionar',
                  onTap: _showCreateDialog,
                ),
                _FilesGroupedActionButton(
                  icon: Icons.content_paste_rounded,
                  tooltip: 'Colar',
                  onTap: _openClipboard,
                ),
                _FilesGroupedActionButton(
                  icon: _isCurrentFavorite
                      ? Icons.star_rounded
                      : Icons.star_outline_rounded,
                  tooltip: _isCurrentFavorite
                      ? 'Editar favorito'
                      : 'Adicionar aos favoritos',
                  onTap: _showFavoritesDialog,
                ),
                _FilesGroupedActionButton(
                  icon: Icons.visibility_rounded,
                  tooltip: 'Configurações de exibição',
                  onTap: _showDisplaySettingsDialog,
                ),
              ]),
              _groupedActions([
                _FilesGroupedActionButton(
                  tooltip: 'Abrir GitGUI',
                  onTap: widget.onOpenGit == null
                      ? null
                      : () => widget.onOpenGit!(_path),
                  iconBuilder: (color) => SvgPicture.asset(
                    'assets/icons/git-scm.svg',
                    width: IconSize.base,
                    height: IconSize.base,
                    colorFilter: widget.onOpenGit == null
                        ? ColorFilter.mode(color, BlendMode.srcIn)
                        : null,
                  ),
                ),
                _FilesGroupedActionButton(
                  tooltip: 'Abrir Docker',
                  onTap: widget.onOpenDocker == null
                      ? null
                      : () => widget.onOpenDocker!(_path),
                  iconBuilder: (color) => SvgPicture.asset(
                    'assets/icons/docker.svg',
                    width: IconSize.base,
                    height: IconSize.base,
                    colorFilter: widget.onOpenDocker == null
                        ? ColorFilter.mode(color, BlendMode.srcIn)
                        : null,
                  ),
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }

  Widget _groupedActions(List<Widget> buttons) {
    return Material(
      color: context.appColors.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corner.radius),
        side: BorderSide(color: context.appColors.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var index = 0; index < buttons.length; index++) ...[
            buttons[index],
            if (index < buttons.length - 1)
              Container(width: 1, height: 24, color: context.appColors.line),
          ],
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
    final entries = _visibleEntries;
    if (entries.isEmpty) {
      return Center(
        child: Text(
          'Pasta Vazia',
          style: TextStyle(fontSize: Type.base, color: context.appColors.muted),
        ),
      );
    }

    if (_filesSettings.layout == FilesLayout.list) {
      return _listBody(entries);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        const itemWidth = 252.0;
        const itemHeight = 40.0;
        const gap = Space.gap;
        final usableWidth = math.max(0.0, constraints.maxWidth - gap * 2);
        final columns = math.max(
          1,
          ((usableWidth + gap) / (itemWidth + gap)).floor(),
        );

        return GridView.builder(
          controller: _gridScroll,
          padding: const EdgeInsets.all(Space.gap),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: gap,
            mainAxisSpacing: gap,
            mainAxisExtent: itemHeight,
          ),
          itemCount: entries.length,
          itemBuilder: (context, index) {
            final entry = entries[index];
            return _FileTile(
              entry: entry,
              onTap: _entryTap(entry),
              onDoubleTap: _entryDoubleTap(entry),
              onSecondaryTap: (position) => _showFileMenu(entry, position),
            );
          },
        );
      },
    );
  }

  Widget _listBody(List<_FileEntry> entries) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _listHeader(),
        Expanded(
          child: ListView.builder(
            controller: _gridScroll,
            padding: EdgeInsets.zero,
            itemCount: entries.length,
            itemBuilder: (context, index) {
              final entry = entries[index];
              return _FileListRow(
                entry: entry,
                onTap: _entryTap(entry),
                onDoubleTap: _entryDoubleTap(entry),
                onSecondaryTap: (position) => _showFileMenu(entry, position),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _listHeader() {
    final style = TextStyle(
      fontSize: Type.base,
      fontWeight: FontWeight.w600,
      color: context.appColors.muted,
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(
        Space.pad,
        Space.gap,
        Space.pad,
        Space.gap,
      ),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.appColors.line)),
      ),
      child: Row(
        children: [
          const SizedBox(width: _filesListIconColumn),
          const SizedBox(width: Space.gap),
          Expanded(child: Text('Nome', style: style)),
          SizedBox(
            width: _filesListModifiedColumn,
            child: Text('Modificado', textAlign: TextAlign.right, style: style),
          ),
        ],
      ),
    );
  }

  VoidCallback _entryTap(_FileEntry entry) {
    if (entry.isDirectory) return () => _openFolder(entry.path);
    if (_isMarkdown(entry.name)) return () => _openMarkdown(entry);
    if (_isImageFile(entry.name)) return () => _openImage(entry);
    if (isVideoFile(entry.name)) return () => _openVideo(entry);
    if (codeLanguageForFile(entry.name) != null) {
      return () => _openCode(entry);
    }
    return () => _showDetails(entry);
  }

  VoidCallback? _entryDoubleTap(_FileEntry entry) {
    if (entry.isDirectory ||
        _isMarkdown(entry.name) ||
        _isImageFile(entry.name) ||
        isVideoFile(entry.name) ||
        codeLanguageForFile(entry.name) != null) {
      return () => _showDetails(entry);
    }
    return null;
  }

  List<_FileEntry> get _visibleEntries => _filesSettings.showHidden
      ? _entries
      : [
          for (final entry in _entries)
            if (!entry.name.startsWith('.')) entry,
        ];

  @override
  void dispose() {
    _gridScroll.dispose();
    super.dispose();
  }
}

class _FileEntry {
  const _FileEntry({
    required this.path,
    required this.name,
    required this.isDirectory,
    this.modified,
  });

  final String path;
  final String name;
  final bool isDirectory;
  final DateTime? modified;
}

class _Volume {
  const _Volume({required this.label, required this.path, required this.icon});

  final String label;
  final String path;
  final IconData icon;
}

class _BreadcrumbSegment {
  const _BreadcrumbSegment(this.label, this.path);

  final String label;
  final String path;
}

class _Breadcrumb extends StatelessWidget {
  const _Breadcrumb({
    required this.label,
    required this.path,
    required this.current,
    required this.onTap,
    this.icon,
  });

  final String label;
  final String path;
  final bool current;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: path,
      waitDuration: const Duration(milliseconds: 500),
      child: SizedBox(
        height: 40,
        child: InkWell(
          onTap: onTap,
          mouseCursor: SystemMouseCursors.click,
          borderRadius: BorderRadius.circular(Corner.radius),
          hoverColor: context.appColors.hover,
          child: Padding(
            padding: const EdgeInsets.all(Space.gap),
            child: Center(
              child: icon == null
                  ? Text(
                      label,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: Type.base,
                        height: 1.5,
                        fontFamily: Palette.mono,
                        fontWeight: current ? FontWeight.w600 : FontWeight.w500,
                        color: current
                            ? context.appColors.text
                            : context.appColors.muted,
                      ),
                    )
                  : Icon(
                      icon,
                      size: 20,
                      semanticLabel: label,
                      color: current
                          ? context.appColors.text
                          : context.appColors.muted,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SidebarRow extends StatefulWidget {
  const _SidebarRow({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_SidebarRow> createState() => _SidebarRowState();
}

class _SidebarRowState extends State<_SidebarRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: InkWell(
        onTap: widget.onTap,
        onHover: (value) => setState(() => _hover = value),
        mouseCursor: SystemMouseCursors.click,
        hoverColor: Colors.transparent,
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: Space.gap,
          ),
          color: widget.selected
              ? context.appColors.selection
              : _hover
              ? context.appColors.hover
              : Colors.transparent,
          child: Row(
            children: [
              Icon(
                widget.icon,
                size: 20,
                color: widget.selected
                    ? context.appColors.accent
                    : context.appColors.muted,
              ),
              const SizedBox(width: Space.gap),
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: Type.base,
                    fontWeight: widget.selected
                        ? FontWeight.w600
                        : FontWeight.w500,
                    color: context.appColors.text,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _CreateKind { folder, file, link }

class _CreateRequest {
  const _CreateRequest({required this.kind, required this.name, this.target});

  final _CreateKind kind;
  final String name;
  final String? target;
}

class _CreateEntryDialog extends StatefulWidget {
  const _CreateEntryDialog();

  @override
  State<_CreateEntryDialog> createState() => _CreateEntryDialogState();
}

class _CreateEntryDialogState extends State<_CreateEntryDialog> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _target = TextEditingController();
  final FocusNode _targetFocus = FocusNode();
  _CreateKind _kind = _CreateKind.folder;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _target.dispose();
    _targetFocus.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Informe um nome.');
      return;
    }
    if (name == '.' ||
        name == '..' ||
        name.contains('/') ||
        name.contains('\\')) {
      setState(() => _error = 'O nome não pode conter separadores de caminho.');
      return;
    }
    final target = _target.text.trim();
    if (_kind == _CreateKind.link && target.isEmpty) {
      setState(() => _error = 'Informe o endereço do arquivo original.');
      return;
    }
    Navigator.of(context).pop(
      _CreateRequest(
        kind: _kind,
        name: name,
        target: _kind == _CreateKind.link ? target : null,
      ),
    );
  }

  Widget _kindOptions() {
    const options = <(_CreateKind, String)>[
      (_CreateKind.folder, 'Diretório'),
      (_CreateKind.file, 'Arquivo'),
      (_CreateKind.link, 'Símbolo'),
    ];

    return Container(
      decoration: BoxDecoration(
        color: context.appColors.panel,
        borderRadius: BorderRadius.circular(Corner.radius),
        border: Border.all(color: context.appColors.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var index = 0; index < options.length; index++) ...[
            _CreateKindRow(
              label: options[index].$2,
              selected: _kind == options[index].$1,
              onTap: () => setState(() => _kind = options[index].$1),
            ),
            if (index < options.length - 1)
              Divider(height: 1, thickness: 1, color: context.appColors.line),
          ],
        ],
      ),
    );
  }

  InputDecoration _input(String hint) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(Corner.radius),
      borderSide: BorderSide(color: context.appColors.line),
    );
    return InputDecoration(
      isDense: true,
      filled: true,
      fillColor: context.appColors.panel,
      hintText: hint,
      hintStyle: TextStyle(
        fontSize: Type.base,
        fontFamily: Palette.mono,
        color: context.appColors.muted.withValues(alpha: 0.45),
      ),
      contentPadding: const EdgeInsets.all(Space.pad),
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: BorderSide(color: context.appColors.accent),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = switch (_kind) {
      _CreateKind.folder => 'Novo Diretório',
      _CreateKind.file => 'Novo Arquivo',
      _CreateKind.link => 'Novo Símbolo',
    };
    final hint = switch (_kind) {
      _CreateKind.folder => 'novo-diretorio',
      _CreateKind.file => 'novo-arquivo.txt',
      _CreateKind.link => 'novo-simbolo',
    };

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
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 640),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: context.appColors.bg,
              padding: const EdgeInsets.all(Space.pad),
              child: Text(
                title,
                style: TextStyle(
                  fontSize: Type.base,
                  fontWeight: FontWeight.w600,
                  color: context.appColors.text,
                ),
              ),
            ),
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(Space.pad),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const _DetailLabel('Tipo'),
                    const SizedBox(height: Space.gap),
                    _kindOptions(),
                    const SizedBox(height: Space.pad),
                    const _DetailLabel('Nome'),
                    const SizedBox(height: Space.gap),
                    TextField(
                      controller: _name,
                      autofocus: true,
                      textInputAction: _kind == _CreateKind.link
                          ? TextInputAction.next
                          : TextInputAction.done,
                      onSubmitted: (_) {
                        if (_kind == _CreateKind.link) {
                          _targetFocus.requestFocus();
                        } else {
                          _submit();
                        }
                      },
                      style: TextStyle(
                        fontSize: Type.base,
                        fontFamily: Palette.mono,
                        color: context.appColors.text,
                      ),
                      decoration: _input(hint),
                    ),
                    if (_kind == _CreateKind.link) ...[
                      const SizedBox(height: Space.pad),
                      const _DetailLabel('Destino'),
                      const SizedBox(height: Space.gap),
                      TextField(
                        controller: _target,
                        focusNode: _targetFocus,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _submit(),
                        style: TextStyle(
                          fontSize: Type.base,
                          fontFamily: Palette.mono,
                          color: context.appColors.text,
                        ),
                        decoration: _input('/caminho/do/arquivo'),
                      ),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: Space.pad),
                      Text(
                        _error!,
                        style: TextStyle(
                          fontSize: Type.base,
                          color: context.appColors.danger,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            Container(
              color: context.appColors.panel,
              padding: const EdgeInsets.all(Space.pad),
              child: Row(
                children: [
                  Expanded(
                    child: _FilesDialogButton(
                      label: 'CANCELAR',
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: Space.gap),
                  Expanded(
                    child: _FilesDialogButton(label: 'CRIAR', onTap: _submit),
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

class _CreateKindRow extends StatelessWidget {
  const _CreateKindRow({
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
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(
          horizontal: Space.pad,
          vertical: Space.gap,
        ),
        color: selected ? context.appColors.selection : Colors.transparent,
        child: Row(
          children: [
            _CreateRadioDot(selected: selected),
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

class _CreateRadioDot extends StatelessWidget {
  const _CreateRadioDot({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? context.appColors.accent : context.appColors.line,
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
    );
  }
}

String _quoteShellPath(String value) => "'${value.replaceAll("'", "'\\''")}'";

class _FavoriteRequest {
  const _FavoriteRequest({
    required this.name,
    required this.path,
    required this.enabled,
  });

  final String name;
  final String path;
  final bool enabled;
}

class _FavoriteDialog extends StatefulWidget {
  const _FavoriteDialog({
    required this.currentPath,
    required this.initialName,
    required this.initialPath,
    required this.initialEnabled,
    required this.remote,
  });

  final String currentPath;
  final String initialName;
  final String initialPath;
  final bool initialEnabled;
  final bool remote;

  @override
  State<_FavoriteDialog> createState() => _FavoriteDialogState();
}

class _FavoriteDialogState extends State<_FavoriteDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.initialName,
  );
  late final TextEditingController _path = TextEditingController(
    text: widget.initialPath,
  );
  late bool _enabled = widget.initialEnabled;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _path.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Informe um nome.');
      return;
    }
    final path = _path.text.trim();
    if (path.isEmpty) {
      setState(() => _error = 'Informe o caminho.');
      return;
    }
    final absolute = widget.remote ? path.startsWith('/') : p.isAbsolute(path);
    if (!absolute) {
      setState(() => _error = 'Use um caminho absoluto.');
      return;
    }

    Navigator.of(
      context,
    ).pop(_FavoriteRequest(name: name, path: path, enabled: _enabled));
  }

  InputDecoration _input(String hint) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(Corner.radius),
      borderSide: BorderSide(color: context.appColors.line),
    );
    return InputDecoration(
      isDense: true,
      filled: true,
      fillColor: context.appColors.panel,
      hintText: hint,
      hintStyle: TextStyle(
        fontSize: Type.base,
        fontFamily: Palette.mono,
        color: context.appColors.muted.withValues(alpha: 0.45),
      ),
      contentPadding: const EdgeInsets.all(Space.pad),
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: BorderSide(color: context.appColors.accent),
      ),
    );
  }

  Widget _toggle() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: () => setState(() => _enabled = !_enabled),
          borderRadius: BorderRadius.circular(Corner.radius),
          hoverColor: context.appColors.hover,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                SizedBox(
                  width: 24,
                  height: 24,
                  child: Checkbox(
                    value: _enabled,
                    onChanged: (value) =>
                        setState(() => _enabled = value ?? false),
                    activeColor: context.appColors.accent,
                    checkColor: context.appColors.bg,
                    side: BorderSide(color: context.appColors.line, width: 2),
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                const SizedBox(width: Space.gap),
                Expanded(
                  child: Text(
                    'Pasta atual como favorita',
                    style: TextStyle(
                      fontSize: Type.base,
                      color: context.appColors.text,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 32, top: 4),
          child: Text(
            _enabled
                ? 'A pasta atual será adicionada ou atualizada.'
                : 'A pasta atual será removida dos favoritos.',
            style: TextStyle(
              fontSize: Type.base,
              height: 1.4,
              color: context.appColors.muted,
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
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
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: context.appColors.bg,
              padding: const EdgeInsets.all(Space.pad),
              child: Text(
                'Favorito',
                style: TextStyle(
                  fontSize: Type.base,
                  fontWeight: FontWeight.w600,
                  color: context.appColors.text,
                ),
              ),
            ),
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(Space.pad),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const _DetailLabel('Nome'),
                    const SizedBox(height: Space.gap),
                    TextField(
                      controller: _name,
                      autofocus: true,
                      textInputAction: TextInputAction.next,
                      onSubmitted: (_) => FocusScope.of(context).nextFocus(),
                      style: TextStyle(
                        fontSize: Type.base,
                        fontFamily: Palette.mono,
                        color: context.appColors.text,
                      ),
                      decoration: _input('Home'),
                    ),
                    const SizedBox(height: Space.pad),
                    const _DetailLabel('Caminho'),
                    const SizedBox(height: Space.gap),
                    TextField(
                      controller: _path,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _submit(),
                      style: TextStyle(
                        fontSize: Type.base,
                        fontFamily: Palette.mono,
                        color: context.appColors.text,
                      ),
                      decoration: _input(widget.currentPath),
                    ),
                    const SizedBox(height: Space.pad),
                    _toggle(),
                    if (_error != null) ...[
                      const SizedBox(height: Space.pad),
                      Text(
                        _error!,
                        style: TextStyle(
                          fontSize: Type.base,
                          height: 1.4,
                          color: context.appColors.danger,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            Container(
              color: context.appColors.panel,
              padding: const EdgeInsets.all(Space.pad),
              child: Row(
                children: [
                  Expanded(
                    child: _FilesDialogButton(
                      label: 'CANCELAR',
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: Space.gap),
                  Expanded(
                    child: _FilesDialogButton(label: 'SALVAR', onTap: _submit),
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

class _DisplaySettingsDialog extends StatefulWidget {
  const _DisplaySettingsDialog({required this.initial});

  final FilesSettings initial;

  @override
  State<_DisplaySettingsDialog> createState() => _DisplaySettingsDialogState();
}

class _DisplaySettingsDialogState extends State<_DisplaySettingsDialog> {
  late bool _showHidden = widget.initial.showHidden;
  late FilesLayout _layout = widget.initial.layout;

  void _submit() {
    Navigator.of(
      context,
    ).pop(FilesSettings(showHidden: _showHidden, layout: _layout));
  }

  Widget _hiddenToggle() {
    return InkWell(
      onTap: () => setState(() => _showHidden = !_showHidden),
      borderRadius: BorderRadius.circular(Corner.radius),
      hoverColor: context.appColors.hover,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: Checkbox(
                value: _showHidden,
                onChanged: (value) =>
                    setState(() => _showHidden = value ?? false),
                activeColor: context.appColors.accent,
                checkColor: context.appColors.bg,
                side: BorderSide(color: context.appColors.line, width: 2),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
            ),
            const SizedBox(width: Space.gap),
            Expanded(
              child: Text(
                'Mostrar arquivos ocultos',
                style: TextStyle(
                  fontSize: Type.base,
                  color: context.appColors.text,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _layoutOptions() {
    return Container(
      decoration: BoxDecoration(
        color: context.appColors.panel,
        borderRadius: BorderRadius.circular(Corner.radius),
        border: Border.all(color: context.appColors.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          _CreateKindRow(
            label: 'Grade',
            selected: _layout == FilesLayout.inline,
            onTap: () => setState(() => _layout = FilesLayout.inline),
          ),
          Divider(height: 1, thickness: 1, color: context.appColors.line),
          _CreateKindRow(
            label: 'Lista',
            selected: _layout == FilesLayout.list,
            onTap: () => setState(() => _layout = FilesLayout.list),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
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
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 640),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: context.appColors.bg,
              padding: const EdgeInsets.all(Space.pad),
              child: Text(
                'Exibição',
                style: TextStyle(
                  fontSize: Type.base,
                  fontWeight: FontWeight.w600,
                  color: context.appColors.text,
                ),
              ),
            ),
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(Space.pad),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const _DetailLabel('Arquivos'),
                    const SizedBox(height: Space.gap),
                    _hiddenToggle(),
                    const SizedBox(height: Space.pad),
                    const _DetailLabel('Visualização'),
                    const SizedBox(height: Space.gap),
                    _layoutOptions(),
                    const SizedBox(height: Space.gap),
                    Text(
                      switch (_layout) {
                        FilesLayout.list =>
                          'Tabela com ícone, nome e data de modificação.',
                        FilesLayout.inline =>
                          'Ícone ao lado do nome, em uma única linha.',
                      },
                      style: TextStyle(
                        fontSize: Type.base,
                        height: 1.4,
                        color: context.appColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            Container(
              color: context.appColors.panel,
              padding: const EdgeInsets.all(Space.pad),
              child: Row(
                children: [
                  Expanded(
                    child: _FilesDialogButton(
                      label: 'CANCELAR',
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: Space.gap),
                  Expanded(
                    child: _FilesDialogButton(label: 'SALVAR', onTap: _submit),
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

const double _filesListIconColumn = 24;
const double _filesListModifiedColumn = 176;

const List<String> _imageExtensions = [
  '.png',
  '.jpg',
  '.jpeg',
  '.gif',
  '.webp',
  '.bmp',
];

bool _isImageFile(String name) {
  final lower = name.toLowerCase();
  return _imageExtensions.any((extension) => lower.endsWith(extension));
}

IconData _entryIcon(_FileEntry entry) {
  if (entry.isDirectory) return Icons.folder;
  if (_isImageFile(entry.name)) return Icons.image_outlined;
  if (isVideoFile(entry.name)) return Icons.movie_outlined;
  return Icons.insert_drive_file_outlined;
}

String _formatModified(DateTime? value) {
  if (value == null) return '—';
  final local = value.toLocal();
  String two(int number) => number.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

class _FileContextMenu extends StatelessWidget {
  const _FileContextMenu({required this.onAction});

  final ValueChanged<String> onAction;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.appColors.surface,
      elevation: 16,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corner.radius),
        side: BorderSide(color: context.appColors.line),
      ),
      child: Container(
        width: 220,
        padding: const EdgeInsets.symmetric(vertical: Space.gap),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _FileMenuAction(
              icon: Icons.content_copy_rounded,
              label: 'COPIAR',
              onTap: () => onAction('copy'),
            ),
            _FileMenuAction(
              icon: Icons.drive_file_move_rounded,
              label: 'MOVER',
              onTap: () => onAction('move'),
            ),
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            _FileMenuAction(
              icon: Icons.info_outline_rounded,
              label: 'PROPRIEDADES',
              onTap: () => onAction('details'),
            ),
          ],
        ),
      ),
    );
  }
}

class _FileMenuAction extends StatelessWidget {
  const _FileMenuAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      mouseCursor: SystemMouseCursors.click,
      hoverColor: context.appColors.hover,
      child: SizedBox(
        height: 44,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.pad),
          child: Row(
            children: [
              Icon(icon, size: IconSize.base, color: context.appColors.muted),
              const SizedBox(width: Space.gap),
              Text(
                label,
                style: TextStyle(
                  fontSize: Type.base,
                  color: context.appColors.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FileListRow extends StatelessWidget {
  const _FileListRow({
    required this.entry,
    required this.onTap,
    this.onDoubleTap,
    this.onSecondaryTap,
  });

  final _FileEntry entry;
  final VoidCallback onTap;
  final VoidCallback? onDoubleTap;
  final ValueChanged<Offset>? onSecondaryTap;

  @override
  Widget build(BuildContext context) {
    final directory = entry.isDirectory;
    return InkWell(
      onTap: onTap,
      onDoubleTap: onDoubleTap,
      onSecondaryTapUp: onSecondaryTap == null
          ? null
          : (details) => onSecondaryTap!(details.globalPosition),
      mouseCursor: SystemMouseCursors.click,
      hoverColor: context.appColors.hover,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: Space.pad, vertical: 4),
        child: Row(
          children: [
            SizedBox(
              width: _filesListIconColumn,
              child: Icon(
                _entryIcon(entry),
                size: IconSize.base,
                color: directory
                    ? context.appColors.accent
                    : context.appColors.muted,
              ),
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
                  color: directory
                      ? context.appColors.text
                      : context.appColors.muted,
                ),
              ),
            ),
            SizedBox(
              width: _filesListModifiedColumn,
              child: Text(
                _formatModified(entry.modified),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: Type.base,
                  fontFamily: Palette.mono,
                  color: context.appColors.muted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FileTile extends StatelessWidget {
  const _FileTile({
    required this.entry,
    required this.onTap,
    this.onDoubleTap,
    this.onSecondaryTap,
  });

  final _FileEntry entry;
  final VoidCallback onTap;
  final VoidCallback? onDoubleTap;
  final ValueChanged<Offset>? onSecondaryTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      onDoubleTap: onDoubleTap,
      onSecondaryTapUp: onSecondaryTap == null
          ? null
          : (details) => onSecondaryTap!(details.globalPosition),
      mouseCursor: SystemMouseCursors.click,
      borderRadius: BorderRadius.circular(Corner.radius),
      hoverColor: context.appColors.hover,
      child: SizedBox(
        width: double.infinity,
        height: IconSize.base + Space.gap * 2,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.gap),
          child: Row(
            children: [
              Icon(
                _entryIcon(entry),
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
        ),
      ),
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

class _FilesGroupedActionButton extends StatelessWidget {
  const _FilesGroupedActionButton({
    this.icon,
    this.iconBuilder,
    required this.tooltip,
    required this.onTap,
  }) : assert(icon != null || iconBuilder != null);

  final IconData? icon;
  final Widget Function(Color color)? iconBuilder;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final color = enabled
        ? context.appColors.text
        : context.appColors.muted.withValues(alpha: 0.35);
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        mouseCursor: enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        hoverColor: context.appColors.hover,
        child: SizedBox(
          height: 48,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.pad),
            child: iconBuilder != null
                ? iconBuilder!(color)
                : Icon(
                    icon,
                    size: IconSize.base,
                    semanticLabel: tooltip,
                    color: color,
                  ),
          ),
        ),
      ),
    );
  }
}

const List<int> _permissionBits = [
  0x100,
  0x80,
  0x40,
  0x20,
  0x10,
  0x08,
  0x04,
  0x02,
  0x01,
];

String _permissionString(int mode) {
  const chars = ['r', 'w', 'x', 'r', 'w', 'x', 'r', 'w', 'x'];
  final buffer = StringBuffer();
  for (var i = 0; i < _permissionBits.length; i++) {
    buffer.write((mode & _permissionBits[i]) != 0 ? chars[i] : '-');
  }
  return buffer.toString();
}

String _octalMode(int mode) => (mode & 0xFFF).toRadixString(8).padLeft(3, '0');

String _formatSize(int size) {
  if (size < 1024) return '$size B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var value = size / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(value >= 10 ? 0 : 1)} ${units[unit]}';
}

String _twoDigits(int value) => value.toString().padLeft(2, '0');

String _formatDate(DateTime value) {
  final date = value.toLocal();
  return '${date.year}-${_twoDigits(date.month)}-${_twoDigits(date.day)} '
      '${_twoDigits(date.hour)}:${_twoDigits(date.minute)}';
}

class _FileDetailsDialog extends StatefulWidget {
  const _FileDetailsDialog({
    required this.entry,
    required this.controller,
    required this.remote,
  });

  final _FileEntry entry;
  final TerminalController controller;
  final bool remote;

  @override
  State<_FileDetailsDialog> createState() => _FileDetailsDialogState();
}

class _FileDetailsDialogState extends State<_FileDetailsDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.entry.name,
  );
  late List<bool> _permissions;
  _FileMetadata? _metadata;
  bool _loadingMetadata = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _readMetadata();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _readMetadata() {
    if (widget.remote) {
      _loadingMetadata = true;
      unawaited(_readRemoteMetadata());
      return;
    }
    try {
      final stat = FileStat.statSync(widget.entry.path);
      _metadata = _FileMetadata(
        size: stat.size,
        modified: stat.modified,
        mode: stat.mode,
      );
      _setPermissionsFromMode(stat.mode);
    } catch (_) {
      _metadata = null;
      _permissions = List<bool>.filled(9, false);
      _error = 'Não foi possível ler os metadados.';
    }
  }

  Future<void> _readRemoteMetadata() async {
    final info = await widget.controller.statShellPath(widget.entry.path);
    if (!mounted) return;
    if (info == null) {
      setState(() {
        _loadingMetadata = false;
        _metadata = null;
        _permissions = List<bool>.filled(9, false);
        _error = 'Não foi possível ler os metadados remotos.';
      });
      return;
    }
    setState(() {
      _loadingMetadata = false;
      _metadata = _FileMetadata(
        size: info.size,
        modified: info.modified,
        mode: info.mode,
      );
      _setPermissionsFromMode(info.mode);
      _error = null;
    });
  }

  void _setPermissionsFromMode(int mode) {
    _permissions = [for (final bit in _permissionBits) (mode & bit) != 0];
  }

  int get _selectedPermissions {
    var mode = 0;
    for (var i = 0; i < _permissionBits.length; i++) {
      if (_permissions[i]) mode |= _permissionBits[i];
    }
    return mode;
  }

  int get _fullMode {
    final special = (_metadata?.mode ?? 0) & 0xE00;
    return special | _selectedPermissions;
  }

  String get _sizeLabel {
    final metadata = _metadata;
    if (metadata == null) return '—';
    if (widget.entry.isDirectory) return '—';
    return _formatSize(metadata.size);
  }

  String get _modifiedLabel {
    final metadata = _metadata;
    return metadata == null ? '—' : _formatDate(metadata.modified);
  }

  String get _permissionLabel {
    final metadata = _metadata;
    if (metadata == null || Platform.isWindows) return '—';
    return '${_permissionString(metadata.mode)} · ${_octalMode(metadata.mode)}';
  }

  void _fail(String message) {
    setState(() {
      _saving = false;
      _error = message;
    });
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) return _fail('Informe um nome.');
    if (name == '.' ||
        name == '..' ||
        name.contains('/') ||
        name.contains('\\')) {
      return _fail('Nome inválido.');
    }

    final newPath = p.join(p.dirname(widget.entry.path), name);
    final renamed = name != widget.entry.name;
    if (renamed) {
      final exists = widget.remote
          ? await widget.controller.shellPathExists(newPath)
          : await FileSystemEntity.type(newPath) !=
                FileSystemEntityType.notFound;
      if (exists) {
        return _fail('Já existe um item com esse nome.');
      }
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      if (widget.remote) {
        if (_metadata != null &&
            !await widget.controller.chmodShellPath(
              widget.entry.path,
              _fullMode,
            )) {
          throw Exception('chmod falhou');
        }
        if (renamed &&
            !await widget.controller.renameShellPath(
              widget.entry.path,
              newPath,
            )) {
          throw Exception('mv falhou');
        }
      } else {
        if (!Platform.isWindows && _metadata != null) {
          final result = await Process.run('chmod', [
            _octalMode(_fullMode),
            widget.entry.path,
          ]);
          if (result.exitCode != 0) {
            final message = result.stderr.toString().trim();
            throw Exception(message.isEmpty ? 'chmod falhou' : message);
          }
        }

        if (renamed) {
          if (widget.entry.isDirectory) {
            await Directory(widget.entry.path).rename(newPath);
          } else {
            await File(widget.entry.path).rename(newPath);
          }
        }
      }

      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Não foi possível salvar: $error';
      });
    }
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: context.appColors.scrim,
      builder: (_) => _DeleteFileDialog(entry: widget.entry),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      if (widget.remote) {
        if (!await widget.controller.deleteShellPath(
          widget.entry.path,
          isDirectory: widget.entry.isDirectory,
        )) {
          throw Exception('rm falhou');
        }
      } else if (widget.entry.isDirectory) {
        await Directory(widget.entry.path).delete();
      } else {
        await File(widget.entry.path).delete();
      }
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = widget.entry.isDirectory
            ? 'Não foi possível excluir. A pasta pode não estar vazia.'
            : 'Não foi possível excluir o arquivo.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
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
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 720),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Material(
              color: context.appColors.bg,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  Space.pad,
                  Space.gap,
                  Space.gap,
                  Space.gap,
                ),
                child: Row(
                  children: [
                    Text(
                      'Propriedades',
                      style: TextStyle(
                        fontSize: Type.base,
                        fontWeight: FontWeight.w600,
                        color: context.appColors.text,
                      ),
                    ),
                    const Spacer(),
                    _FilesIconButton(
                      icon: Icons.close_rounded,
                      tooltip: 'Fechar',
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
            ),
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(Space.pad),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const _DetailLabel('Nome'),
                    const SizedBox(height: Space.gap),
                    TextField(
                      controller: _name,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _save(),
                      style: TextStyle(
                        fontSize: Type.base,
                        fontFamily: Palette.mono,
                        color: context.appColors.text,
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        filled: true,
                        fillColor: context.appColors.panel,
                        contentPadding: const EdgeInsets.all(Space.pad),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(Corner.radius),
                          borderSide: BorderSide(color: context.appColors.line),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(Corner.radius),
                          borderSide: BorderSide(color: context.appColors.line),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(Corner.radius),
                          borderSide: BorderSide(
                            color: context.appColors.accent,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: Space.pad),
                    const _DetailLabel('Metadados'),
                    const SizedBox(height: Space.gap),
                    _metadataCard(context),
                    const SizedBox(height: Space.pad),
                    const _DetailLabel('Permissões'),
                    const SizedBox(height: Space.gap),
                    _permissionsCard(context),
                    if (_error != null) ...[
                      const SizedBox(height: Space.pad),
                      Text(
                        _error!,
                        style: TextStyle(
                          fontSize: Type.base,
                          height: 1.4,
                          color: context.appColors.danger,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            Container(
              color: context.appColors.panel,
              padding: const EdgeInsets.all(Space.pad),
              child: Row(
                children: [
                  Expanded(
                    child: _FilesDialogButton(
                      label: 'EXCLUIR',
                      onTap: _saving ? null : _delete,
                    ),
                  ),
                  const SizedBox(width: Space.gap),
                  Expanded(
                    child: _FilesDialogButton(
                      label: _loadingMetadata
                          ? 'CARREGANDO'
                          : _saving
                          ? 'SALVANDO'
                          : 'SALVAR',
                      onTap: _saving || _loadingMetadata ? null : _save,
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

  Widget _metadataCard(BuildContext context) {
    return _MetadataTable(
      rows: [
        if (!widget.entry.isDirectory) ('Tamanho', _sizeLabel),
        ('Modificado', _modifiedLabel),
        ('Permissões', _permissionLabel),
      ],
    );
  }

  Widget _permissionsCard(BuildContext context) {
    if (Platform.isWindows) {
      return Container(
        padding: const EdgeInsets.all(Space.pad),
        decoration: BoxDecoration(
          color: context.appColors.panel,
          borderRadius: BorderRadius.circular(Corner.radius),
          border: Border.all(color: context.appColors.line),
        ),
        child: Text(
          'Permissões POSIX não estão disponíveis no Windows.',
          style: TextStyle(
            fontSize: Type.base,
            height: 1.4,
            color: context.appColors.muted,
          ),
        ),
      );
    }

    if (_loadingMetadata) {
      return Container(
        padding: const EdgeInsets.all(Space.pad),
        decoration: BoxDecoration(
          color: context.appColors.panel,
          borderRadius: BorderRadius.circular(Corner.radius),
          border: Border.all(color: context.appColors.line),
        ),
        child: Text(
          'Carregando permissões...',
          style: TextStyle(
            fontSize: Type.base,
            height: 1.4,
            color: context.appColors.muted,
          ),
        ),
      );
    }

    if (_metadata == null) {
      return Container(
        padding: const EdgeInsets.all(Space.pad),
        decoration: BoxDecoration(
          color: context.appColors.panel,
          borderRadius: BorderRadius.circular(Corner.radius),
          border: Border.all(color: context.appColors.line),
        ),
        child: Text(
          'Não foi possível ler as permissões deste item.',
          style: TextStyle(
            fontSize: Type.base,
            height: 1.4,
            color: context.appColors.muted,
          ),
        ),
      );
    }

    return Material(
      color: context.appColors.panel,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corner.radius),
        side: BorderSide(color: context.appColors.line),
      ),
      child: Table(
        columnWidths: const {
          0: FixedColumnWidth(96),
          1: FlexColumnWidth(),
          2: FlexColumnWidth(),
          3: FlexColumnWidth(),
        },
        border: TableBorder(
          horizontalInside: BorderSide(color: context.appColors.line),
          verticalInside: BorderSide(color: context.appColors.line),
        ),
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        children: [
          TableRow(
            children: [
              const SizedBox(height: 36),
              for (final label in ['Ler', 'Escrever', 'Executar'])
                _PermissionHeaderCell(label),
            ],
          ),
          for (var group = 0; group < 3; group++)
            TableRow(
              children: [
                _PermissionLabelCell(['Dono', 'Grupo', 'Outros'][group]),
                for (var column = 0; column < 3; column++)
                  _PermissionCell(
                    selected: _permissions[group * 3 + column],
                    onTap: _saving
                        ? null
                        : () => setState(() {
                            final index = group * 3 + column;
                            _permissions[index] = !_permissions[index];
                          }),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _DeleteFileDialog extends StatelessWidget {
  const _DeleteFileDialog({required this.entry});

  final _FileEntry entry;

  @override
  Widget build(BuildContext context) {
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
        constraints: const BoxConstraints(maxWidth: 720),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: context.appColors.bg,
              padding: const EdgeInsets.all(Space.pad),
              child: Text(
                entry.isDirectory ? 'Excluir Pasta' : 'Excluir Arquivo',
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
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Remover "${entry.name}" permanentemente?',
                    style: TextStyle(
                      fontSize: Type.base,
                      height: 1.5,
                      color: context.appColors.text,
                    ),
                  ),
                  const SizedBox(height: Space.gap),
                  Text(
                    entry.path,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: Type.base,
                      height: 1.4,
                      fontFamily: Palette.mono,
                      color: context.appColors.muted.withValues(alpha: 0.6),
                    ),
                  ),
                  if (entry.isDirectory) ...[
                    const SizedBox(height: Space.gap),
                    Text(
                      'A pasta precisa estar vazia para ser removida.',
                      style: TextStyle(
                        fontSize: Type.base,
                        height: 1.4,
                        color: context.appColors.muted,
                      ),
                    ),
                  ],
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
                    child: _FilesDialogButton(
                      label: 'CANCELAR',
                      onTap: () => Navigator.of(context).pop(false),
                    ),
                  ),
                  const SizedBox(width: Space.gap),
                  Expanded(
                    child: _FilesDialogButton(
                      label: 'EXCLUIR',
                      onTap: () => Navigator.of(context).pop(true),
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

class _PermissionHeaderCell extends StatelessWidget {
  const _PermissionHeaderCell(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 36,
      child: Center(
        child: Text(
          label,
          style: TextStyle(fontSize: Type.base, color: context.appColors.muted),
        ),
      ),
    );
  }
}

class _PermissionLabelCell extends StatelessWidget {
  const _PermissionLabelCell(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            label,
            style: TextStyle(
              fontSize: Type.base,
              color: context.appColors.text,
            ),
          ),
        ),
      ),
    );
  }
}

class _PermissionCell extends StatelessWidget {
  const _PermissionCell({required this.selected, required this.onTap});

  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      mouseCursor: onTap == null
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      hoverColor: context.appColors.hover,
      child: SizedBox(
        height: 44,
        width: double.infinity,
        child: Center(
          child: Icon(
            selected ? Icons.check_rounded : Icons.remove_rounded,
            size: 18,
            color: selected
                ? context.appColors.accent
                : context.appColors.muted,
          ),
        ),
      ),
    );
  }
}

class _DetailLabel extends StatelessWidget {
  const _DetailLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        fontSize: Type.base,
        fontWeight: FontWeight.w600,
        color: context.appColors.muted,
      ),
    );
  }
}

class _MetadataTable extends StatelessWidget {
  const _MetadataTable({required this.rows});

  final List<(String, String)> rows;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.appColors.panel,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corner.radius),
        side: BorderSide(color: context.appColors.line),
      ),
      child: Table(
        columnWidths: const {0: FixedColumnWidth(140), 1: FlexColumnWidth()},
        border: TableBorder(
          horizontalInside: BorderSide(color: context.appColors.line),
          verticalInside: BorderSide(color: context.appColors.line),
        ),
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        children: [
          for (final row in rows)
            TableRow(
              children: [
                _MetadataLabelCell(row.$1),
                _MetadataValueCell(row.$2),
              ],
            ),
        ],
      ),
    );
  }
}

class _MetadataLabelCell extends StatelessWidget {
  const _MetadataLabelCell(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Text(
        label,
        style: TextStyle(fontSize: Type.base, color: context.appColors.muted),
      ),
    );
  }
}

class _MetadataValueCell extends StatelessWidget {
  const _MetadataValueCell(this.value);

  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Text(
        value,
        style: TextStyle(
          fontSize: Type.base,
          height: 1.35,
          fontFamily: Palette.mono,
          color: context.appColors.text,
        ),
      ),
    );
  }
}

class _FilesDialogButton extends StatelessWidget {
  const _FilesDialogButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onTap,
      style:
          OutlinedButton.styleFrom(
            foregroundColor: context.appColors.text,
            disabledForegroundColor: context.appColors.muted.withValues(
              alpha: 0.35,
            ),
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

class _FileMetadata {
  const _FileMetadata({
    required this.size,
    required this.modified,
    required this.mode,
  });

  final int size;
  final DateTime modified;
  final int mode;
}
