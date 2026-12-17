import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:termup/workspace_store.dart';

void main() {
  late Directory root;
  late File file;
  late WorkspaceStore store;

  setUp(() {
    root = Directory.systemTemp.createTempSync('termup_workspaces_');
    file = File(p.join(root.path, 'config', 'workspaces.json'));
    store = WorkspaceStore(filePath: file.path);
  });

  tearDown(() {
    root.deleteSync(recursive: true);
  });

  test('returns null when no workspaces file exists', () async {
    expect(await store.load(), isNull);
  });

  test('persists and reloads tabs and the active index', () async {
    await store.save(const [
      WorkspaceTabState(directory: '/tmp/a', view: WorkspaceView.explorer),
      WorkspaceTabState(directory: '/tmp/b'),
    ], 1);

    final reloaded = await store.load();

    expect(reloaded, isNotNull);
    expect(reloaded!.tabs, hasLength(2));
    expect(reloaded.tabs[0].directory, '/tmp/a');
    expect(reloaded.tabs[0].view, WorkspaceView.explorer);
    expect(reloaded.tabs[1].directory, '/tmp/b');
    expect(reloaded.tabs[1].view, WorkspaceView.terminal);
    expect(reloaded.active, 1);
  });

  test('skips invalid tabs and clamps the active index', () async {
    file.parent.createSync(recursive: true);
    file.writeAsStringSync('''
{
  "active": 9,
  "tabs": [
    {"directory": "/tmp/a", "view": "explorer"},
    {"directory": ""},
    {"view": "terminal"}
  ]
}
''');

    final snapshot = await store.load();

    expect(snapshot, isNotNull);
    expect(snapshot!.tabs, hasLength(1));
    expect(snapshot.tabs.single.directory, '/tmp/a');
    expect(snapshot.active, 0);
  });

  test('serializes concurrent saves and keeps the last state', () async {
    await Future.wait([
      store.save(const [WorkspaceTabState(directory: '/tmp/a')], 0),
      store.save(const [WorkspaceTabState(directory: '/tmp/b')], 0),
      store.save(const [WorkspaceTabState(directory: '/tmp/c')], 0),
    ]);

    final reloaded = await store.load();

    expect(reloaded, isNotNull);
    expect(reloaded!.tabs.single.directory, '/tmp/c');
  });

  test('persists SSH workspace metadata without secrets', () async {
    await store.save(const [
      WorkspaceTabState(
        directory: '/home/remoto',
        view: WorkspaceView.explorer,
        sshConnectionId: 'conn-1',
        sshConnectionName: 'Servidor',
      ),
    ], 0);

    final reloaded = await store.load();

    expect(reloaded, isNotNull);
    final tab = reloaded!.tabs.single;
    expect(tab.directory, '/home/remoto');
    expect(tab.sshConnectionId, 'conn-1');
    expect(tab.sshConnectionName, 'Servidor');
  });

  test('falls back to a fresh workspace for corrupt files', () async {
    file.parent.createSync(recursive: true);
    file.writeAsStringSync('{ not json');

    expect(await store.load(), isNull);
  });
}
