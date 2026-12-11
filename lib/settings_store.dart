import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'font_store.dart';
import 'interface_theme.dart';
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
    this.importedFonts = const [],
  });

  final String colorScheme;
  final String fontFamily;
  final double fontSize;

  /// Empty means "use the platform default shell".
  final String shell;

  /// Fonts imported by the user, loaded at startup with [loadImportedFonts].
  final List<ImportedFont> importedFonts;

  TerminalSettings normalized() {
    final family = fontFamily.trim();
    final requestedShell = shell.trim();
    return TerminalSettings(
      colorScheme: terminalThemePreset(colorScheme).id,
      fontFamily: family.isEmpty ? 'monospace' : family,
      fontSize: fontSize.clamp(10, 32).toDouble(),
      shell: requestedShell.isEmpty ? '' : expandScriptPath(requestedShell),
      importedFonts: importedFonts,
    );
  }

  TerminalSettings copyWith({
    String? colorScheme,
    String? fontFamily,
    double? fontSize,
    String? shell,
    List<ImportedFont>? importedFonts,
  }) {
    return TerminalSettings(
      colorScheme: colorScheme ?? this.colorScheme,
      fontFamily: fontFamily ?? this.fontFamily,
      fontSize: fontSize ?? this.fontSize,
      shell: shell ?? this.shell,
      importedFonts: importedFonts ?? this.importedFonts,
    );
  }

  Map<String, Object?> toJson() => {
    'colorScheme': colorScheme,
    'fontFamily': fontFamily,
    'fontSize': fontSize,
    'shell': shell,
    'importedFonts': [for (final font in importedFonts) font.toJson()],
  };

  static TerminalSettings fromJson(Object? raw) {
    if (raw is! Map) return const TerminalSettings();
    final scheme = raw['colorScheme'];
    final family = raw['fontFamily'];
    final size = raw['fontSize'];
    final shell = raw['shell'];
    final fontsRaw = raw['importedFonts'];
    final fonts = <ImportedFont>[];
    if (fontsRaw is List) {
      final seen = <String>{};
      for (final item in fontsRaw) {
        final font = ImportedFont.fromJson(item);
        if (font != null && seen.add(font.family)) fonts.add(font);
      }
    }
    return TerminalSettings(
      colorScheme: scheme is String ? scheme : defaultTerminalColorScheme,
      fontFamily: family is String ? family : 'monospace',
      fontSize: size is num ? size.toDouble() : 16,
      shell: shell is String ? shell : '',
      importedFonts: fonts,
    ).normalized();
  }

  @override
  bool operator ==(Object other) =>
      other is TerminalSettings &&
      other.colorScheme == colorScheme &&
      other.fontFamily == fontFamily &&
      other.fontSize == fontSize &&
      other.shell == shell &&
      listEquals(other.importedFonts, importedFonts);

  @override
  int get hashCode => Object.hash(
    colorScheme,
    fontFamily,
    fontSize,
    shell,
    Object.hashAll(importedFonts),
  );
}

/// Interface palette selection, including an imported JSON theme.
@immutable
class InterfaceSettings {
  const InterfaceSettings({this.themeId = 'dark', this.customTheme});

  /// `dark`, `light` or `custom`.
  final String themeId;

  /// Colors imported by the user; kept even when another theme is selected.
  final InterfaceTheme? customTheme;

  InterfaceSettings normalized() {
    var id = switch (themeId) {
      'light' => 'light',
      'custom' => 'custom',
      _ => 'dark',
    };
    if (id == 'custom' && customTheme == null) id = 'dark';
    return InterfaceSettings(themeId: id, customTheme: customTheme);
  }

  InterfaceSettings copyWith({String? themeId, InterfaceTheme? customTheme}) {
    return InterfaceSettings(
      themeId: themeId ?? this.themeId,
      customTheme: customTheme ?? this.customTheme,
    );
  }

  Map<String, Object?> toJson() => {
    'theme': themeId,
    if (customTheme != null) 'custom': customTheme!.toJson(),
  };

  static InterfaceSettings fromJson(Object? raw) {
    if (raw is! Map) return const InterfaceSettings();
    InterfaceTheme? custom;
    final customRaw = raw['custom'];
    if (customRaw is Map) {
      try {
        custom = InterfaceTheme.fromJson(
          customRaw,
          fallbackId: 'custom',
          fallbackName: 'Importado',
        );
      } catch (_) {
        custom = null;
      }
    }
    final theme = raw['theme'];
    return InterfaceSettings(
      themeId: theme is String ? theme : 'dark',
      customTheme: custom,
    ).normalized();
  }

  @override
  bool operator ==(Object other) =>
      other is InterfaceSettings &&
      other.themeId == themeId &&
      other.customTheme == customTheme;

  @override
  int get hashCode => Object.hash(themeId, customTheme);
}

/// Everything persisted in `<config>/termup/settings.json`.
@immutable
class TermupSettings {
  const TermupSettings({
    this.terminal = const TerminalSettings(),
    this.interface = const InterfaceSettings(),
  });

  final TerminalSettings terminal;
  final InterfaceSettings interface;

  TermupSettings normalized() => TermupSettings(
    terminal: terminal.normalized(),
    interface: interface.normalized(),
  );

  TermupSettings copyWith({
    TerminalSettings? terminal,
    InterfaceSettings? interface,
  }) {
    return TermupSettings(
      terminal: terminal ?? this.terminal,
      interface: interface ?? this.interface,
    );
  }

  Map<String, Object?> toJson() => {
    'version': 1,
    'terminal': terminal.toJson(),
    'interface': interface.toJson(),
  };

  static TermupSettings fromJson(Object? raw) {
    if (raw is! Map) return const TermupSettings();
    return TermupSettings(
      terminal: TerminalSettings.fromJson(raw['terminal']),
      interface: InterfaceSettings.fromJson(raw['interface']),
    ).normalized();
  }

  @override
  bool operator ==(Object other) =>
      other is TermupSettings &&
      other.terminal == terminal &&
      other.interface == interface;

  @override
  int get hashCode => Object.hash(terminal, interface);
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
    final previous = _settings;
    _settings = settings.normalized();
    _error = null;
    try {
      await _persist();
      final kept = {
        for (final font in _settings.terminal.importedFonts) font.path,
      };
      final removed = [
        for (final font in previous.terminal.importedFonts)
          if (!kept.contains(font.path)) font,
      ];
      if (removed.isNotEmpty) await deleteImportedFontFiles(removed);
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
