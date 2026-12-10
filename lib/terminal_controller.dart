import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_pty/flutter_pty.dart';
import 'package:path/path.dart' as p;
import 'package:xterm3/xterm.dart' show Terminal;

import 'script_store.dart';

/// Owns the [Terminal] emulator and the [Pty] running the real shell.
class TerminalController extends ChangeNotifier {
  TerminalController({String? initialDirectory, String? shell})
    : _currentDirectory = initialDirectory ?? defaultHomeDirectory(),
      _configuredShell = shell?.trim() ?? '' {
    terminal.onOutput = _onTerminalOutput;
    terminal.onResize = _onTerminalResize;
    terminal.onCurrentDirectoryChange = _onOsc7;
  }

  final Terminal terminal = Terminal(maxLines: 5000);
  String _configuredShell;

  Pty? _pty;
  StreamSubscription<String>? _outputSub;
  Timer? _cwdDebounce;
  String _currentDirectory;
  int? _exitCode;
  bool _disposed = false;

  /// True while the shell process is alive.
  bool get isRunning => _pty != null && _exitCode == null;

  /// Exit code of the last shell, `null` while running.
  int? get exitCode => _exitCode;

  /// Best known working directory of the shell.
  String get currentDirectory => _currentDirectory;

  /// Short name of the configured shell (e.g. `bash`, `zsh`, `pwsh`).
  String get shellName =>
      p.basename(_shellExecutable()).replaceAll(RegExp(r'\.exe$'), '');

  /// Updates the shell used by the next restart or new tab.
  void setShell(String shell) {
    _configuredShell = shell.trim();
  }

  /// Starts the shell. Safe to call more than once.
  Future<void> start() async {
    if (_pty != null) return;
    await _spawn();
  }

  Future<void> _spawn() async {
    final executable = _shellExecutable();
    final workingDirectory = Directory(_currentDirectory).existsSync()
        ? _currentDirectory
        : defaultHomeDirectory();

    final Pty pty;
    try {
      pty = Pty.start(
        executable,
        arguments: _shellArguments(executable),
        workingDirectory: workingDirectory,
        rows: terminal.viewHeight > 0 ? terminal.viewHeight : 30,
        columns: terminal.viewWidth > 0 ? terminal.viewWidth : 110,
        environment: const {'COLORTERM': 'truecolor'},
      );
    } catch (error) {
      terminal.write('failed to start $executable: $error\r\n');
      _exitCode = -1;
      if (!_disposed) notifyListeners();
      return;
    }

    _pty = pty;
    _exitCode = null;

    _outputSub = pty.output
        .cast<List<int>>()
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen((data) {
          if (_disposed) return;
          terminal.write(data);
          _scheduleCwdRefresh();
        }, onError: (Object _) {});

    unawaited(
      pty.exitCode.then((code) {
        if (_disposed || !identical(_pty, pty)) return;
        _exitCode = code;
        notifyListeners();
      }),
    );

    if (!_disposed) notifyListeners();
    unawaited(resolveCurrentDirectory());
  }

  /// Kills the current shell and starts a fresh one.
  Future<void> restart() async {
    final old = _pty;
    _pty = null;
    _exitCode = null;
    _cwdDebounce?.cancel();
    await _outputSub?.cancel();
    _outputSub = null;
    try {
      old?.kill();
    } catch (_) {}
    if (_disposed) return;
    terminal.write('\r\n');
    await _spawn();
  }

  /// Sends [data] straight to the pty (used by the view for key presses).
  void write(String data) => _onTerminalOutput(data);

  /// Types the command that runs [script] and presses Enter.
  ///
  /// Uses the execution context stored in the entry itself.
  void runScript(ScriptEntry script) {
    if (!isRunning) return;
    final command = buildScriptCommand(
      script,
      script.context,
      windows: Platform.isWindows,
      interpreter: Platform.isWindows
          ? _windowsInterpreterFor(script)
          : (_isExecutable(script.path) ? null : _interpreterFor(script)),
    );
    write('$command\r');
  }

  /// Types a `cd` into the running shell to move it to [path].
  void changeDirectory(String path) {
    if (!isRunning) return;
    final command = Platform.isWindows
        ? "Set-Location -LiteralPath '${path.replaceAll("'", "''")}'"
        : "cd -- '${path.replaceAll("'", r"'\''")}'";
    write('$command\r');
  }

  /// Resolves the live PWD of the shell (Linux/macOS) and caches it.
  ///
  /// On Windows the value comes from OSC 7 emitted by the injected prompt.
  Future<String> resolveCurrentDirectory() async {
    if (Platform.isLinux || Platform.isMacOS) {
      final pid = _pty?.pid;
      if (pid != null) {
        final live = await _readProcessCwd(pid);
        if (live != null &&
            live.isNotEmpty &&
            live != _currentDirectory &&
            !_disposed) {
          _currentDirectory = live;
          notifyListeners();
        }
      }
    }
    return _currentDirectory;
  }

  Future<String?> _readProcessCwd(int pid) async {
    try {
      if (Platform.isLinux) {
        final link = Link('/proc/$pid/cwd');
        if (!link.existsSync()) return null;
        final target = await link.target();
        return target.isEmpty ? null : target;
      }
      if (Platform.isMacOS) {
        final result = await Process.run('lsof', [
          '-a',
          '-p',
          '$pid',
          '-d',
          'cwd',
          '-Fn',
        ]).timeout(const Duration(seconds: 2));
        for (final line in LineSplitter.split(result.stdout.toString())) {
          if (line.startsWith('n') && line.length > 1) return line.substring(1);
        }
      }
    } catch (_) {
      // Fall back to the cached value.
    }
    return null;
  }

  /// After a burst of output (typically a prompt), refresh the shell cwd so
  /// the tab label follows `cd` without polling. Debounced to stay cheap.
  void _scheduleCwdRefresh() {
    if (_disposed || Platform.isWindows) return;
    _cwdDebounce?.cancel();
    _cwdDebounce = Timer(const Duration(milliseconds: 300), () {
      if (!_disposed) unawaited(resolveCurrentDirectory());
    });
  }

  void _onTerminalOutput(String data) {
    final pty = _pty;
    if (pty == null || _exitCode != null) return;
    pty.write(Uint8List.fromList(utf8.encode(data)));
  }

  void _onTerminalResize(
    int width,
    int height,
    int pixelWidth,
    int pixelHeight,
  ) {
    if (width <= 0 || height <= 0) return;
    _pty?.resize(height, width);
  }

  /// Shell integration (OSC 7 `file://host/path`): keeps [currentDirectory]
  /// in sync on every prompt, which is what Windows relies on.
  void _onOsc7(String uri) {
    final path = _pathFromOsc7(uri);
    if (path == null || path.isEmpty || path == _currentDirectory) return;
    _currentDirectory = path;
    if (!_disposed) notifyListeners();
  }

  String? _pathFromOsc7(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return null;
    if (!value.contains('://')) return value;
    try {
      final uri = Uri.parse(value);
      if (uri.scheme != 'file') return null;
      var path = Uri.decodeComponent(uri.path);
      if (Platform.isWindows &&
          path.length >= 3 &&
          path.startsWith('/') &&
          path[2] == ':') {
        path = path.substring(1);
      }
      return path;
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------- shells

  String _shellExecutable() {
    final configured = _configuredShell;
    if (configured.isNotEmpty) {
      final resolved = _resolveConfiguredShell(configured);
      if (resolved != null) return resolved;
    }
    if (Platform.isWindows) {
      return _findExecutable(['pwsh.exe', 'powershell.exe']) ??
          'powershell.exe';
    }
    final shell = Platform.environment['SHELL'];
    if (shell != null && shell.isNotEmpty && File(shell).existsSync()) {
      return shell;
    }
    return Platform.isMacOS ? '/bin/zsh' : '/bin/bash';
  }

  String? _resolveConfiguredShell(String configured) {
    final expanded = expandScriptPath(configured);
    if (File(expanded).existsSync()) return expanded;
    final names = Platform.isWindows && !expanded.toLowerCase().endsWith('.exe')
        ? [expanded, '$expanded.exe']
        : [expanded];
    return _findExecutable(names);
  }

  List<String> _shellArguments(String executable) {
    if (!Platform.isWindows) return const [];
    final name = p.basename(executable).toLowerCase();
    if (name.startsWith('pwsh') || name.startsWith('powershell')) {
      return const ['-NoLogo', '-NoExit', '-Command', _powershellIntegration];
    }
    return const [];
  }

  /// Emits OSC 7 before delegating to the user's original prompt.
  static const String _powershellIntegration =
      r'$global:__ft_prompt = $function:prompt; '
      r'function global:prompt { '
      r'$p = $ExecutionContext.SessionState.Path.CurrentLocation.Path; '
      r"[Console]::Write([char]27 + ']7;file://' + $env:COMPUTERNAME + '/' + "
      r"($p -replace '\\', '/') + [char]27 + '\'); "
      r'& $global:__ft_prompt }';

  String? _findExecutable(List<String> names) {
    final pathVariable = Platform.environment['PATH'] ?? '';
    final separator = Platform.isWindows ? ';' : ':';
    for (final directory in pathVariable.split(separator)) {
      if (directory.isEmpty) continue;
      for (final name in names) {
        final candidate = p.join(directory, name);
        if (File(candidate).existsSync()) return candidate;
      }
    }
    return null;
  }

  bool _isExecutable(String path) {
    if (Platform.isWindows) return true;
    try {
      final mode = File(path).statSync().mode;
      return (mode & 0x49) != 0; // owner | group | other execute bits
    } catch (_) {
      return false;
    }
  }

  String? _readShebang(String path) {
    try {
      final file = File(path).openSync();
      try {
        final bytes = file.readSync(256);
        final firstLine = const LineSplitter()
            .convert(utf8.decode(bytes, allowMalformed: true))
            .first
            .replaceAll('\r', '');
        if (!firstLine.startsWith('#!')) return null;
        final parts = firstLine
            .substring(2)
            .trim()
            .split(RegExp(r'\s+'))
            .where((part) => part.isNotEmpty)
            .toList();
        if (parts.isEmpty) return null;
        var interpreter = parts.first;
        final extraArgs = parts.skip(1).toList();
        if (p.basename(interpreter) == 'env') {
          final cleaned = extraArgs.where((a) => !a.startsWith('-')).toList();
          if (cleaned.isEmpty) return null;
          interpreter = cleaned.removeAt(0);
          return [interpreter, ...cleaned].join(' ');
        }
        return [interpreter, ...extraArgs].join(' ');
      } finally {
        file.closeSync();
      }
    } catch (_) {
      return null;
    }
  }

  /// Interpreter used when a POSIX file is not executable.
  String? _interpreterFor(ScriptEntry script) {
    final shebang = _readShebang(script.path);
    if (shebang != null) return shebang;
    return switch (script.extension) {
      '.sh' => 'sh',
      '.bash' => 'bash',
      '.zsh' => 'zsh',
      '.py' => 'python3',
      '.rb' => 'ruby',
      '.pl' => 'perl',
      '.js' || '.mjs' || '.cjs' => 'node',
      _ => 'sh',
    };
  }

  String? _windowsInterpreterFor(ScriptEntry script) {
    return switch (script.extension) {
      '.py' => 'python',
      '.js' || '.mjs' || '.cjs' => 'node',
      '.pl' => 'perl',
      '.rb' => 'ruby',
      _ => null,
    };
  }

  @override
  void dispose() {
    _disposed = true;
    _cwdDebounce?.cancel();
    _outputSub?.cancel();
    _outputSub = null;
    final pty = _pty;
    _pty = null;
    try {
      pty?.kill();
    } catch (_) {}
    terminal.dispose();
    super.dispose();
  }
}

/// Builds the exact line typed into the shell for [script].
///
/// [interpreter] is `null` when the file should be executed directly
/// (it has the executable bit on POSIX, or a known handler on Windows).
@visibleForTesting
String buildScriptCommand(
  ScriptEntry script,
  RunContext context, {
  required bool windows,
  required String? interpreter,
}) {
  if (windows) {
    final target = _quotePowerShell(script.path);
    final runner = interpreter == null ? '& $target' : '$interpreter $target';
    if (context == RunContext.scriptDirectory) {
      final directory = p.windows.dirname(script.path);
      return 'Set-Location -LiteralPath ${_quotePowerShell(directory)}; '
          '$runner';
    }
    return runner;
  }

  final target = _quotePosix(script.path);
  final runner = interpreter == null ? target : '$interpreter $target';
  if (context == RunContext.scriptDirectory) {
    final directory = p.posix.dirname(script.path);
    return '(cd -- ${_quotePosix(directory)} && $runner)';
  }
  return runner;
}

String _quotePosix(String value) => "'${value.replaceAll("'", r"'\''")}'";

String _quotePowerShell(String value) => "'${value.replaceAll("'", "''")}'";
