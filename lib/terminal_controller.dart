import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart' show SSHSession;
import 'package:flutter/foundation.dart';
import 'package:flutter_pty/flutter_pty.dart';
import 'package:path/path.dart' as p;
import 'package:xterm3/xterm.dart' show Terminal;

import 'script_store.dart';
import 'ssh_session.dart';

/// Owns the [Terminal] emulator and the [Pty] running the real shell.
class TerminalController extends ChangeNotifier {
  TerminalController({
    String? initialDirectory,
    String? shell,
    SshSession? sshSession,
  }) : _currentDirectory = initialDirectory ?? defaultHomeDirectory(),
       _configuredShell = shell?.trim() ?? '',
       _sshSession = sshSession {
    terminal.onOutput = _onTerminalOutput;
    terminal.onResize = _onTerminalResize;
    terminal.onCurrentDirectoryChange = _onOsc7;
  }

  final Terminal terminal = Terminal(maxLines: 5000);
  String _configuredShell;
  SshSession? _sshSession;

  Pty? _pty;
  SSHSession? _sshShell;
  StreamSubscription<String>? _outputSub;
  StreamSubscription<String>? _sshStderrSub;
  Timer? _cwdDebounce;
  String _currentDirectory;
  int? _exitCode;
  bool _disposed = false;

  _SilentCommand? _silentCommand;
  Timer? _silentTimer;
  Future<void> _silentQueue = Future<void>.value();
  int _silentCounter = 0;
  bool _remoteCached = false;
  DateTime _remoteCheckedAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _skipNextPromptRefresh = false;
  Timer? _skipPromptTimer;

  /// Backs off prompt-based `pwd` queries after one times out, which usually
  /// means an interactive program (REPL, pager, editor) holds the input.
  DateTime _promptRefreshBlockedUntil = DateTime.fromMillisecondsSinceEpoch(0);
  bool _suppressNextOutput = false;
  String? _lastPromptText;

  static final RegExp _silentMarkerPattern = RegExp(
    r'__TERMUP_(?:START|END)_[A-Za-z0-9_]+__\r?\n?',
  );

  bool get isDirectSsh => _sshSession != null;

  SshSession? get sshSession => _sshSession;

  /// True while the shell process is alive.
  bool get isRunning {
    if (_sshSession != null) {
      return _sshShell != null && _exitCode == null;
    }
    return _pty != null && _exitCode == null;
  }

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
    if (_sshSession != null) {
      if (_sshShell != null) return;
      await _startSshShell();
      return;
    }
    if (_pty != null) return;
    await _spawn();
  }

  Future<void> attachSshSession(SshSession session, {String? directory}) async {
    if (_disposed) return;
    _sshSession = session;
    if (directory != null && directory.isNotEmpty) {
      _currentDirectory = directory;
    }
    _remoteCached = false;
    _remoteCheckedAt = DateTime.fromMillisecondsSinceEpoch(0);
    _exitCode = null;
    await _outputSub?.cancel();
    _outputSub = null;
    await _sshStderrSub?.cancel();
    _sshStderrSub = null;
    final old = _sshShell;
    _sshShell = null;
    try {
      old?.close();
    } catch (_) {}
    await _startSshShell(initialDirectory: directory);
  }

  Future<void> _startSshShell({String? initialDirectory}) async {
    final session = _sshSession;
    if (session == null) return;
    try {
      final shell = await session.openShell(
        rows: terminal.viewHeight > 0 ? terminal.viewHeight : 30,
        columns: terminal.viewWidth > 0 ? terminal.viewWidth : 110,
      );
      if (_disposed) {
        shell.close();
        return;
      }
      _sshShell = shell;
      _exitCode = null;
      _outputSub = shell.stdout
          .cast<List<int>>()
          .transform(const Utf8Decoder(allowMalformed: true))
          .listen((data) {
            if (_disposed) return;
            _handlePtyOutput(data);
          }, onError: (Object _) {});
      _sshStderrSub = shell.stderr
          .cast<List<int>>()
          .transform(const Utf8Decoder(allowMalformed: true))
          .listen((data) {
            if (_disposed) return;
            _handlePtyOutput(data);
          }, onError: (Object _) {});
      unawaited(
        shell.done.then((_) {
          if (_disposed || !identical(_sshShell, shell)) return;
          _sshShell = null;
          _exitCode = shell.exitCode ?? -1;
          notifyListeners();
        }),
      );
      if (initialDirectory != null && initialDirectory.isNotEmpty) {
        _currentDirectory = initialDirectory;
        changeDirectory(initialDirectory);
      }
      if (!_disposed) notifyListeners();
      unawaited(resolveCurrentDirectory());
    } catch (error) {
      terminal.write('Não foi possível iniciar o shell SSH: $error\r\n');
      _exitCode = -1;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _spawn() async {
    final executable = _shellExecutable();
    if (!Directory(_currentDirectory).existsSync()) {
      _currentDirectory = defaultHomeDirectory();
    }
    final workingDirectory = _currentDirectory;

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
          _handlePtyOutput(data);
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
  ///
  /// When [directory] is given, the new shell starts there (falling back to
  /// home if the path does not exist locally).
  Future<void> restart({String? directory}) async {
    if (directory != null && directory.isNotEmpty) {
      _currentDirectory = directory;
    }
    if (_sshSession != null) {
      _cancelSilent();
      final old = _sshShell;
      _sshShell = null;
      _exitCode = null;
      _remoteCached = false;
      _remoteCheckedAt = DateTime.fromMillisecondsSinceEpoch(0);
      _cwdDebounce?.cancel();
      await _outputSub?.cancel();
      _outputSub = null;
      await _sshStderrSub?.cancel();
      _sshStderrSub = null;
      try {
        old?.close();
      } catch (_) {}
      if (_disposed) return;
      terminal.write('\r\n');
      await _startSshShell(initialDirectory: directory ?? _currentDirectory);
      return;
    }
    _cancelSilent();
    final old = _pty;
    _pty = null;
    _exitCode = null;
    _remoteCached = false;
    _remoteCheckedAt = DateTime.fromMillisecondsSinceEpoch(0);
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

  /// Sends the local script contents to the current (possibly SSH) shell,
  /// writes them to a temporary remote file, runs it in the remote cwd and
  /// removes the file afterwards.
  Future<bool> runScriptRemote(ScriptEntry script) async {
    if (!isRunning) return false;

    final List<int> bytes;
    try {
      bytes = await File(script.path).readAsBytes();
    } catch (_) {
      return false;
    }

    final extension = script.extension.isEmpty ? '.sh' : script.extension;
    final remotePath = p.posix.join(
      '/tmp',
      'termup-${DateTime.now().microsecondsSinceEpoch}$extension',
    );
    final target = _quotePosix(remotePath);
    final directSsh = _sshSession;
    if (directSsh != null) {
      try {
        await directSsh.writeFileBytes(remotePath, Uint8List.fromList(bytes));
      } catch (_) {
        return false;
      }
      final interpreter = _remoteInterpreterFor(script);
      final env = _posixEnvPrefix(script.environment);
      write(' $env$interpreter $target; rm -f $target\r');
      return true;
    }
    final encoded = base64Encode(bytes);
    final written = await runShellCommand(
      "printf '%s' '$encoded' | "
      "(base64 -d 2>/dev/null || base64 -D) > $target && "
      "printf '__TERMUP_WRITE_OK__'",
      hideTrailingPrompt: true,
    );
    if (written == null || !written.contains('__TERMUP_WRITE_OK__')) {
      return false;
    }

    final interpreter = _remoteInterpreterFor(script);
    final env = _posixEnvPrefix(script.environment);
    write(" $env$interpreter $target; rm -f $target\r");
    return true;
  }

  String _remoteInterpreterFor(ScriptEntry script) {
    return switch (script.extension) {
      '.sh' => 'sh',
      '.bash' => 'bash',
      '.zsh' => 'zsh',
      '.py' => 'python3',
      '.rb' => 'ruby',
      '.pl' => 'perl',
      '.js' || '.mjs' || '.cjs' => 'node',
      _ => _readShebang(script.path) ?? 'sh',
    };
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
  Future<String> resolveCurrentDirectory({
    bool forceRemoteCheck = false,
  }) async {
    if (_sshSession != null) return _currentDirectory;
    if (await isRemoteShell(force: forceRemoteCheck)) {
      return _currentDirectory;
    }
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

  /// Returns true when the local shell is waiting on an interactive SSH-like
  /// client. In that case the pty is talking to the remote shell, so local
  /// /proc paths and dart:io file access do not reflect the session.
  Future<bool> isRemoteShell({bool force = false}) async {
    if (_sshSession != null) {
      _remoteCached = true;
      _remoteCheckedAt = DateTime.now();
      return true;
    }
    if (Platform.environment['TERMUP_FORCE_SHELL_FILES'] == '1') {
      _remoteCached = true;
      _remoteCheckedAt = DateTime.now();
      return true;
    }
    if (!Platform.isLinux) return false;
    final now = DateTime.now();
    if (!force &&
        now.difference(_remoteCheckedAt) < const Duration(seconds: 2)) {
      return _remoteCached;
    }
    _remoteCheckedAt = now;
    final pid = _pty?.pid;
    if (pid == null) {
      _remoteCached = false;
      return false;
    }
    _remoteCached = await _hasRemoteChild(pid, 2);
    return _remoteCached;
  }

  Future<bool> _hasRemoteChild(int pid, int depth) async {
    if (depth < 0) return false;
    const remoteNames = {'ssh', 'autossh', 'mosh', 'telnet'};
    try {
      final file = File('/proc/$pid/task/$pid/children');
      if (!await file.exists()) return false;
      final raw = (await file.readAsString()).trim();
      if (raw.isEmpty) return false;
      for (final value in raw.split(RegExp(r'\s+'))) {
        final child = int.tryParse(value);
        if (child == null) continue;
        try {
          final comm = (await File('/proc/$child/comm').readAsString()).trim();
          if (remoteNames.contains(comm)) return true;
        } catch (_) {}
        if (await _hasRemoteChild(child, depth - 1)) return true;
      }
    } catch (_) {}
    return false;
  }

  /// Queries `pwd` inside the shell and updates the cached directory.
  Future<String?> resolveCurrentDirectoryFromShell() async {
    if (!await isRemoteShell(force: true)) return null;
    final output = await _runInteractiveShellCommand(
      'pwd -P',
      hideTrailingPrompt: true,
    );
    final value = output?.trim();
    if (value == null || value.isEmpty) return null;
    if (value != _currentDirectory && !_disposed) {
      _currentDirectory = value;
      notifyListeners();
    }
    return value;
  }

  /// Lists [path] through the shell. This works for local and SSH sessions.
  Future<List<ShellDirectoryEntry>?> listShellDirectory(String path) async {
    final ssh = _sshSession;
    if (ssh != null) {
      try {
        final names = await ssh.listDirectory(path);
        final entries = <ShellDirectoryEntry>[];
        for (final item in names) {
          final name = item.filename;
          if (name.isEmpty || name == '.' || name == '..') continue;
          var attrs = item.attr;
          if (attrs.isSymbolicLink) {
            try {
              attrs = await ssh.stat(p.posix.join(path, name));
            } catch (_) {}
          }
          final modified = attrs.modifyTime;
          entries.add(
            ShellDirectoryEntry(
              name: name,
              isDirectory: attrs.isDirectory,
              modified: modified == null
                  ? null
                  : DateTime.fromMillisecondsSinceEpoch(modified * 1000),
            ),
          );
        }
        entries.sort((a, b) {
          if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
        return entries;
      } catch (_) {
        // SFTP blocked: fall back to listing through the interactive shell.
      }
    }
    if (!await isRemoteShell()) return null;
    final quoted = _quotePosix(path);
    const script =
        'cd -- "\$1" 2>/dev/null && '
        'for entry in * .[!.]* ..?*; do '
        '[ -e "\$entry" ] || continue; '
        'kind=f; [ -d "\$entry" ] && kind=d; '
        'ts=\$(stat -c "%Y" "./\$entry" 2>/dev/null) '
        '|| ts=\$(stat -f "%m" "./\$entry" 2>/dev/null); '
        'printf "%s:%s:%s\\n" "\$kind" "\${ts:-0}" "\$entry"; '
        'done';
    final command = "sh -c '$script' sh $quoted";
    final output = await runShellCommand(command, hideTrailingPrompt: true);
    if (output == null) return null;

    final entries = <ShellDirectoryEntry>[];
    for (var line in output.split('\n')) {
      if (line.endsWith('\r')) {
        line = line.substring(0, line.length - 1);
      }
      if (line.length < 4) continue;
      final isDirectory = line.startsWith('d:');
      if (!isDirectory && !line.startsWith('f:')) continue;
      final rest = line.substring(2);
      final separator = rest.indexOf(':');
      if (separator < 0) continue;
      final stamp = int.tryParse(rest.substring(0, separator));
      final name = rest.substring(separator + 1);
      if (name.isEmpty) continue;
      entries.add(
        ShellDirectoryEntry(
          name: name,
          isDirectory: isDirectory,
          modified: stamp == null || stamp <= 0
              ? null
              : DateTime.fromMillisecondsSinceEpoch(stamp * 1000),
        ),
      );
    }
    entries.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return entries;
  }

  /// Reads metadata for [path] inside the shell using GNU or BSD stat.
  Future<ShellFileInfo?> statShellPath(String path) async {
    final ssh = _sshSession;
    if (ssh != null) {
      try {
        final attrs = await ssh.stat(path);
        final modified = attrs.modifyTime;
        return ShellFileInfo(
          size: attrs.size ?? 0,
          modified: modified == null
              ? DateTime.fromMillisecondsSinceEpoch(0)
              : DateTime.fromMillisecondsSinceEpoch(modified * 1000),
          mode: (attrs.mode?.value ?? 0) & 0xFFF,
          isDirectory: attrs.isDirectory,
        );
      } catch (_) {
        // SFTP blocked: fall back to stat through the interactive shell.
      }
    }
    const script =
        'if stat -c "%F|%s|%Y|%a" "\$1" >/dev/null 2>&1; then '
        'stat -c "%F|%s|%Y|%a" "\$1"; '
        'else '
        'stat -f "%HT|%z|%m|%Lp" "\$1"; '
        'fi';
    final output = await runShellCommand(
      "sh -c '$script' sh ${_quotePosix(path)}",
      hideTrailingPrompt: true,
    );
    if (output == null) return null;
    final parts = output.trim().split('|');
    if (parts.length < 4) return null;
    final size = int.tryParse(parts[1].trim());
    final modified = int.tryParse(parts[2].trim());
    final mode = int.tryParse(parts[3].trim(), radix: 8);
    if (size == null || modified == null || mode == null) return null;
    return ShellFileInfo(
      size: size,
      modified: DateTime.fromMillisecondsSinceEpoch(modified * 1000),
      mode: mode,
      isDirectory: parts[0].toLowerCase().contains('directory'),
    );
  }

  Future<bool> shellPathExists(String path) async {
    final ssh = _sshSession;
    if (ssh != null) {
      try {
        return await ssh.exists(path);
      } catch (_) {
        // SFTP blocked: fall back to the interactive shell.
      }
    }
    const script = 'if [ -e "\$1" ]; then printf 1; fi';
    final output = await _runInteractiveShellCommand(
      "sh -c '$script' sh ${_quotePosix(path)}",
      hideTrailingPrompt: true,
    );
    return output?.trim() == '1';
  }

  Future<bool> renameShellPath(String oldPath, String newPath) async {
    final ssh = _sshSession;
    if (ssh != null) {
      try {
        await ssh.rename(oldPath, newPath);
        return true;
      } catch (_) {
        // SFTP blocked: fall back to the interactive shell.
      }
    }
    return _runShellOperation(
      'mv ${_quotePosix(oldPath)} ${_quotePosix(newPath)}',
    );
  }

  Future<bool> chmodShellPath(String path, int mode) async {
    final ssh = _sshSession;
    if (ssh != null) {
      try {
        await ssh.chmod(path, mode);
        return true;
      } catch (_) {
        // SFTP blocked: fall back to the interactive shell.
      }
    }
    final octal = (mode & 0xFFF).toRadixString(8).padLeft(3, '0');
    return _runShellOperation('chmod $octal ${_quotePosix(path)}');
  }

  Future<bool> deleteShellPath(String path, {required bool isDirectory}) async {
    final ssh = _sshSession;
    if (ssh != null) {
      try {
        if (isDirectory) {
          await ssh.rmdir(path);
        } else {
          await ssh.remove(path);
        }
        return true;
      } catch (_) {
        // SFTP blocked: fall back to the interactive shell.
      }
    }
    final command = isDirectory ? 'rmdir' : 'rm -f';
    return _runShellOperation('$command ${_quotePosix(path)}');
  }

  Future<bool> createShellDirectory(String path) async {
    final ssh = _sshSession;
    if (ssh != null) {
      try {
        await ssh.createDirectory(path);
        return true;
      } catch (_) {
        // SFTP blocked: fall back to the interactive shell.
      }
    }
    const marker = '__TERMUP_CREATE_OK__';
    final output = await _runInteractiveShellCommand(
      'mkdir -- ${_quotePosix(path)} && printf "$marker"',
      hideTrailingPrompt: true,
    );
    return output != null && output.contains(marker);
  }

  Future<bool> createShellFile(String path) async {
    final ssh = _sshSession;
    if (ssh != null) {
      try {
        await ssh.createFile(path);
        return true;
      } catch (_) {
        // SFTP blocked: fall back to the interactive shell.
      }
    }
    const marker = '__TERMUP_CREATE_OK__';
    final output = await _runInteractiveShellCommand(
      'touch -- ${_quotePosix(path)} && printf "$marker"',
      hideTrailingPrompt: true,
    );
    return output != null && output.contains(marker);
  }

  Future<bool> createShellLink(String target, String path) async {
    final ssh = _sshSession;
    if (ssh != null) {
      try {
        await ssh.createLink(target, path);
        return true;
      } catch (_) {
        // SFTP blocked: fall back to the interactive shell.
      }
    }
    const marker = '__TERMUP_CREATE_OK__';
    final output = await _runInteractiveShellCommand(
      'ln -s -- ${_quotePosix(target)} ${_quotePosix(path)} '
      '&& printf "$marker"',
      hideTrailingPrompt: true,
    );
    return output != null && output.contains(marker);
  }

  Future<Uint8List> readRemoteFileBytes(
    String path, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final ssh = _sshSession;
    if (ssh != null) {
      try {
        return await ssh.readFileBytes(path, timeout: timeout);
      } catch (_) {
        // SFTP blocked: fall back to base64 through the interactive shell.
      }
    }
    final output = await runShellCommand(
      'base64 < ${_quotePosix(path)}',
      hideTrailingPrompt: true,
      timeout: timeout,
    );
    if (output == null) throw StateError('read failed');
    final encoded = output.replaceAll(RegExp(r'\s'), '');
    return encoded.isEmpty ? Uint8List(0) : base64Decode(encoded);
  }

  Future<void> writeRemoteTextFile(
    String path,
    String content, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final ssh = _sshSession;
    if (ssh != null) {
      try {
        await ssh.writeFileBytes(
          path,
          Uint8List.fromList(utf8.encode(content)),
          timeout: timeout,
        );
        return;
      } catch (_) {
        // SFTP blocked: fall back to base64 through the interactive shell.
      }
    }
    const marker = '__TERMUP_WRITE_OK__';
    final encoded = base64Encode(utf8.encode(content));
    final output = await runShellCommand(
      "printf '%s' '$encoded' | base64 -d > ${_quotePosix(path)} "
      "&& printf '$marker'",
      hideTrailingPrompt: true,
      timeout: timeout,
    );
    if (output == null || !output.contains(marker)) {
      throw StateError('write failed');
    }
  }

  Future<bool> _runShellOperation(String operation) async {
    final output = await runShellCommand(
      "$operation && printf '__TERMUP_OP_OK__'",
      hideTrailingPrompt: true,
    );
    return output != null && output.contains('__TERMUP_OP_OK__');
  }

  /// Runs [command] inside the shell without leaving its output in the
  /// terminal view. Used for file listing and cwd queries over SSH.
  Future<String?> runShellCommand(
    String command, {
    Duration timeout = const Duration(seconds: 8),
    bool hideTrailingPrompt = false,
  }) async {
    final ssh = _sshSession;
    if (ssh != null) {
      SshCommandResult? rejected;
      try {
        final result = await ssh.runCommand(command, timeout: timeout);
        if (result.exitCode == 0) return result.output;
        // Some servers answer rejected exec requests with exit code 1 and a
        // refusal message instead of closing the channel.
        if (!isRunning) return result.output;
        rejected = result;
      } catch (_) {
        // Exec blocked: fall back to typing the command in the open shell.
        if (!isRunning) return null;
      }
      final fallback = await _runInteractiveShellCommand(
        command,
        timeout: timeout,
        hideTrailingPrompt: hideTrailingPrompt,
      );
      return fallback ?? rejected?.output;
    }
    return _runInteractiveShellCommand(
      command,
      timeout: timeout,
      hideTrailingPrompt: hideTrailingPrompt,
    );
  }

  Future<String?> _runInteractiveShellCommand(
    String command, {
    Duration timeout = const Duration(seconds: 8),
    bool hideTrailingPrompt = false,
  }) {
    final completer = Completer<String?>();
    _silentQueue = _silentQueue
        .then((_) async {
          final result = await _runSilentShellCommand(
            command,
            timeout,
            hideTrailingPrompt: hideTrailingPrompt,
          );
          if (!completer.isCompleted) completer.complete(result);
        })
        .catchError((Object _) {
          if (!completer.isCompleted) completer.complete(null);
        });
    return completer.future;
  }

  Future<String?> _runSilentShellCommand(
    String command,
    Duration timeout, {
    bool hideTrailingPrompt = false,
  }) async {
    if (_disposed || !isRunning) return null;
    final token =
        '${DateTime.now().microsecondsSinceEpoch}_${_silentCounter++}';
    const startPrefix = '__TERMUP_START_';
    const endPrefix = '__TERMUP_END_';
    final suffix = '${token}__';
    final startMarker = '$startPrefix$suffix';
    final endMarker = '$endPrefix$suffix';
    final silent = _SilentCommand(
      startMarker: startMarker,
      endMarker: endMarker,
      hideTrailingPrompt: hideTrailingPrompt,
    );
    _silentCommand = silent;
    silent.completer = Completer<String?>();
    _silentTimer = Timer(timeout, _cancelSilent);
    try {
      // Split the marker in the printed command so the shell's own echo of
      // the command line does not contain the full marker by accident.
      // Leading space lets shells configured with ignorespace keep the
      // internal command out of history.
      write(
        " printf '\\n%s%s\\n' '$startPrefix' '$suffix'; "
        "{ $command ; } ; "
        "printf '\\n%s%s\\n' '$endPrefix' '$suffix'\r",
      );
    } catch (_) {
      _cancelSilent();
    }
    return silent.completer.future;
  }

  void _handlePtyOutput(String data) {
    final silent = _silentCommand;
    if (silent != null) {
      silent.buffer.write(data);
      final text = silent.buffer.toString();
      final endIndex = text.lastIndexOf(silent.endMarker);
      if (endIndex == -1) return;
      final startIndex = text.lastIndexOf(silent.startMarker, endIndex);
      final payload = (startIndex != -1 && startIndex < endIndex)
          ? text
                .substring(startIndex + silent.startMarker.length, endIndex)
                .trim()
          : '';
      final trailing = text.substring(endIndex + silent.endMarker.length);
      _finishSilent(
        payload,
        trailing: silent.hideTrailingPrompt ? null : trailing,
      );
      return;
    }

    if (_suppressNextOutput) {
      final cleaned = data.replaceAll(_silentMarkerPattern, '');
      if (cleaned.trim().isEmpty) return;
      _suppressNextOutput = false;
      return;
    }
    final clean = data.replaceAll(_silentMarkerPattern, '');
    if (clean.isNotEmpty) terminal.write(clean);
    _scheduleCwdRefresh();
  }

  void _finishSilent(String? result, {String? trailing}) {
    final silent = _silentCommand;
    if (silent == null) return;
    _silentCommand = null;
    _silentTimer?.cancel();
    _silentTimer = null;
    if (!silent.completer.isCompleted) silent.completer.complete(result);
    if (silent.hideTrailingPrompt) {
      _suppressNextOutput = true;
    } else if (trailing != null && trailing.isNotEmpty) {
      terminal.write(trailing);
    }
  }

  void _cancelSilent() {
    _finishSilent(null);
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
      if (!_disposed) unawaited(_refreshCwdFromPrompt());
    });
  }

  /// After each prompt, asks the shell for `pwd` and updates the title/state
  /// when the directory changed. This covers manual `cd`, SSH connect/exit and
  /// scripts that change the shell state.
  Future<void> _refreshCwdFromPrompt() async {
    if (_disposed || _silentCommand != null) return;
    if (DateTime.now().isBefore(_promptRefreshBlockedUntil)) return;
    if (!await isRemoteShell(force: true)) {
      await resolveCurrentDirectory();
      return;
    }

    if (_skipNextPromptRefresh) {
      _skipNextPromptRefresh = false;
      _skipPromptTimer?.cancel();
      _skipPromptTimer = null;
      return;
    }
    final prompt = _currentPromptText();
    if (prompt == null || prompt == _lastPromptText) return;
    _lastPromptText = prompt;

    final output = await _runInteractiveShellCommand(
      'pwd -P',
      hideTrailingPrompt: true,
    );
    _skipNextPromptRefresh = true;
    _skipPromptTimer?.cancel();
    _skipPromptTimer = Timer(const Duration(milliseconds: 600), () {
      _skipNextPromptRefresh = false;
    });

    if (output == null) {
      // The query never reached a shell prompt. Do not keep typing into
      // whatever program is in the foreground.
      _promptRefreshBlockedUntil = DateTime.now().add(
        const Duration(seconds: 20),
      );
      return;
    }

    final value = output.trim();
    if (_disposed) return;
    if (value.isNotEmpty && value != _currentDirectory) {
      _currentDirectory = value;
      notifyListeners();
    }
  }

  /// Best-effort shell prompt detection.
  ///
  /// REPLs also end lines with `>` or `#` (irb, rails console, node, psql), so
  /// checking only the last character types `pwd` into those programs. This
  /// accepts prompts that actually look like a shell prompt.
  String? _currentPromptText() {
    final buffer = terminal.buffer;
    for (var y = buffer.absoluteCursorY; y >= 0; y--) {
      final text = buffer.lines[y].getText().trimRight();
      if (text.isEmpty) continue;
      return detectShellPrompt(text);
    }
    return null;
  }

  void _onTerminalOutput(String data) {
    if (_sshSession != null) {
      final shell = _sshShell;
      if (shell == null || _exitCode != null) return;
      shell.write(Uint8List.fromList(utf8.encode(data)));
      return;
    }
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
    if (_sshSession != null) {
      _sshShell?.resizeTerminal(width, height, pixelWidth, pixelHeight);
      return;
    }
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
    _cancelSilent();
    _silentTimer?.cancel();
    _cwdDebounce?.cancel();
    _outputSub?.cancel();
    _outputSub = null;
    _sshStderrSub?.cancel();
    _sshStderrSub = null;
    final pty = _pty;
    _pty = null;
    try {
      pty?.kill();
    } catch (_) {}
    final sshShell = _sshShell;
    _sshShell = null;
    try {
      sshShell?.close();
    } catch (_) {}
    terminal.dispose();
    super.dispose();
  }
}

class ShellDirectoryEntry {
  const ShellDirectoryEntry({
    required this.name,
    required this.isDirectory,
    this.modified,
  });

  final String name;
  final bool isDirectory;

  /// Last modification time, when the shell could report it.
  final DateTime? modified;
}

class ShellFileInfo {
  const ShellFileInfo({
    required this.size,
    required this.modified,
    required this.mode,
    required this.isDirectory,
  });

  final int size;
  final DateTime modified;
  final int mode;
  final bool isDirectory;
}

class _SilentCommand {
  _SilentCommand({
    required this.startMarker,
    required this.endMarker,
    required this.hideTrailingPrompt,
  });

  final String startMarker;
  final String endMarker;
  final bool hideTrailingPrompt;
  final StringBuffer buffer = StringBuffer();
  late Completer<String?> completer;
}

/// Returns [text] when it looks like a shell prompt, or `null` otherwise.
///
/// The cwd polling types `pwd` into the session, so REPL prompts
/// (`1.9.3-p551 :001 >`, `db=#`, `>>>`) must not be mistaken for a shell.
@visibleForTesting
String? detectShellPrompt(String text) {
  final line = text.trimRight();
  if (line.isEmpty) return null;

  final marker = line.substring(line.length - 1);
  final stem = line.substring(0, line.length - 1).trimRight();

  switch (marker) {
    case r'$':
    case '%':
    case '❯':
    case 'λ':
      return line;
    case '#':
      // psql/mysql prompts: `db=#`, `(idle)=#`, `db-#`.
      if (stem.endsWith('=') || stem.endsWith('-') || stem.endsWith('(')) {
        return null;
      }
      return line;
    case '>':
      // Rails console/irb, node and python also end with `>`. Fish/zsh
      // prompts do too, but usually carry host/path context.
      if (stem.contains('@') || stem.contains('/') || stem.contains('~')) {
        return line;
      }
      return null;
    default:
      return null;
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
    final env = _powerShellEnvPrefix(script.environment);
    if (context == RunContext.scriptDirectory) {
      final directory = p.windows.dirname(script.path);
      return '${env}Set-Location -LiteralPath ${_quotePowerShell(directory)}; '
          '$runner';
    }
    return '$env$runner';
  }

  final target = _quotePosix(script.path);
  final runner = interpreter == null ? target : '$interpreter $target';
  final env = _posixEnvPrefix(script.environment);
  if (context == RunContext.scriptDirectory) {
    final directory = p.posix.dirname(script.path);
    return '(cd -- ${_quotePosix(directory)} && $env$runner)';
  }
  return '$env$runner';
}

String _posixEnvPrefix(Map<String, String> environment) {
  final assignments = <String>[];
  environment.forEach((key, value) {
    if (!isValidEnvName(key)) return;
    assignments.add('$key=${_quotePosix(value)}');
  });
  if (assignments.isEmpty) return '';
  return '${assignments.join(' ')} ';
}

String _powerShellEnvPrefix(Map<String, String> environment) {
  final assignments = <String>[];
  environment.forEach((key, value) {
    if (!isValidEnvName(key)) return;
    assignments.add('\$env:$key = ${_quotePowerShell(value)}');
  });
  if (assignments.isEmpty) return '';
  return '${assignments.join('; ')}; ';
}

String _quotePosix(String value) => "'${value.replaceAll("'", r"'\''")}'";

String _quotePowerShell(String value) => "'${value.replaceAll("'", "''")}'";
