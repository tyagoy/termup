import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:termup/script_drawer.dart';
import 'package:termup/script_store.dart';

void main() {
  testWidgets('adds and removes environment variables when editing', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('termup_scripts_');
    addTearDown(() => directory.deleteSync(recursive: true));
    final scriptFile = File(p.join(directory.path, 'deploy.sh'))
      ..writeAsStringSync('#!/bin/sh\necho deploy\n');
    final store = ScriptStore(
      filePath: p.join(directory.path, 'scripts.json'),
      legacyDirectory: p.join(directory.path, 'legacy'),
    );
    addTearDown(store.dispose);
    await tester.runAsync(() async {
      await store.load();
      await store.create(
        name: 'deploy',
        path: scriptFile.path,
        environment: const {'OLD_VAR': 'old'},
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScriptDrawer(
            store: store,
            visible: true,
            onRun: (_) {},
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byTooltip('Editar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Editar Automação'), findsOneWidget);
    expect(find.byTooltip('Selecionar script'), findsOneWidget);
    expect(find.text('Variáveis de ambiente'), findsOneWidget);
    expect(find.text('OLD_VAR'), findsOneWidget);
    expect(find.text('old'), findsOneWidget);
    expect(find.text('ADICIONAR VARIÁVEL'), findsNothing);
    expect(find.byTooltip('Remover variável'), findsNothing);
    final envFields = find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          (widget.decoration?.hintText == 'NOME' ||
              widget.decoration?.hintText == 'valor'),
    );
    expect(envFields, findsNWidgets(4));

    await tester.enterText(envFields.at(0), '');
    await tester.pump();
    expect(envFields, findsNWidgets(4));

    await tester.enterText(envFields.at(1), '');
    await tester.pump();
    expect(envFields, findsNWidgets(2));

    await tester.enterText(envFields.at(0), 'NEW_VAR');
    await tester.pump();
    expect(envFields, findsNWidgets(4));

    await tester.enterText(envFields.at(1), 'new value');
    await tester.pump();
    expect(envFields, findsNWidgets(4));

    await tester.tap(find.text('SALVAR'));
    await tester.pump();
    await _settle(
      tester,
      () =>
          store.entries.single.environment['NEW_VAR'] == 'new value' &&
          find.text('Editar Automação').evaluate().isEmpty,
    );

    expect(store.entries.single.environment, {'NEW_VAR': 'new value'});
  });
}

Future<void> _settle(WidgetTester tester, bool Function() done) async {
  for (var attempt = 0; attempt < 50; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (done()) return;
  }
}
