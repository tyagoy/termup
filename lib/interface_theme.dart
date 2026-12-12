import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Colors used by the app chrome (tabs, drawers, dialogs, menus).
@immutable
class InterfaceColors extends ThemeExtension<InterfaceColors> {
  const InterfaceColors({
    required this.bg,
    required this.panel,
    required this.tabBar,
    required this.tabHover,
    required this.barHover,
    required this.surface,
    required this.hover,
    required this.line,
    required this.text,
    required this.muted,
    required this.accent,
    required this.danger,
  });

  final Color bg;
  final Color panel;
  final Color tabBar;
  final Color tabHover;
  final Color barHover;
  final Color surface;
  final Color hover;
  final Color line;
  final Color text;
  final Color muted;
  final Color accent;
  final Color danger;

  /// Overlay used behind drawers and dialogs. It contrasts with the theme:
  /// dark scrim on light interfaces, white scrim on dark interfaces.
  Color get scrim => bg.computeLuminance() > 0.5
      ? const Color(0x73000000)
      : const Color(0x59FFFFFF);

  /// Background of a selected row inside a list or table.
  ///
  /// It mirrors the theme: on dark palettes a selected row is darker than its
  /// group background, on light palettes it is lighter.
  Color get selection => bg.computeLuminance() < 0.5
      ? Color.lerp(bg, const Color(0xFF000000), 0.35)!
      : Color.lerp(bg, const Color(0xFFFFFFFF), 0.65)!;

  /// Used only when an asset cannot be loaded.
  static const InterfaceColors fallbackDark = InterfaceColors(
    bg: Color(0xFF141619),
    panel: Color(0xFF191C20),
    tabBar: Color(0xFF141619),
    tabHover: Color(0xFF2A2E34),
    barHover: Color(0xFF2A2E34),
    surface: Color(0xFF1F2227),
    hover: Color(0xFF2A2E34),
    line: Color(0xFF30353D),
    text: Color(0xFFD7DEE8),
    muted: Color(0xFF9A9A9A),
    accent: Color(0xFF7DD3FC),
    danger: Color(0xFFE06C75),
  );

  /// Used only when an asset cannot be loaded.
  static const InterfaceColors fallbackLight = InterfaceColors(
    bg: Color(0xFFFFFFFF),
    panel: Color(0xFFF7F9FC),
    tabBar: Color(0xFFFFFFFF),
    tabHover: Color(0xFFE3E9F1),
    barHover: Color(0xFFE3E9F1),
    surface: Color(0xFFEDF1F6),
    hover: Color(0xFFE3E9F1),
    line: Color(0xFFD5DDE7),
    text: Color(0xFF1F2937),
    muted: Color(0xFF667085),
    accent: Color(0xFF0969DA),
    danger: Color(0xFFD92D20),
  );

  static InterfaceColors fromJson(Object? raw) {
    if (raw is! Map) {
      throw const FormatException('o tema precisa ter um objeto "colors"');
    }

    Color read(List<String> keys) {
      for (final key in keys) {
        if (raw.containsKey(key)) return _parseColor(key, raw[key]);
      }
      throw FormatException('cor ausente: ${keys.first}');
    }

    return InterfaceColors(
      bg: read(['background', 'bg']),
      panel: read(['panel']),
      tabBar: read(['tabBar', 'tab_bar']),
      tabHover: read(['tabHover', 'tab_hover']),
      barHover: read(['barHover', 'bar_hover']),
      surface: read(['surface']),
      hover: read(['hover']),
      line: read(['line']),
      text: read(['text']),
      muted: read(['muted']),
      accent: read(['accent']),
      danger: read(['danger']),
    );
  }

  Map<String, Object?> toJson() => {
    'background': _colorToHex(bg),
    'panel': _colorToHex(panel),
    'tabBar': _colorToHex(tabBar),
    'tabHover': _colorToHex(tabHover),
    'barHover': _colorToHex(barHover),
    'surface': _colorToHex(surface),
    'hover': _colorToHex(hover),
    'line': _colorToHex(line),
    'text': _colorToHex(text),
    'muted': _colorToHex(muted),
    'accent': _colorToHex(accent),
    'danger': _colorToHex(danger),
  };

  static Color _parseColor(String key, Object? raw) {
    if (raw is! String) {
      throw FormatException('a cor "$key" precisa ser uma string hexadecimal');
    }
    var value = raw.trim();
    if (value.startsWith('#')) value = value.substring(1);
    if (value.length == 6) value = 'FF$value';
    if (value.length != 8) {
      throw FormatException('cor inválida em "$key": use #RRGGBB ou #AARRGGBB');
    }
    final argb = int.tryParse(value, radix: 16);
    if (argb == null) {
      throw FormatException('cor inválida em "$key": use #RRGGBB ou #AARRGGBB');
    }
    return Color(argb);
  }

  static String _colorToHex(Color color) {
    final value = color.toARGB32();
    return '#${value.toRadixString(16).padLeft(8, '0').toUpperCase()}';
  }

  @override
  InterfaceColors copyWith({
    Color? bg,
    Color? panel,
    Color? tabBar,
    Color? tabHover,
    Color? barHover,
    Color? surface,
    Color? hover,
    Color? line,
    Color? text,
    Color? muted,
    Color? accent,
    Color? danger,
  }) {
    return InterfaceColors(
      bg: bg ?? this.bg,
      panel: panel ?? this.panel,
      tabBar: tabBar ?? this.tabBar,
      tabHover: tabHover ?? this.tabHover,
      barHover: barHover ?? this.barHover,
      surface: surface ?? this.surface,
      hover: hover ?? this.hover,
      line: line ?? this.line,
      text: text ?? this.text,
      muted: muted ?? this.muted,
      accent: accent ?? this.accent,
      danger: danger ?? this.danger,
    );
  }

  @override
  InterfaceColors lerp(ThemeExtension<InterfaceColors>? other, double t) {
    if (other is! InterfaceColors) return this;
    return InterfaceColors(
      bg: Color.lerp(bg, other.bg, t)!,
      panel: Color.lerp(panel, other.panel, t)!,
      tabBar: Color.lerp(tabBar, other.tabBar, t)!,
      tabHover: Color.lerp(tabHover, other.tabHover, t)!,
      barHover: Color.lerp(barHover, other.barHover, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      hover: Color.lerp(hover, other.hover, t)!,
      line: Color.lerp(line, other.line, t)!,
      text: Color.lerp(text, other.text, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
    );
  }
}

/// A named interface palette loaded from JSON.
@immutable
class InterfaceTheme {
  const InterfaceTheme({
    required this.id,
    required this.name,
    required this.colors,
  });

  final String id;
  final String name;
  final InterfaceColors colors;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'colors': colors.toJson(),
  };

  static InterfaceTheme fromJson(
    Object? raw, {
    required String fallbackId,
    required String fallbackName,
  }) {
    if (raw is! Map) {
      throw const FormatException('o tema precisa ser um objeto JSON');
    }
    final id = raw['id'];
    final name = raw['name'];
    return InterfaceTheme(
      id: id is String && id.trim().isNotEmpty ? id.trim() : fallbackId,
      name: name is String && name.trim().isNotEmpty
          ? name.trim()
          : fallbackName,
      colors: InterfaceColors.fromJson(raw['colors']),
    );
  }
}

/// The two built-in themes, loaded from `assets/themes/*.json`.
class InterfaceThemeCatalog {
  const InterfaceThemeCatalog({required this.dark, required this.light});

  final InterfaceTheme dark;
  final InterfaceTheme light;

  static Future<InterfaceThemeCatalog> load() async {
    return InterfaceThemeCatalog(
      dark: await _loadAsset(
        'assets/themes/termup-dark.json',
        const InterfaceTheme(
          id: 'dark',
          name: 'Escuro',
          colors: InterfaceColors.fallbackDark,
        ),
      ),
      light: await _loadAsset(
        'assets/themes/termup-light.json',
        const InterfaceTheme(
          id: 'light',
          name: 'Claro',
          colors: InterfaceColors.fallbackLight,
        ),
      ),
    );
  }

  InterfaceTheme resolve(String themeId, InterfaceTheme? customTheme) {
    return switch (themeId) {
      'light' => light,
      'custom' => customTheme ?? dark,
      _ => dark,
    };
  }

  static Future<InterfaceTheme> _loadAsset(
    String path,
    InterfaceTheme fallback,
  ) async {
    try {
      final raw = jsonDecode(await rootBundle.loadString(path));
      return InterfaceTheme.fromJson(
        raw,
        fallbackId: fallback.id,
        fallbackName: fallback.name,
      );
    } catch (_) {
      return fallback;
    }
  }
}

/// Shortcut used by every widget that needs the current interface palette.
extension AppColorsX on BuildContext {
  InterfaceColors get appColors =>
      Theme.of(this).extension<InterfaceColors>() ??
      InterfaceColors.fallbackDark;
}
