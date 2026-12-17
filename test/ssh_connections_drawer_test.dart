import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:termup/ssh_connection_store.dart';
import 'package:termup/ssh_connections_drawer.dart';

Future<void> _settle(WidgetTester tester, bool Function() done) async {
  for (var attempt = 0; attempt < 60; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 20));
    if (done()) return;
  }
}

void main() {
  testWidgets('adds, edits and deletes SSH connections', (tester) async {
    final root = Directory.systemTemp.createTempSync('termup_ssh_drawer_');
    addTearDown(() => root.deleteSync(recursive: true));
    final store = SshConnectionStore(
      filePath: p.join(root.path, 'ssh_connections.json'),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SshConnectionsDrawer(store: store)),
      ),
    );

    await _settle(
      tester,
      () => find.text('Nenhuma conexão SSH configurada.').evaluate().isNotEmpty,
    );
    expect(find.text('Conexões SSH'), findsOneWidget);
    expect(find.byTooltip('Adicionar conexão'), findsNothing);
    expect(find.text('ADICIONAR'), findsOneWidget);

    await tester.tap(find.text('ADICIONAR'));
    await tester.pumpAndSettle();
    expect(find.text('Nova conexão SSH'), findsOneWidget);
    expect(find.text('Chave privada'), findsOneWidget);
    expect(find.byTooltip('Selecionar chave'), findsOneWidget);
    final dialogAdd = find.descendant(
      of: find.byType(Dialog),
      matching: find.text('ADICIONAR'),
    );

    await tester.tap(dialogAdd);
    await tester.pump();
    expect(find.text('Informe um nome.'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(0), 'Produção');
    await tester.enterText(find.byType(TextField).at(1), '192.168.0.10');
    await tester.enterText(find.byType(TextField).at(2), 'tiago');
    await tester.enterText(find.byType(TextField).at(3), '2222');
    await tester.enterText(find.byType(TextField).at(4), '~/.ssh/id_ed25519');
    await tester.tap(dialogAdd);
    await tester.pump();
    await _settle(
      tester,
      () =>
          find.byType(Dialog).evaluate().isEmpty &&
          find.text('tiago@192.168.0.10:2222').evaluate().isNotEmpty,
    );

    expect(find.text('Produção'), findsOneWidget);
    expect(find.text('tiago@192.168.0.10:2222'), findsOneWidget);
    expect(store.connections.single.identityFile, '~/.ssh/id_ed25519');

    await tester.tap(find.byTooltip('Editar conexão'));
    await tester.pumpAndSettle();
    expect(find.text('Editar conexão SSH'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(0), 'Homologação');
    await tester.enterText(find.byType(TextField).at(3), '22');
    await tester.tap(find.text('SALVAR'));
    await tester.pump();
    await _settle(
      tester,
      () =>
          find.byType(Dialog).evaluate().isEmpty &&
          find.text('tiago@192.168.0.10').evaluate().isNotEmpty,
    );

    expect(find.text('Homologação'), findsOneWidget);
    expect(find.text('tiago@192.168.0.10'), findsOneWidget);
    expect(store.connections.single.name, 'Homologação');
    expect(store.connections.single.port, 22);

    await tester.tap(find.byTooltip('Editar conexão'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('EXCLUIR'));
    await tester.pumpAndSettle();
    expect(find.text('Excluir conexão SSH'), findsOneWidget);

    await tester.tap(find.text('EXCLUIR').last);
    await tester.pump();
    await _settle(
      tester,
      () =>
          store.connections.isEmpty &&
          find.byType(Dialog).evaluate().isEmpty &&
          find.text('Nenhuma conexão SSH configurada.').evaluate().isNotEmpty,
    );

    expect(store.connections, isEmpty);
    expect(find.text('Nenhuma conexão SSH configurada.'), findsOneWidget);
  });

  testWidgets('shows an error when a connection cannot be established', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('termup_ssh_error_');
    addTearDown(() => root.deleteSync(recursive: true));
    final store = SshConnectionStore(
      filePath: p.join(root.path, 'ssh_connections.json'),
    );
    await tester.runAsync(
      () => store.create(
        name: 'Offline',
        host: '127.0.0.1',
        port: 1,
        user: 'tiago',
      ),
    );
    var connected = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SshConnectionsDrawer(
            store: store,
            onConnected: (_, _, _) => connected = true,
          ),
        ),
      ),
    );
    await _settle(tester, () => find.text('Offline').evaluate().isNotEmpty);

    await tester.tap(find.text('Offline'));
    await tester.pump();
    await _settle(
      tester,
      () => find
          .textContaining('Não foi possível conectar')
          .evaluate()
          .isNotEmpty,
    );

    expect(connected, isFalse);
    expect(
      find.textContaining('Não foi possível conectar a 127.0.0.1:1'),
      findsOneWidget,
    );
    expect(find.text('Offline'), findsOneWidget);
  });
}
