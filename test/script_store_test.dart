import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:termup/script_store.dart';

void main() {
  late Directory root;
  late Directory legacy;
  late File registry;

  setUp(() {
    root = Directory.systemTemp.createTempSync('termup_store_');
    legacy = Directory(p.join(root.path, 'legacy'))..createSync();
    registry = File(p.join(root.path, 'config', 'scripts.json'));
  });

  tearDown(() {
    root.deleteSync(recursive: true);
  });

  ScriptStore newStore() =>
      ScriptStore(filePath: registry.path, legacyDirectory: legacy.path);

  File scriptFile([String name = 'hello.sh']) {
    final file = File(p.join(root.path, name));
    file.writeAsStringSync('#!/bin/sh\necho hi\n');
    return file;
  }

  test('create persists the catalog and reloads it', () async {
    final file = scriptFile();
    final store = newStore();
    await store.load();
    expect(store.entries, isEmpty);

    final entry = await store.create(name: 'hello', path: file.path);

    expect(entry.name, 'hello');
    expect(entry.path, file.path);
    expect(store.entries.single.id, entry.id);
    expect(entry.context, RunContext.pwd);
    expect(registry.existsSync(), isTrue);
    expect(file.existsSync(), isTrue);
    expect(file.readAsStringSync(), '#!/bin/sh\necho hi\n');

    final reloaded = newStore();
    await reloaded.load();
    expect(reloaded.entries.single.name, 'hello');
    expect(reloaded.entries.single.path, file.path);
  });

  test('update only changes the catalog entry', () async {
    final file = scriptFile();
    final original = file.readAsStringSync();
    final store = newStore();
    await store.load();
    final entry = await store.create(name: 'hello', path: file.path);

    await store.update(entry.copyWith(name: 'deploy'));

    expect(store.entries.single.name, 'deploy');
    expect(file.existsSync(), isTrue);
    expect(file.readAsStringSync(), original);

    final reloaded = newStore();
    await reloaded.load();
    expect(reloaded.entries.single.name, 'deploy');
  });

  test('delete removes the entry and never touches the file', () async {
    final file = scriptFile();
    final original = file.readAsStringSync();
    final store = newStore();
    await store.load();
    final entry = await store.create(name: 'hello', path: file.path);

    await store.delete(entry);

    expect(store.entries, isEmpty);
    expect(file.existsSync(), isTrue);
    expect(file.readAsStringSync(), original);

    // The registry now exists (empty), so the legacy folder is not re-imported.
    File(p.join(legacy.path, 'old.sh')).writeAsStringSync('echo old');
    final reloaded = newStore();
    await reloaded.load();
    expect(reloaded.entries, isEmpty);
    expect(reloaded.error, isNull);
  });

  test('imports the legacy folder only when the registry is created', () async {
    File(p.join(legacy.path, 'deploy.sh')).writeAsStringSync('echo deploy');
    File(p.join(legacy.path, '.hidden.sh')).writeAsStringSync('echo no');
    Directory(p.join(legacy.path, 'sub')).createSync();

    final store = newStore();
    await store.load();

    expect(store.entries.map((entry) => entry.name), ['deploy']);
    expect(store.entries.single.path, p.join(legacy.path, 'deploy.sh'));
    expect(registry.existsSync(), isTrue);
  });

  test(
    'copies the previous app registry when the new one is missing',
    () async {
      final file = scriptFile();
      final previous = File(p.join(root.path, 'previous', 'scripts.json'));
      previous.parent.createSync(recursive: true);
      previous.writeAsStringSync(
        jsonEncode({
          'version': 1,
          'scripts': [
            {
              'id': 'old-1',
              'name': 'hello',
              'path': file.path,
              'context': 'pwd',
            },
          ],
        }),
      );

      final store = ScriptStore(
        filePath: registry.path,
        legacyDirectory: legacy.path,
        previousRegistryPath: previous.path,
      );
      await store.load();

      expect(store.entries.single.name, 'hello');
      expect(registry.existsSync(), isTrue);
      expect(
        (jsonDecode(registry.readAsStringSync())
            as Map<String, Object?>)['scripts'],
        isNotEmpty,
      );
    },
  );

  test('persists the execution context per entry', () async {
    final file = scriptFile();
    final store = newStore();
    await store.load();

    final entry = await store.create(
      name: 'ctx',
      path: file.path,
      context: RunContext.scriptDirectory,
    );
    expect(entry.context, RunContext.scriptDirectory);
    final raw = jsonDecode(registry.readAsStringSync()) as Map<String, Object?>;
    final rawEntry = (raw['scripts'] as List).single as Map<String, Object?>;
    expect(rawEntry['context'], 'script');

    final reloaded = newStore();
    await reloaded.load();
    expect(reloaded.entries.single.context, RunContext.scriptDirectory);

    await reloaded.update(
      reloaded.entries.single.copyWith(context: RunContext.pwd),
    );
    final again = newStore();
    await again.load();
    expect(again.entries.single.context, RunContext.pwd);
  });

  test('old entries without context default to pwd', () async {
    registry.parent.createSync(recursive: true);
    registry.writeAsStringSync(
      jsonEncode({
        'version': 1,
        'scripts': [
          {'id': 'old', 'name': 'old', 'path': '/tmp/old.sh'},
        ],
      }),
    );

    final store = newStore();
    await store.load();

    expect(store.entries.single.context, RunContext.pwd);
    expect(store.error, isNull);
  });

  test('corrupt registry reports an error and stays editable', () async {
    registry.parent.createSync(recursive: true);
    registry.writeAsStringSync('{ not json');

    final store = newStore();
    await store.load();

    expect(store.entries, isEmpty);
    expect(store.error, isNotNull);

    final file = scriptFile();
    await store.create(name: 'ok', path: file.path);
    expect(store.entries.single.name, 'ok');

    final reloaded = newStore();
    await reloaded.load();
    expect(reloaded.entries.single.name, 'ok');
    expect(reloaded.error, isNull);
  });

  test('expands a leading ~ to the home directory', () {
    expect(
      expandScriptPath('~/bin/deploy.sh'),
      p.join(defaultHomeDirectory(), 'bin/deploy.sh'),
    );
  });

  test('persists environment variables per entry', () async {
    final file = scriptFile();
    final store = newStore();
    await store.load();

    final entry = await store.create(
      name: 'deploy',
      path: file.path,
      environment: const {'API_URL': 'https://example.test', 'DEBUG': '1'},
    );
    expect(entry.environment, {
      'API_URL': 'https://example.test',
      'DEBUG': '1',
    });

    final reloaded = newStore();
    await reloaded.load();
    expect(reloaded.entries.single.environment, {
      'API_URL': 'https://example.test',
      'DEBUG': '1',
    });

    await reloaded.update(
      reloaded.entries.single.copyWith(environment: const {'ONLY': 'yes'}),
    );
    final again = newStore();
    await again.load();
    expect(again.entries.single.environment, {'ONLY': 'yes'});

    await again.update(again.entries.single.copyWith(environment: const {}));
    final cleared = newStore();
    await cleared.load();
    expect(cleared.entries.single.environment, isEmpty);
  });

  test('ignores invalid environment names from the file', () async {
    registry.parent.createSync(recursive: true);
    registry.writeAsStringSync(
      jsonEncode({
        'version': 1,
        'scripts': [
          {
            'id': 'old',
            'name': 'old',
            'path': '/tmp/old.sh',
            'environment': {'OK_1': 'yes', '1BAD': 'no', 'A=B': 'no'},
          },
        ],
      }),
    );

    final store = newStore();
    await store.load();

    expect(store.entries.single.environment, {'OK_1': 'yes'});
  });
}
