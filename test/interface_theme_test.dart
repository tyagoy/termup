import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:termup/interface_theme.dart';

void main() {
  const validJson = {
    'id': 'meu-tema',
    'name': 'Meu Tema',
    'colors': {
      'background': '#112233',
      'panel': '#223344',
      'tabBar': '#334455',
      'tabHover': '#445566',
      'barHover': '#556677',
      'surface': '#667788',
      'hover': '#778899',
      'line': '#8899AA',
      'text': '#99AABB',
      'muted': '#AABBCC',
      'accent': '#BBCCDD',
      'danger': '#CCDDEE',
    },
  };

  test('parses an interface theme from JSON', () {
    final theme = InterfaceTheme.fromJson(
      validJson,
      fallbackId: 'custom',
      fallbackName: 'Importado',
    );

    expect(theme.id, 'meu-tema');
    expect(theme.name, 'Meu Tema');
    expect(theme.colors.bg, const Color(0xFF112233));
    expect(theme.colors.danger, const Color(0xFFCCDDEE));
  });

  test('round-trips through JSON', () {
    final theme = InterfaceTheme.fromJson(
      validJson,
      fallbackId: 'custom',
      fallbackName: 'Importado',
    );
    final parsed = InterfaceTheme.fromJson(
      theme.toJson(),
      fallbackId: 'custom',
      fallbackName: 'Importado',
    );

    expect(parsed.colors.toJson(), theme.colors.toJson());
  });

  test('accepts the bg alias and alpha colors', () {
    final raw = Map<String, Object?>.from(validJson);
    final colors =
        Map<String, Object?>.from(raw['colors']! as Map<String, Object?>)
          ..remove('background')
          ..['bg'] = '#80112233';
    raw['colors'] = colors;

    final theme = InterfaceTheme.fromJson(
      raw,
      fallbackId: 'custom',
      fallbackName: 'Importado',
    );
    expect(theme.colors.bg, const Color(0x80112233));
  });

  test('rejects missing and invalid colors', () {
    final missing = Map<String, Object?>.from(validJson);
    missing['colors'] = Map<String, Object?>.from(
      validJson['colors']! as Map<String, Object?>,
    )..remove('accent');

    expect(
      () => InterfaceTheme.fromJson(
        missing,
        fallbackId: 'custom',
        fallbackName: 'Importado',
      ),
      throwsFormatException,
    );

    final invalid = Map<String, Object?>.from(validJson);
    invalid['colors'] = Map<String, Object?>.from(
      validJson['colors']! as Map<String, Object?>,
    )..['line'] = 'not-a-color';

    expect(
      () => InterfaceTheme.fromJson(
        invalid,
        fallbackId: 'custom',
        fallbackName: 'Importado',
      ),
      throwsFormatException,
    );
  });
}
