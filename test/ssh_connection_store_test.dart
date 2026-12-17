import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:termup/ssh_connection_store.dart';

void main() {
  late Directory root;
  late File file;

  setUp(() {
    root = Directory.systemTemp.createTempSync('termup_ssh_store_');
    file = File(p.join(root.path, 'ssh_connections.json'));
  });

  tearDown(() {
    root.deleteSync(recursive: true);
  });

  SshConnectionStore newStore() => SshConnectionStore(filePath: file.path);

  test('creates, updates and deletes connections on disk', () async {
    final store = newStore();
    await store.load();
    expect(store.isLoaded, isTrue);
    expect(store.connections, isEmpty);
    expect(store.error, isNull);

    final second = await store.create(name: 'Zebra', host: 'zebra.example.com');
    final first = await store.create(
      name: 'Alpha',
      host: '192.168.0.10',
      port: 2222,
      user: 'tiago',
      identityFile: '~/.ssh/id_ed25519',
    );

    expect(store.connections.map((c) => c.name), ['Alpha', 'Zebra']);
    expect(first.target, 'tiago@192.168.0.10:2222');
    expect(second.target, 'zebra.example.com');

    final reloaded = newStore();
    await reloaded.load();
    expect(reloaded.connections, store.connections);
    final decoded = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    expect(decoded['version'], 1);
    expect((decoded['connections'] as List), hasLength(2));

    await store.update(first.copyWith(name: 'Beta', port: 22, user: 'root'));
    expect(store.connections.map((c) => c.name), ['Beta', 'Zebra']);
    expect(store.connections.first.target, 'root@192.168.0.10');

    await store.delete(second);
    expect(store.connections.map((c) => c.name), ['Beta']);

    final afterDelete = newStore();
    await afterDelete.load();
    expect(afterDelete.connections.single.name, 'Beta');
    expect(afterDelete.connections.single.identityFile, '~/.ssh/id_ed25519');
  });

  test('skips invalid entries and reports unreadable files', () async {
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(
      jsonEncode({
        'version': 1,
        'connections': [
          {'id': 'ok', 'name': 'Valid', 'host': 'host'},
          {'id': '', 'name': 'No id', 'host': 'host'},
          {'id': 'bad-port', 'name': 'Bad', 'host': 'host', 'port': 70000},
        ],
      }),
    );
    final store = newStore();
    await store.load();
    expect(store.connections.single.name, 'Valid');
    expect(store.connections.single.port, 22);

    file.writeAsStringSync('{not json');
    final broken = newStore();
    await broken.load();
    expect(broken.connections, isEmpty);
    expect(broken.error, contains(file.path));
  });
}
