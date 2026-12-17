import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';
import 'package:path/path.dart' as p;
import 'package:xterm3/xterm.dart' as xterm;

import 'cli.dart';
import 'clipboard_store.dart';
import 'docker_drawer.dart';
import 'font_store.dart';
import 'interface_theme.dart';
import 'files_drawer.dart';
import 'native_locale.dart';
import 'git_drawer.dart';
import 'script_drawer.dart';
import 'search_dialog.dart';
import 'script_store.dart';
import 'settings_drawer.dart';
import 'settings_store.dart';
import 'ssh_connection_store.dart';
import 'ssh_connections_drawer.dart' show connectSshWithDialogs;
import 'ssh_session.dart';
import 'svg_icon.dart';
import 'terminal_controller.dart';
import 'terminal_link.dart';
import 'terminal_themes.dart';
import 'workspace_store.dart';

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  ensureMpvLocale();
  await windowManager.ensureInitialized();
  final settingsStore = SettingsStore();
  await settingsStore.load();
  await loadImportedFonts(settingsStore.settings.terminal.importedFonts);
  final interfaceThemes = await InterfaceThemeCatalog.load();
  final workspaceStore = WorkspaceStore();
  final workspaces = await workspaceStore.load();
  runApp(
    TermupApp(
      initialDirectories: launchDirectories(arguments),
      settingsStore: settingsStore,
      interfaceThemes: interfaceThemes,
      workspaceStore: workspaceStore,
      initialWorkspaces: workspaces,
    ),
  );
}

class TermupApp extends StatelessWidget {
  const TermupApp({
    super.key,
    this.initialDirectories = const [],
    required this.settingsStore,
    required this.interfaceThemes,
    this.workspaceStore,
    this.initialWorkspaces,
  });

  final List<String> initialDirectories;
  final SettingsStore settingsStore;
  final InterfaceThemeCatalog interfaceThemes;
  final WorkspaceStore? workspaceStore;
  final WorkspaceSnapshot? initialWorkspaces;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settingsStore,
      builder: (context, _) {
        final settings = settingsStore.settings;
        final interfaceTheme = interfaceThemes.resolve(
          settings.interface.themeId,
          settings.interface.customTheme,
        );
        final colors = interfaceTheme.colors;
        final brightness = colors.bg.computeLuminance() > 0.5
            ? Brightness.light
            : Brightness.dark;

        return MaterialApp(
          title: 'Termup',
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            useMaterial3: true,
            brightness: brightness,
            scaffoldBackgroundColor: colors.bg,
            colorScheme: ColorScheme.fromSeed(
              seedColor: colors.accent,
              brightness: brightness,
              surface: colors.bg,
            ),
            extensions: [colors],
            splashFactory: NoSplash.splashFactory,
            highlightColor: Colors.transparent,
            textSelectionTheme: TextSelectionThemeData(
              cursorColor: colors.accent,
              selectionColor: colors.accent.withValues(alpha: 0.25),
              selectionHandleColor: colors.accent,
            ),
            tooltipTheme: TooltipThemeData(
              waitDuration: const Duration(milliseconds: 400),
              padding: const EdgeInsets.all(Space.gap),
              decoration: BoxDecoration(
                color: colors.hover,
                borderRadius: BorderRadius.circular(Corner.radius),
                border: Border.all(color: colors.line),
              ),
              textStyle: TextStyle(fontSize: Type.base, color: colors.text),
            ),
          ),
          home: TerminalPage(
            initialDirectories: initialDirectories,
            settingsStore: settingsStore,
            interfaceThemes: interfaceThemes,
            workspaceStore: workspaceStore,
            initialWorkspaces: initialWorkspaces,
          ),
        );
      },
    );
  }
}

class TerminalPage extends StatefulWidget {
  const TerminalPage({
    super.key,
    this.initialDirectories = const [],
    required this.settingsStore,
    required this.interfaceThemes,
    this.workspaceStore,
    this.initialWorkspaces,
  });

  final List<String> initialDirectories;
  final SettingsStore settingsStore;
  final InterfaceThemeCatalog interfaceThemes;
  final WorkspaceStore? workspaceStore;
  final WorkspaceSnapshot? initialWorkspaces;

  @override
  State<TerminalPage> createState() => _TerminalPageState();
}

class _TerminalTab {
  _TerminalTab({
    required this.controller,
    required this.directory,
    this.view = WorkspaceView.terminal,
    this.sshConnection,
    this.sshSession,
    String? sshConnectionId,
    String? sshConnectionName,
  }) : lastObservedDirectory = controller.currentDirectory,
       sshConnectionId = sshConnectionId ?? sshConnection?.id,
       sshConnectionName = sshConnectionName ?? sshConnection?.name;

  final TerminalController controller;
  String directory;
  String lastObservedDirectory;
  WorkspaceView view;
  SshConnection? sshConnection;
  String? sshConnectionId;
  String? sshConnectionName;
  SshSession? sshSession;

  _DrawerKind? toolDrawer;
  bool toolDrawerOpen = false;
  bool gitOverlayOpen = false;
  String gitOverlayPath = '';
  bool dockerOverlayOpen = false;
  String dockerOverlayPath = '';
}

enum _DrawerKind { scripts, options }

class _TerminalPageState extends State<TerminalPage> {
  final FocusNode _terminalFocus = FocusNode(debugLabel: 'terminal');
  final FocusNode _explorerFocus = FocusNode(debugLabel: 'explorer');
  final xterm.TerminalController _viewController = xterm.TerminalController();
  final FocusNode _drawerFocus = FocusNode(debugLabel: 'scripts-drawer');
  final FocusNode _gitOverlayFocus = FocusNode(debugLabel: 'git-overlay');
  final FocusNode _dockerOverlayFocus = FocusNode(debugLabel: 'docker-overlay');
  final ScriptStore _store = ScriptStore();
  final ClipboardStore _clipboard = ClipboardStore();
  final SshConnectionStore _sshConnections = SshConnectionStore();
  final List<_TerminalTab> _tabs = [];

  int _activeTab = 0;
  String? _lastWindowTitle;
  String _searchPattern = '';
  Color _searchColor = defaultSearchColor;
  final List<xterm.TerminalHighlight> _searchHighlights = [];
  TerminalLinkSpan? _hoveredTerminalLink;
  TerminalController? _hoveredTerminalLinkController;
  xterm.TerminalUnderline? _hoveredTerminalLinkUnderline;
  final Map<TerminalController, VoidCallback> _bufferListeners = {};
  Timer? _searchDebounce;

  bool get _isApple => defaultTargetPlatform == TargetPlatform.macOS;

  SettingsStore get _settingsStore => widget.settingsStore;
  TermupSettings get _settings => widget.settingsStore.settings;
  TerminalSettings get _terminalSettings => _settings.terminal;

  _TerminalTab get _activeWorkspace => _tabs[_activeTab];
  TerminalController get _controller => _activeWorkspace.controller;

  @override
  void initState() {
    super.initState();
    widget.settingsStore.addListener(_onSettingsChanged);
    unawaited(_store.load());
    unawaited(_sshConnections.load());

    final snapshot = widget.initialWorkspaces;
    if (snapshot != null && snapshot.tabs.isNotEmpty) {
      for (final state in snapshot.tabs) {
        final isSsh = state.sshConnectionId != null;
        final directory = isSsh
            ? (state.directory.trim().isEmpty ? '/' : state.directory)
            : _validDirectory(state.directory);
        final tab = _createTab(
          directory: directory,
          view: state.view,
          sshConnectionId: state.sshConnectionId,
          sshConnectionName: state.sshConnectionName,
        );
        _tabs.add(tab);
        if (!isSsh) unawaited(tab.controller.start());
      }
      _activeTab = snapshot.active.clamp(0, _tabs.length - 1);
    }
    if (widget.initialDirectories.isNotEmpty) {
      final firstNew = _tabs.length;
      for (final directory in widget.initialDirectories) {
        final tab = _createTab(directory: _validDirectory(directory));
        _tabs.add(tab);
        unawaited(tab.controller.start());
      }
      _activeTab = firstNew;
    }
    if (_tabs.isEmpty) {
      final tab = _createTab(directory: defaultHomeDirectory());
      _tabs.add(tab);
      unawaited(tab.controller.start());
    }
    _persistWorkspaces();
    _syncWindowTitle();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusActiveSurface();
    });
  }

  String _validDirectory(String path) {
    if (path.isNotEmpty && Directory(path).existsSync()) return path;
    return defaultHomeDirectory();
  }

  _TerminalTab _createTab({
    required String directory,
    WorkspaceView view = WorkspaceView.terminal,
    SshConnection? sshConnection,
    SshSession? sshSession,
    String? sshConnectionId,
    String? sshConnectionName,
  }) {
    final controller = TerminalController(
      initialDirectory: directory,
      shell: _terminalSettings.shell,
      sshSession: sshSession,
    );
    controller.addListener(_onShellChanged);
    _listenToBuffer(controller);
    return _TerminalTab(
      controller: controller,
      directory: directory,
      view: view,
      sshConnection: sshConnection,
      sshSession: sshSession,
      sshConnectionId: sshConnectionId,
      sshConnectionName: sshConnectionName,
    );
  }

  void _watchSshSession(_TerminalTab tab, SshSession session) {
    void disconnected() {
      if (!mounted || !_tabs.contains(tab) || tab.sshSession != session) return;
      setState(() {
        tab.sshSession = null;
        tab.toolDrawerOpen = false;
        tab.gitOverlayOpen = false;
        tab.dockerOverlayOpen = false;
      });
    }

    unawaited(
      session.done.then(
        (_) => disconnected(),
        onError: (Object _) => disconnected(),
      ),
    );
  }

  Future<void> _openSshWorkspace(
    SshConnection connection,
    SshSession session,
    String directory,
  ) async {
    if (!mounted) {
      await session.close();
      return;
    }
    final tab = _createTab(
      directory: directory,
      sshConnection: connection,
      sshSession: session,
    );
    _clearTerminalLinkHover();
    setState(() {
      _tabs.add(tab);
      _activeTab = _tabs.length - 1;
    });
    _watchSshSession(tab, session);
    unawaited(tab.controller.start());
    _persistWorkspaces();
    _syncWindowTitle();
    _applySearchHighlights();
    _focusActiveSurface();
  }

  Future<void> _reconnectSshTab(_TerminalTab tab) async {
    if (!mounted || tab.sshConnectionId == null) return;
    try {
      if (!_sshConnections.isLoaded) {
        await _sshConnections.load();
      }
      if (!mounted) return;
      SshConnection? connection;
      for (final item in _sshConnections.connections) {
        if (item.id == tab.sshConnectionId) {
          connection = item;
          break;
        }
      }
      if (connection == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Conexão SSH não encontrada nas configurações.'),
          ),
        );
        return;
      }
      final session = await connectSshWithDialogs(context, connection);
      if (!mounted || !_tabs.contains(tab)) {
        await session.close();
        return;
      }
      setState(() {
        tab.sshConnection = connection;
        tab.sshConnectionName = connection!.name;
        tab.sshSession = session;
      });
      _watchSshSession(tab, session);
      unawaited(
        tab.controller.attachSshSession(session, directory: tab.directory),
      );
    } on SshConnectionException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.message)));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Não foi possível reconectar a sessão SSH.'),
        ),
      );
    }
  }

  void _persistWorkspaces() {
    final store = widget.workspaceStore;
    if (store == null) return;
    unawaited(
      store.save([
        for (final tab in _tabs)
          WorkspaceTabState(
            directory: tab.directory,
            view: tab.view,
            sshConnectionId: tab.sshConnectionId,
            sshConnectionName: tab.sshConnectionName,
          ),
      ], _activeTab),
    );
  }

  void _onShellChanged() {
    if (!mounted) return;
    var changed = false;
    for (final tab in _tabs) {
      final cwd = tab.controller.currentDirectory;
      if (cwd.isEmpty) continue;
      if (cwd == tab.lastObservedDirectory) continue;
      tab.lastObservedDirectory = cwd;
      if (tab.directory != cwd) {
        tab.directory = cwd;
        changed = true;
      }
    }
    setState(() {});
    if (changed) _persistWorkspaces();
    _syncWindowTitle();
  }

  void _onSettingsChanged() {
    for (final tab in _tabs) {
      tab.controller.setShell(_terminalSettings.shell);
    }
    if (mounted) setState(() {});
  }

  /// Shows the active workspace path in the OS window title bar.
  void _syncWindowTitle() {
    final title = _activeWorkspace.directory;
    if (title.isEmpty || title == _lastWindowTitle) return;
    _lastWindowTitle = title;
    unawaited(windowManager.setTitle(title).catchError((Object _) {}));
  }

  @override
  void dispose() {
    widget.settingsStore.removeListener(_onSettingsChanged);
    _searchDebounce?.cancel();
    for (final entry in _bufferListeners.entries) {
      entry.key.terminal.removeListener(entry.value);
    }
    _bufferListeners.clear();
    for (final tab in _tabs) {
      tab.controller.removeListener(_onShellChanged);
      tab.controller.dispose();
      unawaited(tab.sshSession?.close());
    }
    _terminalFocus.dispose();
    _explorerFocus.dispose();
    _drawerFocus.dispose();
    _gitOverlayFocus.dispose();
    _dockerOverlayFocus.dispose();
    _clipboard.dispose();
    _clearSearchHighlights();
    _clearTerminalLinkHover();
    _viewController.dispose();
    super.dispose();
  }

  void _addTab({String? directory}) {
    final start = _validDirectory(directory ?? _activeWorkspace.directory);
    final tab = _createTab(directory: start);
    _clearTerminalLinkHover();
    setState(() {
      _tabs.add(tab);
      _activeTab = _tabs.length - 1;
    });
    unawaited(tab.controller.start());
    _persistWorkspaces();
    _syncWindowTitle();
    _applySearchHighlights();
    _focusActiveSurface();
  }

  Future<void> _syncWorkspaceFromShell(_TerminalTab tab) async {
    if (tab.sshConnectionId != null && tab.sshSession == null) return;
    final controller = tab.controller;
    if (await controller.isRemoteShell(force: true)) {
      await controller.resolveCurrentDirectoryFromShell();
    } else {
      await controller.resolveCurrentDirectory();
    }
  }

  void _onTabTapped(int index) {
    if (index == _activeTab) {
      final next = _activeWorkspace.view == WorkspaceView.terminal
          ? WorkspaceView.explorer
          : WorkspaceView.terminal;
      _setView(next);
      return;
    }
    _selectTab(index);
  }

  void _selectTab(int index) {
    if (index == _activeTab) return;
    _clearTerminalLinkHover();
    setState(() => _activeTab = index);
    unawaited(_syncWorkspaceFromShell(_activeWorkspace));
    _persistWorkspaces();
    _syncWindowTitle();
    _applySearchHighlights();
    _focusActiveSurface();
  }

  void _detachTab(_TerminalTab tab) {
    tab.controller.removeListener(_onShellChanged);
    final bufferListener = _bufferListeners.remove(tab.controller);
    if (bufferListener != null) {
      tab.controller.terminal.removeListener(bufferListener);
    }
    tab.controller.dispose();
    unawaited(tab.sshSession?.close());
  }

  void _closeTab(int index) {
    if (_tabs.length <= 1) return;
    final tab = _tabs[index];
    _detachTab(tab);
    _clearTerminalLinkHover();

    setState(() {
      _tabs.removeAt(index);
      if (_activeTab > index) _activeTab--;
      if (_activeTab >= _tabs.length) _activeTab = _tabs.length - 1;
    });

    _persistWorkspaces();
    _syncWindowTitle();
    _applySearchHighlights();
    _focusActiveSurface();
  }

  void _closeDisconnectedSshTab(_TerminalTab tab) {
    final index = _tabs.indexOf(tab);
    if (index < 0) return;
    if (_tabs.length > 1) {
      _closeTab(index);
      return;
    }
    final replacement = _createTab(directory: defaultHomeDirectory());
    _detachTab(tab);
    _clearTerminalLinkHover();
    setState(() {
      _tabs[0] = replacement;
      _activeTab = 0;
    });
    unawaited(replacement.controller.start());
    _persistWorkspaces();
    _syncWindowTitle();
    _applySearchHighlights();
    _focusActiveSurface();
  }

  /// Keeps the keyboard where the visible surface is.
  void _focusActiveSurface() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final tab = _activeWorkspace;
      if (tab.dockerOverlayOpen) {
        _dockerOverlayFocus.requestFocus();
      } else if (tab.gitOverlayOpen) {
        _gitOverlayFocus.requestFocus();
      } else if (tab.toolDrawerOpen) {
        _drawerFocus.requestFocus();
      } else if (tab.view == WorkspaceView.terminal) {
        _terminalFocus.requestFocus();
      } else {
        _explorerFocus.requestFocus();
      }
    });
  }

  bool get _hasOpenTools {
    final tab = _activeWorkspace;
    return tab.toolDrawerOpen || tab.gitOverlayOpen || tab.dockerOverlayOpen;
  }

  void _closeDrawer() {
    final tab = _activeWorkspace;
    if (!tab.toolDrawerOpen && !tab.gitOverlayOpen && !tab.dockerOverlayOpen) {
      return;
    }
    setState(() {
      tab.toolDrawerOpen = false;
      tab.gitOverlayOpen = false;
      tab.dockerOverlayOpen = false;
    });
    _focusActiveSurface();
  }

  void _openGitOverlay(String path) {
    final tab = _activeWorkspace;
    final firstMount = tab.gitOverlayPath.isEmpty;
    _clearTerminalLinkHover();
    setState(() {
      tab.dockerOverlayOpen = false;
      tab.gitOverlayPath = path;
      if (!firstMount) tab.gitOverlayOpen = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (firstMount) setState(() => tab.gitOverlayOpen = true);
      if (tab.gitOverlayOpen) _gitOverlayFocus.requestFocus();
    });
  }

  void _closeGitOverlay() {
    final tab = _activeWorkspace;
    if (!tab.gitOverlayOpen) return;
    setState(() => tab.gitOverlayOpen = false);
    _focusActiveSurface();
  }

  void _toggleGitOverlay() {
    final tab = _activeWorkspace;
    if (tab.gitOverlayOpen) {
      _closeGitOverlay();
    } else {
      _openGitOverlay(tab.directory);
    }
  }

  void _openDockerOverlay(String path) {
    final tab = _activeWorkspace;
    final firstMount = tab.dockerOverlayPath.isEmpty;
    _clearTerminalLinkHover();
    setState(() {
      tab.gitOverlayOpen = false;
      tab.dockerOverlayPath = path;
      if (!firstMount) tab.dockerOverlayOpen = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (firstMount) setState(() => tab.dockerOverlayOpen = true);
      if (tab.dockerOverlayOpen) _dockerOverlayFocus.requestFocus();
    });
  }

  void _closeDockerOverlay() {
    final tab = _activeWorkspace;
    if (!tab.dockerOverlayOpen) return;
    setState(() => tab.dockerOverlayOpen = false);
    _focusActiveSurface();
  }

  void _toggleDockerOverlay() {
    final tab = _activeWorkspace;
    if (tab.dockerOverlayOpen) {
      _closeDockerOverlay();
    } else {
      _openDockerOverlay(tab.directory);
    }
  }

  void _handleEscape() {
    final tab = _activeWorkspace;
    if (tab.dockerOverlayOpen) {
      _closeDockerOverlay();
    } else if (tab.gitOverlayOpen) {
      _closeGitOverlay();
    } else if (tab.toolDrawerOpen) {
      _closeDrawer();
    } else if (tab.view == WorkspaceView.explorer) {
      _setView(WorkspaceView.terminal);
    }
  }

  void _setView(WorkspaceView view) {
    final tab = _activeWorkspace;
    if (tab.view == view) return;
    _clearTerminalLinkHover();
    setState(() {
      tab.view = view;
      tab.toolDrawerOpen = false;
      tab.gitOverlayOpen = false;
      tab.dockerOverlayOpen = false;
    });
    _persistWorkspaces();
    _syncWindowTitle();
    _focusActiveSurface();
    if (view == WorkspaceView.explorer) {
      unawaited(_syncWorkspaceFromShell(tab));
    }
  }

  void _navigateWorkspace(String path) {
    final tab = _activeWorkspace;
    if (path.isEmpty || path == tab.directory) return;
    setState(() {
      tab.directory = path;
      tab.toolDrawerOpen = false;
      tab.gitOverlayOpen = false;
      tab.dockerOverlayOpen = false;
    });
    tab.controller.changeDirectory(path);
    _persistWorkspaces();
    _syncWindowTitle();
  }

  void _toggleToolDrawer(_DrawerKind kind) {
    final tab = _activeWorkspace;
    if (tab.toolDrawerOpen && tab.toolDrawer == kind) {
      _closeDrawer();
      return;
    }
    _clearTerminalLinkHover();
    setState(() {
      tab.gitOverlayOpen = false;
      tab.dockerOverlayOpen = false;
      tab.toolDrawer = kind;
      tab.toolDrawerOpen = true;
    });
    unawaited(tab.controller.resolveCurrentDirectory());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && tab.toolDrawerOpen) _drawerFocus.requestFocus();
    });
  }

  void _restartActiveShell() {
    final tab = _activeWorkspace;
    if (tab.sshConnectionId != null && tab.sshSession == null) {
      unawaited(_reconnectSshTab(tab));
      return;
    }
    unawaited(tab.controller.restart(directory: tab.directory));
    _terminalFocus.requestFocus();
  }

  /// Intercepts keys before xterm turns them into terminal input.
  KeyEventResult _handleTerminalKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (_hasOpenTools) {
        _closeDrawer();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    final keyboard = HardwareKeyboard.instance;
    final modifier = _isApple
        ? keyboard.isMetaPressed
        : keyboard.isControlPressed;
    if (!modifier || !keyboard.isShiftPressed) return KeyEventResult.ignored;

    if (event.logicalKey == LogicalKeyboardKey.keyE) {
      _toggleToolDrawer(_DrawerKind.scripts);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyR) {
      _restartActiveShell();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _openTerminalLink(String raw) async {
    final target = terminalLinkTarget(raw);
    if (target == null) return;
    try {
      if (Platform.isLinux) {
        await Process.start('xdg-open', [
          target,
        ], mode: ProcessStartMode.detached);
      } else if (Platform.isMacOS) {
        await Process.start('open', [target], mode: ProcessStartMode.detached);
      } else if (Platform.isWindows) {
        await Process.start('cmd', [
          '/c',
          'start',
          '',
          target,
        ], mode: ProcessStartMode.detached);
      }
    } catch (_) {
      // Sem aplicativo associado ou sem ambiente gráfico: ignora.
    }
  }

  void _handleTerminalHover(
    TerminalController controller,
    xterm.CellOffset? offset,
  ) {
    if (!mounted || _tabs.isEmpty || !identical(controller, _controller)) {
      return;
    }
    final link = offset == null
        ? null
        : terminalLinkAt(controller.terminal, offset);
    final previous = _hoveredTerminalLink;
    if (link == null && previous == null) return;
    if (link != null &&
        previous != null &&
        identical(controller, _hoveredTerminalLinkController) &&
        link.sameRangeAs(previous)) {
      return;
    }

    _hoveredTerminalLinkUnderline?.dispose();
    _hoveredTerminalLinkUnderline = null;
    final underline = link == null
        ? null
        : _viewController.underline(
            p1: controller.terminal.buffer.createAnchorFromOffset(
              link.range.begin,
            ),
            p2: controller.terminal.buffer.createAnchorFromOffset(
              link.range.end,
            ),
            color: terminalThemePreset(
              _terminalSettings.colorScheme,
            ).theme.foreground,
          );
    setState(() {
      _hoveredTerminalLink = link;
      _hoveredTerminalLinkController = link == null ? null : controller;
      _hoveredTerminalLinkUnderline = underline;
    });
  }

  void _clearTerminalLinkHover() {
    if (_hoveredTerminalLink == null && _hoveredTerminalLinkUnderline == null) {
      return;
    }
    _hoveredTerminalLinkUnderline?.dispose();
    _hoveredTerminalLinkUnderline = null;
    _hoveredTerminalLink = null;
    _hoveredTerminalLinkController = null;
  }

  Future<void> _showTerminalMenu(
    TapUpDetails details,
    xterm.CellOffset offset,
  ) async {
    final terminal = _controller.terminal;
    final selection = _viewController.selectionFor(terminal.buffer);
    final hasSelection = selection != null;

    const menuWidth = 240.0;
    const menuHeight = 10 * 48.0 + 2 + 16;
    final media = MediaQuery.sizeOf(context);
    final left = math.max(
      Space.gap,
      math.min(details.globalPosition.dx, media.width - menuWidth - Space.gap),
    );
    final top = math.max(
      Space.gap,
      math.min(
        details.globalPosition.dy,
        media.height - menuHeight - Space.gap,
      ),
    );

    final action = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Menu',
      barrierColor: Colors.transparent,
      transitionDuration: Duration.zero,
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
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
                child: _TerminalMenu(
                  hasSelection: hasSelection,
                  canCloseTab: _tabs.length > 1,
                  onAction: (value) => Navigator.of(dialogContext).pop(value),
                ),
              ),
            ],
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) =>
          child,
    );

    if (!mounted) return;
    if (action == null) {
      _terminalFocus.requestFocus();
      return;
    }

    switch (action) {
      case 'copy':
        if (selection != null) {
          final text = terminal.buffer.getText(selection, true);
          if (text.isNotEmpty) {
            await Clipboard.setData(ClipboardData(text: text));
          }
        }
        _terminalFocus.requestFocus();
      case 'paste':
        final data = await Clipboard.getData(Clipboard.kTextPlain);
        final text = data?.text;
        if (text != null && text.isNotEmpty) {
          terminal.paste(text);
        }
        _terminalFocus.requestFocus();
      case 'clear':
        // Ctrl+L clears the screen and redraws the prompt at the top;
        // erase the scrollback so the old output is gone from the buffer too.
        _controller.write('\x0c');
        terminal.eraseScrollbackOnly();
        _viewController.clearSelection();
        _terminalFocus.requestFocus();
      case 'search':
        await _openSearch();
        if (mounted) _terminalFocus.requestFocus();
      case 'scripts':
        _toggleToolDrawer(_DrawerKind.scripts);
      case 'git':
        _toggleGitOverlay();
      case 'docker':
        _toggleDockerOverlay();
      case 'restart':
        _restartActiveShell();
      case 'options':
        _toggleToolDrawer(_DrawerKind.options);
      case 'close':
        _closeTab(_activeTab);
    }
  }

  void _applyOptions(TermupSettings updated) {
    unawaited(_saveOptions(updated));
  }

  void _applyFilesSettings(FilesSettings settings) {
    unawaited(_settingsStore.save(_settings.copyWith(files: settings)));
  }

  Future<void> _saveOptions(TermupSettings updated) async {
    await _settingsStore.save(updated);
    if (!mounted) return;
    _closeDrawer();
    final error = _settingsStore.error;
    if (error != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error)));
    }
  }

  void _listenToBuffer(TerminalController controller) {
    void listener() {
      if (!mounted || _tabs.isEmpty) return;
      if (identical(controller, _controller)) _scheduleSearchReapply();
    }

    controller.terminal.addListener(listener);
    _bufferListeners[controller] = listener;
  }

  void _scheduleSearchReapply() {
    if (_searchPattern.isEmpty) return;
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) _applySearchHighlights();
    });
  }

  Future<void> _openSearch() async {
    final query = await showSearchDialog(
      context,
      initialPattern: _searchPattern,
      initialColor: _searchColor,
    );
    if (!mounted || query == null) return;
    _searchPattern = query.pattern;
    _searchColor = query.color;
    _applySearchHighlights();
  }

  void _applySearchHighlights() {
    _clearSearchHighlights();
    final pattern = _searchPattern;
    if (pattern.isEmpty) return;

    final RegExp regex;
    try {
      regex = RegExp(pattern);
    } catch (_) {
      return;
    }

    final terminal = _controller.terminal;
    final buffer = terminal.buffer;
    for (var y = 0; y < buffer.height; y++) {
      final line = buffer.lines[y];
      if (line.length == 0) continue;
      if (!regex.hasMatch(line.getText())) continue;

      _searchHighlights.add(
        _viewController.highlight(
          p1: buffer.createAnchor(0, y),
          p2: buffer.createAnchor(line.length, y),
          color: _searchColor.withValues(alpha: 0.35),
        ),
      );
    }
  }

  void _clearSearchHighlights() {
    for (final highlight in _searchHighlights) {
      highlight.dispose();
    }
    _searchHighlights.clear();
  }

  void _runScript(ScriptEntry script) {
    unawaited(_runScriptInContext(script));
  }

  Future<void> _runScriptInContext(ScriptEntry script) async {
    final controller = _controller;
    _closeDrawer();

    if (await controller.isRemoteShell(force: true)) {
      if (!mounted) return;
      final sent = await controller.runScriptRemote(script);
      if (!mounted || sent) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Não foi possível ler ${script.path} para enviar ao shell remoto.',
          ),
        ),
      );
      return;
    }

    controller.runScript(script);
    if (script.context == RunContext.pwd) {
      unawaited(controller.resolveCurrentDirectory());
    }
  }

  @override
  Widget build(BuildContext context) {
    final tab = _activeWorkspace;
    final controller = tab.controller;
    final terminalSettings = _terminalSettings;
    final terminalTheme = terminalThemePreset(
      terminalSettings.colorScheme,
    ).theme;
    final disconnectedSsh =
        tab.sshConnectionId != null && tab.sshSession == null;
    final shellDown =
        !disconnectedSsh &&
        !controller.isRunning &&
        controller.exitCode != null;
    final hasOpenTools =
        tab.toolDrawerOpen || tab.gitOverlayOpen || tab.dockerOverlayOpen;

    return Scaffold(
      backgroundColor: context.appColors.bg,
      body: CallbackShortcuts(
        bindings: {
          SingleActivator(
            LogicalKeyboardKey.keyE,
            control: !_isApple,
            meta: _isApple,
            shift: true,
          ): () =>
              _toggleToolDrawer(_DrawerKind.scripts),
          SingleActivator(
            LogicalKeyboardKey.keyR,
            control: !_isApple,
            meta: _isApple,
            shift: true,
          ): _restartActiveShell,
          if (hasOpenTools || tab.view == WorkspaceView.explorer)
            const SingleActivator(LogicalKeyboardKey.escape): _handleEscape,
        },
        child: Focus(
          autofocus: true,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final toolDrawerWidth = math.min(720.0, constraints.maxWidth);
              final gitOverlayWidth = math.min(720.0, constraints.maxWidth);
              final dockerOverlayWidth = math.min(720.0, constraints.maxWidth);
              return Stack(
                fit: StackFit.expand,
                clipBehavior: Clip.hardEdge,
                children: [
                  Column(
                    children: [
                      _TabBar(
                        tabs: _tabs,
                        activeIndex: _activeTab,
                        onSelect: _onTabTapped,
                        onAddTab: () => _addTab(),
                      ),
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          clipBehavior: Clip.hardEdge,
                          children: [
                            if (disconnectedSsh)
                              _DisconnectedSshView(
                                connectionName: tab.sshConnectionName,
                                directory: tab.directory,
                                onReconnect: () =>
                                    unawaited(_reconnectSshTab(tab)),
                                onClose: () => _closeDisconnectedSshTab(tab),
                              )
                            else if (tab.view == WorkspaceView.terminal) ...[
                              Container(
                                color: terminalTheme.background,
                                padding: const EdgeInsets.all(Space.pad),
                                child: xterm.TerminalView(
                                  controller.terminal,
                                  key: ValueKey(controller),
                                  controller: _viewController,
                                  theme: terminalTheme,
                                  textStyle: xterm.TerminalStyle(
                                    fontSize: terminalSettings.fontSize,
                                    height: 1.15,
                                    fontFamily: terminalSettings.fontFamily,
                                    fontFamilyFallback: const [
                                      'JetBrains Mono',
                                      'Fira Code',
                                      'IBM Plex Mono',
                                      'DejaVu Sans Mono',
                                      'Menlo',
                                      'Consolas',
                                      'Liberation Mono',
                                    ],
                                  ),
                                  padding: EdgeInsets.zero,
                                  focusNode: _terminalFocus,
                                  autofocus: false,
                                  mouseCursor:
                                      _hoveredTerminalLink != null &&
                                          identical(
                                            _hoveredTerminalLinkController,
                                            controller,
                                          )
                                      ? SystemMouseCursors.click
                                      : SystemMouseCursors.text,
                                  onHover: (_, offset) =>
                                      _handleTerminalHover(controller, offset),
                                  onExit: (_) =>
                                      _handleTerminalHover(controller, null),
                                  onKeyEvent: _handleTerminalKey,
                                  onTapUp: (details, offset) {
                                    final link = terminalLinkAt(
                                      controller.terminal,
                                      offset,
                                    );
                                    if (link != null) {
                                      unawaited(_openTerminalLink(link.uri));
                                    }
                                  },
                                  onSecondaryTapUp: _showTerminalMenu,
                                ),
                              ),
                              if (shellDown)
                                Positioned(
                                  left: 0,
                                  right: 0,
                                  bottom: Space.pad,
                                  child: Center(
                                    child: _ExitPill(
                                      code: controller.exitCode!,
                                      onRestart: _restartActiveShell,
                                    ),
                                  ),
                                ),
                            ] else
                              Focus(
                                focusNode: _explorerFocus,
                                child: FilesDrawer(
                                  key: ValueKey(controller),
                                  controller: controller,
                                  path: tab.directory,
                                  visible: true,
                                  onNavigate: _navigateWorkspace,
                                  onClose: () =>
                                      _setView(WorkspaceView.terminal),
                                  onOpenGit: _openGitOverlay,
                                  onOpenDocker: _openDockerOverlay,
                                  clipboard: _clipboard,
                                  sshConnections: _sshConnections,
                                  onSshConnected: _openSshWorkspace,
                                  filesSettings: _settings.files,
                                  onFilesSettingsChanged: _applyFilesSettings,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (tab.toolDrawer != null) ...[
                    AnimatedOpacity(
                      duration: const Duration(milliseconds: 180),
                      opacity: tab.toolDrawerOpen ? 1 : 0,
                      child: IgnorePointer(
                        ignoring: !tab.toolDrawerOpen,
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _closeDrawer,
                            child: ColoredBox(color: context.appColors.scrim),
                          ),
                        ),
                      ),
                    ),
                    AnimatedPositioned(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      top: 0,
                      bottom: 0,
                      width: toolDrawerWidth,
                      right: tab.toolDrawerOpen ? 0 : -toolDrawerWidth,
                      child: IgnorePointer(
                        ignoring:
                            !tab.toolDrawerOpen ||
                            tab.gitOverlayOpen ||
                            tab.dockerOverlayOpen,
                        child: ExcludeFocus(
                          excluding:
                              !tab.toolDrawerOpen ||
                              tab.gitOverlayOpen ||
                              tab.dockerOverlayOpen,
                          child: Focus(
                            focusNode: _drawerFocus,
                            child: switch (tab.toolDrawer!) {
                              _DrawerKind.scripts => ScriptDrawer(
                                store: _store,
                                visible: tab.toolDrawerOpen,
                                onRun: _runScript,
                                onClose: _closeDrawer,
                              ),
                              _DrawerKind.options => OptionsDrawer(
                                initial: _settings,
                                themes: widget.interfaceThemes,
                                visible: tab.toolDrawerOpen,
                                onApply: _applyOptions,
                                onClose: _closeDrawer,
                              ),
                            },
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (tab.gitOverlayPath.isNotEmpty) ...[
                    AnimatedOpacity(
                      duration: const Duration(milliseconds: 180),
                      opacity: tab.gitOverlayOpen ? 1 : 0,
                      child: IgnorePointer(
                        ignoring: !tab.gitOverlayOpen,
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _closeGitOverlay,
                            child: ColoredBox(color: context.appColors.scrim),
                          ),
                        ),
                      ),
                    ),
                    AnimatedPositioned(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      top: 0,
                      bottom: 0,
                      width: gitOverlayWidth,
                      right: tab.gitOverlayOpen ? 0 : -gitOverlayWidth,
                      child: IgnorePointer(
                        ignoring: !tab.gitOverlayOpen,
                        child: ExcludeFocus(
                          excluding: !tab.gitOverlayOpen,
                          child: Focus(
                            focusNode: _gitOverlayFocus,
                            child: GitDrawer(
                              controller: controller,
                              path: tab.gitOverlayPath,
                              visible: tab.gitOverlayOpen,
                              onClose: _closeGitOverlay,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (tab.dockerOverlayPath.isNotEmpty) ...[
                    AnimatedOpacity(
                      duration: const Duration(milliseconds: 180),
                      opacity: tab.dockerOverlayOpen ? 1 : 0,
                      child: IgnorePointer(
                        ignoring: !tab.dockerOverlayOpen,
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _closeDockerOverlay,
                            child: ColoredBox(color: context.appColors.scrim),
                          ),
                        ),
                      ),
                    ),
                    AnimatedPositioned(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      top: 0,
                      bottom: 0,
                      width: dockerOverlayWidth,
                      right: tab.dockerOverlayOpen ? 0 : -dockerOverlayWidth,
                      child: IgnorePointer(
                        ignoring: !tab.dockerOverlayOpen,
                        child: ExcludeFocus(
                          excluding: !tab.dockerOverlayOpen,
                          child: Focus(
                            focusNode: _dockerOverlayFocus,
                            child: DockerDrawer(
                              controller: controller,
                              path: tab.dockerOverlayPath,
                              visible: tab.dockerOverlayOpen,
                              onClose: _closeDockerOverlay,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Material tab strip above the toolbar. Each tab owns its own pty/shell.
class _TabBar extends StatelessWidget {
  const _TabBar({
    required this.tabs,
    required this.activeIndex,
    required this.onSelect,
    required this.onAddTab,
  });

  final List<_TerminalTab> tabs;
  final int activeIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback onAddTab;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.appColors.tabBar,
      child: Container(
        width: double.infinity,
        height: 40,
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: context.appColors.line)),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < tabs.length; i++) ...[
                _TabChip(
                  path: tabs[i].directory,
                  view: tabs[i].view,
                  active: i == activeIndex,
                  connectionName: tabs[i].sshConnection?.name,
                  onTap: () => onSelect(i),
                ),
              ],
              _NewTabButton(onTap: onAddTab),
            ],
          ),
        ),
      ),
    );
  }
}

class _NewTabButton extends StatelessWidget {
  const _NewTabButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Nova aba',
      waitDuration: const Duration(milliseconds: 500),
      child: InkWell(
        onTap: onTap,
        mouseCursor: SystemMouseCursors.click,
        hoverColor: context.appColors.tabHover,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Icon(
            Icons.add_rounded,
            size: 20,
            color: context.appColors.muted,
          ),
        ),
      ),
    );
  }
}

class _TabChip extends StatefulWidget {
  const _TabChip({
    required this.path,
    required this.view,
    required this.active,
    required this.onTap,
    this.connectionName,
  });

  final String path;
  final WorkspaceView view;
  final bool active;
  final VoidCallback onTap;
  final String? connectionName;

  @override
  State<_TabChip> createState() => _TabChipState();
}

class _TabChipState extends State<_TabChip> {
  static const double maxLabelWidth = 280;
  static const double minWidth = 256;

  bool _hover = false;

  String get _label {
    final name = p.basename(widget.path);
    final directory = name.isEmpty ? widget.path : name;
    final connection = widget.connectionName;
    if (connection == null || connection.isEmpty) return directory;
    return '$connection — $directory';
  }

  @override
  Widget build(BuildContext context) {
    final label = _label;
    final active = widget.active;
    final style = TextStyle(
      fontSize: Type.base,
      fontWeight: active ? FontWeight.w600 : FontWeight.w500,
      fontFamily: Palette.mono,
      color: active || _hover
          ? context.appColors.text
          : context.appColors.muted,
    );

    final painter = TextPainter(
      text: TextSpan(text: label, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: maxLabelWidth);
    final labelWidth = painter.width;
    painter.dispose();

    final mode = widget.view == WorkspaceView.terminal
        ? 'Terminal'
        : 'Explorador de arquivos';
    final hint = active ? ' · clique para alternar' : '';
    final tabWidth = math.max(minWidth, labelWidth + Space.gap * 2);

    final connection = widget.connectionName;
    final connectionLine = connection == null || connection.isEmpty
        ? ''
        : '\nSSH: $connection';
    return Tooltip(
      message: '${widget.path}$connectionLine\n$mode$hint',
      waitDuration: const Duration(milliseconds: 500),
      child: SizedBox(
        width: tabWidth,
        height: 40,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: InkWell(
                onTap: widget.onTap,
                onHover: (value) => setState(() => _hover = value),
                mouseCursor: SystemMouseCursors.click,
                hoverColor: context.appColors.tabHover,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Space.gap),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: maxLabelWidth,
                      ),
                      child: AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 120),
                        style: style,
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (active)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(height: 4, color: context.appColors.accent),
              ),
          ],
        ),
      ),
    );
  }
}

class _TerminalMenu extends StatelessWidget {
  const _TerminalMenu({
    required this.hasSelection,
    required this.canCloseTab,
    required this.onAction,
  });

  final bool hasSelection;
  final bool canCloseTab;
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
        width: 240,
        padding: const EdgeInsets.symmetric(vertical: Space.gap),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _MenuAction(
              icon: Icons.copy_rounded,
              label: 'COPIAR',
              enabled: hasSelection,
              onTap: () => onAction('copy'),
            ),
            _MenuAction(
              icon: Icons.content_paste_rounded,
              label: 'COLAR',
              onTap: () => onAction('paste'),
            ),
            _MenuAction(
              icon: Icons.clear_all_rounded,
              label: 'LIMPAR',
              onTap: () => onAction('clear'),
            ),
            _MenuAction(
              icon: Icons.search_rounded,
              label: 'PESQUISAR',
              onTap: () => onAction('search'),
            ),
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            _MenuAction(
              icon: Icons.bolt_rounded,
              label: 'AUTOMAÇÕES',
              onTap: () => onAction('scripts'),
            ),
            _MenuAction(
              svgAsset: 'assets/icons/git-scm.svg',
              label: 'GITGUI',
              onTap: () => onAction('git'),
            ),
            _MenuAction(
              svgAsset: 'assets/icons/docker.svg',
              label: 'DOCKER',
              onTap: () => onAction('docker'),
            ),
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            _MenuAction(
              icon: Icons.restart_alt_rounded,
              label: 'REINICIAR',
              onTap: () => onAction('restart'),
            ),
            _MenuAction(
              icon: Icons.settings_rounded,
              label: 'OPÇÕES',
              onTap: () => onAction('options'),
            ),
            _MenuAction(
              icon: Icons.close_rounded,
              label: 'FECHAR',
              enabled: canCloseTab,
              onTap: () => onAction('close'),
            ),
          ],
        ),
      ),
    );
  }
}

class _MenuAction extends StatelessWidget {
  const _MenuAction({
    this.icon,
    this.svgAsset,
    required this.label,
    required this.onTap,
    this.enabled = true,
  }) : assert(icon != null || svgAsset != null);

  final IconData? icon;
  final String? svgAsset;
  final String label;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final color = enabled
        ? context.appColors.text
        : context.appColors.muted.withValues(alpha: 0.35);
    return InkWell(
      onTap: enabled ? onTap : null,
      mouseCursor: enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      hoverColor: context.appColors.hover,
      child: SizedBox(
        height: 48,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.pad),
          child: Row(
            children: [
              if (svgAsset != null)
                SvgIcon(
                  svgAsset!,
                  size: IconSize.base,
                  colorFilter: enabled
                      ? null
                      : ColorFilter.mode(color, BlendMode.srcIn),
                )
              else
                Icon(icon, size: IconSize.base, color: color),
              const SizedBox(width: Space.gap),
              Text(
                label,
                style: TextStyle(fontSize: Type.base, color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DisconnectedSshView extends StatelessWidget {
  const _DisconnectedSshView({
    required this.connectionName,
    required this.directory,
    required this.onReconnect,
    required this.onClose,
  });

  final String? connectionName;
  final String directory;
  final VoidCallback onReconnect;
  final VoidCallback onClose;

  ButtonStyle _buttonStyle(BuildContext context) {
    return OutlinedButton.styleFrom(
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = connectionName == null || connectionName!.isEmpty
        ? 'Conexão SSH desconectada'
        : 'Conexão SSH desconectada: ${connectionName!}';
    return ColoredBox(
      color: context.appColors.bg,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(Space.pad),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.lan_rounded, size: 48, color: context.appColors.muted),
              const SizedBox(height: Space.pad),
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: Type.base,
                  fontWeight: FontWeight.w600,
                  color: context.appColors.text,
                ),
              ),
              const SizedBox(height: Space.gap),
              Text(
                directory,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: Type.base,
                  fontFamily: Palette.mono,
                  color: context.appColors.muted,
                ),
              ),
              const SizedBox(height: Space.pad),
              SizedBox(
                width: 320,
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: onClose,
                        style: _buttonStyle(context),
                        child: const Text('FECHAR'),
                      ),
                    ),
                    const SizedBox(width: Space.gap),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: onReconnect,
                        style: _buttonStyle(context),
                        child: const Text('RECONECTAR'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExitPill extends StatelessWidget {
  const _ExitPill({required this.code, required this.onRestart});

  final int code;
  final VoidCallback onRestart;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(Space.pad),
      decoration: BoxDecoration(
        color: context.appColors.hover,
        borderRadius: BorderRadius.circular(Corner.radius),
        border: Border.all(color: context.appColors.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.power_settings_new_rounded,
            size: IconSize.base,
            color: context.appColors.danger,
          ),
          const SizedBox(width: Space.gap),
          Text(
            'shell encerrado · $code',
            style: TextStyle(
              fontSize: Type.base,
              fontFamily: Palette.mono,
              color: context.appColors.muted,
            ),
          ),
          const SizedBox(width: Space.pad),
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: onRestart,
              child: Text(
                'REINICIAR',
                style: TextStyle(
                  fontSize: Type.base,
                  color: context.appColors.accent,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
