import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'script_store.dart';
import 'terminal_themes.dart';

/// Path of the persisted app settings.
String defaultSettingsPath() =>
    p.join(defaultConfigDirectory(), 'settings.json');

/// Terminal appearance and shell configuration.
@immutable
class TerminalSettings {
  const TerminalSettings({
    this.colorScheme = defaultTerminalColorScheme,
    this.fontFamily = 'monospace',
    this.fontSize = 16,
    this.shell = '',
  });

  final String colorScheme;
  final String fontFamily;
  final double fontSize;

  /// Empty means "use the platform default shell".
  final String shell;

  TerminalSettings normalized() {
    final family = fontFamily.trim();
    final requestedShell = shell.trim();
    return TerminalSettings(
      colorScheme: terminalThemePreset(colorScheme).id,
      fontFamily: family.isEmpty ? 'monospace' : family,
      fontSize: fontSize.clamp(10, 32).toDouble(),
      shell: requestedShell.isEmpty ? '' : expandScriptPath(requestedShell),
    );
  }

  TerminalSettings copyWith({
    String? colorScheme,
    String? fontFamily,
    double? fontSize,
    String? shell,
  }) {
    return TerminalSettings(
      colorScheme: colorScheme ?? this.colorScheme,
      fontFamily: fontFamily ?? this.fontFamily,
      fontSize: fontSize ?? this.fontSize,
      shell: shell ?? this.shell,
    );
  }

  Map<String, Object?> toJson() => {
    'colorScheme': colorScheme,
    'fontFamily': fontFamily,
    'fontSize': fontSize,
    'shell': shell,
  };

  static TerminalSettings fromJson(Object? raw) {
    if (raw is! Map) return const TerminalSettings();
    final scheme = raw['colorScheme'];
    final family = raw['fontFamily'];
    final size = raw['fontSize'];
    final shell = raw['shell'];
    return TerminalSettings(
      colorScheme: scheme is String ? scheme : defaultTerminalColorScheme,
      fontFamily: family is String ? family : 'monospace',
      fontSize: size is num ? size.toDouble() : 16,
      shell: shell is String ? shell : '',
    ).normalized();
  }

  @override
  bool operator ==(Object other) =>
      other is TerminalSettings &&
      other.colorScheme == colorScheme &&
      other.fontFamily == fontFamily &&
      other.fontSize == fontSize &&
      other.shell == shell;

  @override
  int get hashCode => Object.hash(colorScheme, fontFamily, fontSize, shell);
}

/// Everything persisted in `<config>/termup/settings.json`.
@immutable
class TermupSettings {
  const TermupSettings({this.terminal = const TerminalSettings()});

  final TerminalSettings terminal;

  TermupSettings normalized() =>
      TermupSettings(terminal: terminal.normalized());

  TermupSettings copyWith({TerminalSettings? terminal}) =>
      TermupSettings(terminal: terminal ?? this.terminal);

  Map<String, Object?> toJson() => {
    'version': 1,
    'terminal': terminal.toJson(),
  };

  static TermupSettings fromJson(Object? raw) {
    if (raw is! Map) return const TermupSettings();
    return TermupSettings(
      terminal: TerminalSettings.fromJson(raw['terminal']),
    ).normalized();
  }

  @override
  bool operator ==(Object other) =>
      other is TermupSettings && other.terminal == terminal;

  @override
  int get hashCode => terminal.hashCode;
}

/// Loads and persists the app settings as JSON.
class SettingsStore extends ChangeNotifier {
  SettingsStore({String? filePath})
    : _file = File(filePath ?? defaultSettingsPath());

  final File _file;

  TermupSettings _settings = const TermupSettings();
  bool _loaded = false;
  String? _error;
  Future<void>? _pending;

  TermupSettings get settings => _settings;
  bool get isLoaded => _loaded;
  String? get error => _error;
  String get filePath => _file.path;

  Future<void> load() {
    final pending = _pending;
    if (pending != null) return pending;
    late final Future<void> future;
    future = _load().whenComplete(() {
      if (identical(_pending, future)) _pending = null;
    });
    _pending = future;
    return future;
  }

  Future<void> _load() async {
    try {
      if (await _file.exists()) {
        final decoded = jsonDecode(await _file.readAsString());
        _settings = TermupSettings.fromJson(decoded);
      } else {
        _settings = const TermupSettings();
      }
      _error = null;
    } catch (_) {
      _settings = const TermupSettings();
      _error = 'não foi possível ler ${_file.path}';
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> save(TermupSettings settings) async {
    _settings = settings.normalized();
    _error = null;
    try {
      await _persist();
    } catch (_) {
      _error = 'não foi possível salvar ${_file.path}';
    }
    notifyListeners();
  }

  Future<void> _persist() async {
    await _file.parent.create(recursive: true);
    final temporary = File('${_file.path}.tmp');
    await temporary.writeAsString(
      '${const JsonEncoder.withIndent('  ').convert(_settings.toJson())}\n',
    );
    await temporary.rename(_file.path);
  }
}
