import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:window_manager/window_manager.dart';
import 'package:path/path.dart' as p;
import 'package:xterm3/xterm.dart' as xterm;

import 'cli.dart';
import 'docker_drawer.dart';
import 'font_store.dart';
import 'interface_theme.dart';
import 'files_drawer.dart';
import 'git_drawer.dart';
import 'script_drawer.dart';
import 'search_dialog.dart';
import 'script_store.dart';
import 'settings_drawer.dart';
import 'settings_store.dart';
import 'terminal_controller.dart';
import 'terminal_themes.dart';

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();
  final settingsStore = SettingsStore();
  await settingsStore.load();
  await loadImportedFonts(settingsStore.settings.terminal.importedFonts);
  final interfaceThemes = await InterfaceThemeCatalog.load();
  runApp(
    TermupApp(
      initialDirectories: launchDirectories(arguments),
      settingsStore: settingsStore,
      interfaceThemes: interfaceThemes,
    ),
  );
}

class TermupApp extends StatelessWidget {
  const TermupApp({
    super.key,
    this.initialDirectories = const [],
    required this.settingsStore,
    required this.interfaceThemes,
  });

  final List<String> initialDirectories;
  final SettingsStore settingsStore;
  final InterfaceThemeCatalog interfaceThemes;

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
  });

  final List<String> initialDirectories;
  final SettingsStore settingsStore;
  final InterfaceThemeCatalog interfaceThemes;

  @override
  State<TerminalPage> createState() => _TerminalPageState();
}

class _TerminalTab {
  _TerminalTab({required this.controller});

  final TerminalController controller;
}

enum _DrawerKind { scripts, files, git, docker, options }

class _TerminalPageState extends State<TerminalPage> {
  final FocusNode _terminalFocus = FocusNode(debugLabel: 'terminal');
  final xterm.TerminalController _viewController = xterm.TerminalController();
  final FocusNode _drawerFocus = FocusNode(debugLabel: 'scripts-drawer');
  final FocusNode _gitOverlayFocus = FocusNode(debugLabel: 'git-overlay');
  final FocusNode _dockerOverlayFocus = FocusNode(debugLabel: 'docker-overlay');
  final ScriptStore _store = ScriptStore();
  final List<_TerminalTab> _tabs = [];

  int _activeTab = 0;
  bool _drawerOpen = false;
  bool _gitOverlayOpen = false;
  String _gitOverlayPath = '';
  bool _dockerOverlayOpen = false;
  String _dockerOverlayPath = '';
  _DrawerKind _drawerKind = _DrawerKind.scripts;
  String? _lastWindowTitle;
  String _searchPattern = '';
  Color _searchColor = defaultSearchColor;
  final List<xterm.TerminalHighlight> _searchHighlights = [];
  final Map<TerminalController, VoidCallback> _bufferListeners = {};
  Timer? _searchDebounce;

  bool get _isApple => defaultTargetPlatform == TargetPlatform.macOS;

  SettingsStore get _settingsStore => widget.settingsStore;
  TermupSettings get _settings => widget.settingsStore.settings;
  TerminalSettings get _terminalSettings => _settings.terminal;

  TerminalController get _controller => _tabs[_activeTab].controller;

  @override
  void initState() {
    super.initState();
    widget.settingsStore.addListener(_onSettingsChanged);
    unawaited(_store.load());

    final directories = widget.initialDirectories.isEmpty
        ? [defaultHomeDirectory()]
        : widget.initialDirectories;
    for (final directory in directories) {
      final controller = TerminalController(
        initialDirectory: directory,
        shell: _terminalSettings.shell,
      );
      controller.addListener(_onShellChanged);
      _tabs.add(_TerminalTab(controller: controller));
      _listenToBuffer(controller);
      unawaited(controller.start());
    }
    _syncWindowTitle();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _terminalFocus.requestFocus();
    });
  }

  void _onShellChanged() {
    if (!mounted) return;
    setState(() {});
    _syncWindowTitle();
  }

  void _onSettingsChanged() {
    for (final tab in _tabs) {
      tab.controller.setShell(_terminalSettings.shell);
    }
    if (mounted) setState(() {});
  }

  /// Shows the active tab path in the OS window title bar.
  void _syncWindowTitle() {
    final title = _controller.currentDirectory;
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
    }
    _terminalFocus.dispose();
    _drawerFocus.dispose();
    _gitOverlayFocus.dispose();
    _dockerOverlayFocus.dispose();
    _clearSearchHighlights();
    _viewController.dispose();
    super.dispose();
  }

  void _addTab({String? directory}) {
    final controller = TerminalController(
      initialDirectory: directory,
      shell: _terminalSettings.shell,
    );
    _registerTab(controller);
    unawaited(controller.start());
    _syncWindowTitle();
    _applySearchHighlights();
    _focusActiveSurface();
  }

  void _registerTab(TerminalController controller) {
    controller.addListener(_onShellChanged);
    final tab = _TerminalTab(controller: controller);
    _listenToBuffer(controller);
    setState(() {
      _tabs.add(tab);
      _activeTab = _tabs.length - 1;
    });
  }

  void _selectTab(int index) {
    if (index == _activeTab) return;
    setState(() => _activeTab = index);
    unawaited(_controller.resolveCurrentDirectory());
    _syncWindowTitle();
    _applySearchHighlights();
    _focusActiveSurface();
  }

  void _closeTab(int index) {
    if (_tabs.length <= 1) return;
    final tab = _tabs[index];
    tab.controller.removeListener(_onShellChanged);
    final bufferListener = _bufferListeners.remove(tab.controller);
    if (bufferListener != null) {
      tab.controller.terminal.removeListener(bufferListener);
    }

    setState(() {
      _tabs.removeAt(index);
      if (_activeTab > index) _activeTab--;
      if (_activeTab >= _tabs.length) _activeTab = _tabs.length - 1;
    });

    tab.controller.dispose();
    _syncWindowTitle();
    _applySearchHighlights();
    _focusActiveSurface();
  }

  /// Keeps the keyboard where the visible surface is: terminal or drawer.
  void _focusActiveSurface() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_dockerOverlayOpen) {
        _dockerOverlayFocus.requestFocus();
      } else if (_gitOverlayOpen) {
        _gitOverlayFocus.requestFocus();
      } else if (_drawerOpen) {
        _drawerFocus.requestFocus();
      } else {
        _terminalFocus.requestFocus();
      }
    });
  }

  void _closeDrawer() {
    if (!_drawerOpen && !_gitOverlayOpen && !_dockerOverlayOpen) return;
    setState(() {
      _drawerOpen = false;
      _gitOverlayOpen = false;
      _dockerOverlayOpen = false;
    });
    _terminalFocus.requestFocus();
  }

  void _openGitOverlay(String path) {
    final firstMount = _gitOverlayPath.isEmpty;
    setState(() {
      _dockerOverlayOpen = false;
      _gitOverlayPath = path;
      if (!firstMount) _gitOverlayOpen = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (firstMount) setState(() => _gitOverlayOpen = true);
      if (_gitOverlayOpen) _gitOverlayFocus.requestFocus();
    });
  }

  void _closeGitOverlay() {
    if (!_gitOverlayOpen) return;
    setState(() => _gitOverlayOpen = false);
    _drawerFocus.requestFocus();
  }

  void _openDockerOverlay(String path) {
    final firstMount = _dockerOverlayPath.isEmpty;
    setState(() {
      _gitOverlayOpen = false;
      _dockerOverlayPath = path;
      if (!firstMount) _dockerOverlayOpen = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (firstMount) setState(() => _dockerOverlayOpen = true);
      if (_dockerOverlayOpen) _dockerOverlayFocus.requestFocus();
    });
  }

  void _closeDockerOverlay() {
    if (!_dockerOverlayOpen) return;
    setState(() => _dockerOverlayOpen = false);
    _drawerFocus.requestFocus();
  }

  void _handleEscape() {
    if (_dockerOverlayOpen) {
      _closeDockerOverlay();
    } else if (_gitOverlayOpen) {
      _closeGitOverlay();
    } else if (_drawerOpen) {
      _closeDrawer();
    }
  }

  void _toggleDrawer(_DrawerKind kind) {
    if (_drawerOpen && _drawerKind == kind) {
      _closeDrawer();
      return;
    }
    setState(() {
      _gitOverlayOpen = false;
      _dockerOverlayOpen = false;
      _drawerOpen = true;
      _drawerKind = kind;
    });
    unawaited(_controller.resolveCurrentDirectory());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _drawerOpen) _drawerFocus.requestFocus();
    });
  }

  /// Intercepts keys before xterm turns them into terminal input.
  KeyEventResult _handleTerminalKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (_drawerOpen) {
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
      _toggleDrawer(_DrawerKind.scripts);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyR) {
      unawaited(_controller.restart());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _showTerminalMenu(
    TapUpDetails details,
    xterm.CellOffset offset,
  ) async {
    final terminal = _controller.terminal;
    final selection = _viewController.selectionFor(terminal.buffer);
    final hasSelection = selection != null;

    const menuWidth = 240.0;
    const menuHeight = 12 * 48.0 + 2 + 16;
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
        _toggleDrawer(_DrawerKind.scripts);
      case 'files':
        _toggleDrawer(_DrawerKind.files);
      case 'git':
        _toggleDrawer(_DrawerKind.git);
      case 'docker':
        _toggleDrawer(_DrawerKind.docker);
      case 'restart':
        unawaited(_controller.restart());
        _terminalFocus.requestFocus();
      case 'new':
        _addTab(directory: _controller.currentDirectory);
      case 'options':
        _toggleDrawer(_DrawerKind.options);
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

  void _applyPathToShell(String path) {
    _controller.changeDirectory(path);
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
    final controller = _controller;
    final terminalSettings = _terminalSettings;
    final terminalTheme = terminalThemePreset(
      terminalSettings.colorScheme,
    ).theme;
    final shellDown = !controller.isRunning && controller.exitCode != null;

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
              _toggleDrawer(_DrawerKind.scripts),
          SingleActivator(
            LogicalKeyboardKey.keyR,
            control: !_isApple,
            meta: _isApple,
            shift: true,
          ): controller.restart,
          if (_drawerOpen || _gitOverlayOpen || _dockerOverlayOpen)
            const SingleActivator(LogicalKeyboardKey.escape): _handleEscape,
        },
        child: Focus(
          autofocus: true,
          child: Column(
            children: [
              _TabBar(
                tabs: _tabs,
                activeIndex: _activeTab,
                onSelect: _selectTab,
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final drawerWidth = switch (_drawerKind) {
                      _DrawerKind.files => constraints.maxWidth,
                      _DrawerKind.docker => math.min(
                        820.0,
                        constraints.maxWidth,
                      ),
                      _ => math.min(720.0, constraints.maxWidth),
                    };
                    final gitOverlayWidth = math.min(
                      720.0,
                      constraints.maxWidth,
                    );
                    final dockerOverlayWidth = math.min(
                      820.0,
                      constraints.maxWidth,
                    );
                    return Stack(
                      fit: StackFit.expand,
                      clipBehavior: Clip.hardEdge,
                      children: [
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
                            onKeyEvent: _handleTerminalKey,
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
                                onRestart: controller.restart,
                              ),
                            ),
                          ),
                        AnimatedOpacity(
                          duration: const Duration(milliseconds: 180),
                          opacity: _drawerOpen ? 1 : 0,
                          child: IgnorePointer(
                            ignoring: !_drawerOpen,
                            child: MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: _closeDrawer,
                                child: ColoredBox(
                                  color: context.appColors.scrim,
                                ),
                              ),
                            ),
                          ),
                        ),
                        AnimatedPositioned(
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutCubic,
                          top: 0,
                          bottom: 0,
                          width: drawerWidth,
                          right: _drawerOpen ? 0 : -drawerWidth,
                          child: IgnorePointer(
                            ignoring:
                                !_drawerOpen ||
                                _gitOverlayOpen ||
                                _dockerOverlayOpen,
                            child: ExcludeFocus(
                              excluding:
                                  !_drawerOpen ||
                                  _gitOverlayOpen ||
                                  _dockerOverlayOpen,
                              child: Focus(
                                focusNode: _drawerFocus,
                                child: switch (_drawerKind) {
                                  _DrawerKind.scripts => ScriptDrawer(
                                    store: _store,
                                    visible: _drawerOpen,
                                    onRun: _runScript,
                                  ),
                                  _DrawerKind.files => FilesDrawer(
                                    controller: controller,
                                    initialPath: controller.currentDirectory,
                                    visible: _drawerOpen,
                                    onApplyPath: _applyPathToShell,
                                    onClose: _closeDrawer,
                                    onOpenGit: _openGitOverlay,
                                    onOpenDocker: _openDockerOverlay,
                                    filesSettings: _settings.files,
                                    onFilesSettingsChanged: _applyFilesSettings,
                                  ),
                                  _DrawerKind.git => GitDrawer(
                                    controller: controller,
                                    visible: _drawerOpen,
                                  ),
                                  _DrawerKind.docker => DockerDrawer(
                                    controller: controller,
                                    path: controller.currentDirectory,
                                    visible: _drawerOpen,
                                    onClose: _closeDrawer,
                                  ),
                                  _DrawerKind.options => OptionsDrawer(
                                    initial: _settings,
                                    themes: widget.interfaceThemes,
                                    visible: _drawerOpen,
                                    onApply: _applyOptions,
                                    onClose: _closeDrawer,
                                  ),
                                },
                              ),
                            ),
                          ),
                        ),
                        if (_drawerKind == _DrawerKind.files &&
                            _gitOverlayPath.isNotEmpty) ...[
                          AnimatedOpacity(
                            duration: const Duration(milliseconds: 180),
                            opacity: _gitOverlayOpen ? 1 : 0,
                            child: IgnorePointer(
                              ignoring: !_gitOverlayOpen,
                              child: MouseRegion(
                                cursor: SystemMouseCursors.click,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: _closeGitOverlay,
                                  child: ColoredBox(
                                    color: context.appColors.scrim,
                                  ),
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
                            right: _gitOverlayOpen ? 0 : -gitOverlayWidth,
                            child: IgnorePointer(
                              ignoring: !_gitOverlayOpen,
                              child: ExcludeFocus(
                                excluding: !_gitOverlayOpen,
                                child: Focus(
                                  focusNode: _gitOverlayFocus,
                                  child: GitDrawer(
                                    controller: controller,
                                    path: _gitOverlayPath,
                                    visible: _gitOverlayOpen,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                        if (_drawerKind == _DrawerKind.files &&
                            _dockerOverlayPath.isNotEmpty) ...[
                          AnimatedOpacity(
                            duration: const Duration(milliseconds: 180),
                            opacity: _dockerOverlayOpen ? 1 : 0,
                            child: IgnorePointer(
                              ignoring: !_dockerOverlayOpen,
                              child: MouseRegion(
                                cursor: SystemMouseCursors.click,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: _closeDockerOverlay,
                                  child: ColoredBox(
                                    color: context.appColors.scrim,
                                  ),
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
                            right: _dockerOverlayOpen ? 0 : -dockerOverlayWidth,
                            child: IgnorePointer(
                              ignoring: !_dockerOverlayOpen,
                              child: ExcludeFocus(
                                excluding: !_dockerOverlayOpen,
                                child: Focus(
                                  focusNode: _dockerOverlayFocus,
                                  child: DockerDrawer(
                                    controller: controller,
                                    path: _dockerOverlayPath,
                                    visible: _dockerOverlayOpen,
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
            ],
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
  });

  final List<_TerminalTab> tabs;
  final int activeIndex;
  final ValueChanged<int> onSelect;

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
                  path: tabs[i].controller.currentDirectory,
                  active: i == activeIndex,
                  onTap: () => onSelect(i),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _TabChip extends StatefulWidget {
  const _TabChip({
    required this.path,
    required this.active,
    required this.onTap,
  });

  final String path;
  final bool active;
  final VoidCallback onTap;

  @override
  State<_TabChip> createState() => _TabChipState();
}

class _TabChipState extends State<_TabChip> {
  static const double maxLabelWidth = 280;
  static const double minWidth = 256;

  bool _hover = false;

  String get _label {
    final name = p.basename(widget.path);
    return name.isEmpty ? widget.path : name;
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

    final tabWidth = math.max(minWidth, labelWidth + Space.gap * 2);

    return Tooltip(
      message: widget.path,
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
              icon: Icons.folder_outlined,
              label: 'ARQUIVOS',
              onTap: () => onAction('files'),
            ),
            _MenuAction(
              svgAsset: 'assets/icons/git-scm.svg',
              label: 'GITOOLS',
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
              icon: Icons.terminal_rounded,
              label: 'TERMINAL',
              onTap: () => onAction('new'),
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
                SvgPicture.asset(
                  svgAsset!,
                  width: IconSize.base,
                  height: IconSize.base,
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
