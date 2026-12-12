import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:termup/font_store.dart';
import 'package:termup/interface_theme.dart';
import 'package:termup/settings_store.dart';
import 'package:termup/terminal_themes.dart';

void main() {
  late Directory root;
  late File file;
  late SettingsStore store;

  setUp(() {
    root = Directory.systemTemp.createTempSync('termup_settings_');
    file = File(p.join(root.path, 'config', 'settings.json'));
    store = SettingsStore(filePath: file.path);
  });

  tearDown(() {
    root.deleteSync(recursive: true);
  });

  test('uses defaults when the settings file does not exist', () async {
    await store.load();

    expect(store.isLoaded, isTrue);
    expect(store.error, isNull);
    expect(store.settings, const TermupSettings());
    expect(store.settings.terminal.colorScheme, defaultTerminalColorScheme);
    expect(store.settings.terminal.fontSize, 16);
    expect(store.settings.terminal.shell, isEmpty);
  });

  test('persists and reloads terminal settings', () async {
    await store.load();
    await store.save(
      const TermupSettings(
        terminal: TerminalSettings(
          colorScheme: 'dracula',
          fontFamily: 'Fira Code',
          fontSize: 18,
          shell: '/bin/zsh',
        ),
      ),
    );

    final reloaded = SettingsStore(filePath: file.path);
    await reloaded.load();

    expect(reloaded.settings.terminal.colorScheme, 'dracula');
    expect(reloaded.settings.terminal.fontFamily, 'Fira Code');
    expect(reloaded.settings.terminal.fontSize, 18);
    expect(reloaded.settings.terminal.shell, '/bin/zsh');
    final raw = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    expect(raw['version'], 1);
  });

  test('persists files display settings', () async {
    await store.load();
    await store.save(
      const TermupSettings(
        files: FilesSettings(showHidden: true, layout: FilesLayout.stacked),
      ),
    );

    final reloaded = SettingsStore(filePath: file.path);
    await reloaded.load();

    expect(reloaded.settings.files.showHidden, isTrue);
    expect(reloaded.settings.files.layout, FilesLayout.stacked);
  });

  test('defaults files display settings when absent', () async {
    file.parent.createSync(recursive: true);
    file.writeAsStringSync('{"version": 1}');

    await store.load();

    expect(store.settings.files.showHidden, isFalse);
    expect(store.settings.files.layout, FilesLayout.inline);
  });

  test('persists imported fonts', () async {
    await store.load();
    await store.save(
      const TermupSettings(
        terminal: TerminalSettings(
          fontFamily: 'Minha Fonte',
          importedFonts: [
            ImportedFont(family: 'Minha Fonte', path: '/tmp/minha-fonte.ttf'),
          ],
        ),
      ),
    );

    final reloaded = SettingsStore(filePath: file.path);
    await reloaded.load();

    expect(reloaded.settings.terminal.importedFonts, hasLength(1));
    expect(
      reloaded.settings.terminal.importedFonts.first.family,
      'Minha Fonte',
    );
    expect(
      reloaded.settings.terminal.importedFonts.first.path,
      '/tmp/minha-fonte.ttf',
    );
  });

  test('persists an imported interface theme', () async {
    await store.load();
    await store.save(
      const TermupSettings(
        interface: InterfaceSettings(
          themeId: 'custom',
          customTheme: InterfaceTheme(
            id: 'custom',
            name: 'Meu Tema',
            colors: InterfaceColors.fallbackLight,
          ),
        ),
      ),
    );

    final reloaded = SettingsStore(filePath: file.path);
    await reloaded.load();

    expect(reloaded.settings.interface.themeId, 'custom');
    expect(reloaded.settings.interface.customTheme?.name, 'Meu Tema');
    expect(
      reloaded.settings.interface.customTheme?.colors.bg,
      InterfaceColors.fallbackLight.bg,
    );
  });

  test(
    'falls back to dark when a custom theme is selected but absent',
    () async {
      await store.load();
      await store.save(
        const TermupSettings(interface: InterfaceSettings(themeId: 'custom')),
      );

      expect(store.settings.interface.themeId, 'dark');
    },
  );

  test('normalizes invalid values before saving', () async {
    await store.load();
    await store.save(
      const TermupSettings(
        terminal: TerminalSettings(
          colorScheme: 'does-not-exist',
          fontFamily: '  ',
          fontSize: 100,
          shell: '',
        ),
      ),
    );

    expect(store.settings.terminal.colorScheme, defaultTerminalColorScheme);
    expect(store.settings.terminal.fontFamily, 'monospace');
    expect(store.settings.terminal.fontSize, 32);
  });

  test('keeps defaults and reports an error for a corrupt file', () async {
    file.parent.createSync(recursive: true);
    file.writeAsStringSync('{ not json');

    await store.load();

    expect(store.settings, const TermupSettings());
    expect(store.error, isNotNull);
  });
}
