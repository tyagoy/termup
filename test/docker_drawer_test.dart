import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:termup/docker_drawer.dart';
import 'package:termup/terminal_controller.dart';

void main() {
  testWidgets('lists compose services and edits a service in a drawer', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('termup_docker_');
    addTearDown(() => directory.deleteSync(recursive: true));
    final compose = File(p.join(directory.path, 'compose.yaml'));
    compose.writeAsStringSync('''
services:
  web:
    image: nginx:alpine
  db:
    image: postgres:16
''');

    final controller = TerminalController(initialDirectory: directory.path);
    addTearDown(controller.dispose);
    var closed = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DockerDrawer(
            controller: controller,
            path: directory.path,
            visible: true,
            onClose: () => closed = true,
            statusLoader: (_) async => const {
              'web': DockerServiceState(
                state: 'running',
                detail: 'Up 2 minutes',
              ),
              'db': DockerServiceState(
                state: 'exited',
                detail: 'Exited (0) 1 minute ago',
              ),
            },
          ),
        ),
      ),
    );

    await _settle(tester, () => find.text('web').evaluate().isNotEmpty);
    await _settle(tester, () => find.text('Rodando').evaluate().isNotEmpty);

    expect(find.text('Docker Compose'), findsOneWidget);
    expect(find.text('Rodando'), findsOneWidget);
    expect(find.text('Parado'), findsOneWidget);
    expect(find.text('Serviços'), findsOneWidget);
    expect(find.text('web'), findsOneWidget);
    expect(find.text('db'), findsOneWidget);
    expect(find.text('nginx:alpine'), findsOneWidget);
    expect(find.text('postgres:16'), findsOneWidget);
    expect(find.byTooltip('Executar web'), findsNothing);
    expect(find.byTooltip('Executar db'), findsNothing);
    final checkboxes = tester.widgetList<Checkbox>(find.byType(Checkbox));
    expect(checkboxes, isNotEmpty);
    for (final checkbox in checkboxes) {
      expect(checkbox.mouseCursor, SystemMouseCursors.click);
    }

    await tester.tap(find.text('web'));
    await tester.pumpAndSettle();

    expect(find.text('Editar serviço: web'), findsOneWidget);
    expect(find.text('Imagem'), findsOneWidget);
    expect(find.text('Portas'), findsOneWidget);
    expect(find.text('Ambiente'), findsOneWidget);
    expect(find.text('Volumes'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'nginx:1.27');
    await tester.tap(find.text('SALVAR'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await _settle(
      tester,
      () => find.text('Editar serviço: web').evaluate().isEmpty,
    );
    await _settle(
      tester,
      () => compose.readAsStringSync().contains('nginx:1.27'),
    );
    await _settle(tester, () => find.text('nginx:1.27').evaluate().isNotEmpty);

    expect(find.text('nginx:1.27'), findsOneWidget);
    expect(compose.readAsStringSync(), contains('image: nginx:1.27'));
    expect(compose.readAsStringSync(), isNot(contains('nginx:alpine')));
    expect(find.textContaining('atualizado'), findsOneWidget);

    await tester.tap(find.byTooltip('Fechar'));
    await tester.pump();
    expect(closed, isTrue);
  });

  testWidgets('explains when no compose file exists', (tester) async {
    final directory = Directory.systemTemp.createTempSync('termup_docker_');
    addTearDown(() => directory.deleteSync(recursive: true));

    final controller = TerminalController(initialDirectory: directory.path);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DockerDrawer(
            controller: controller,
            path: directory.path,
            visible: true,
            onClose: () {},
          ),
        ),
      ),
    );

    await _settle(
      tester,
      () => find.textContaining('Nenhum arquivo').evaluate().isNotEmpty,
    );

    expect(find.textContaining('Nenhum arquivo'), findsOneWidget);
    expect(find.text('PESQUISAR NOVAMENTE'), findsNothing);
  });
}

Future<void> _settle(WidgetTester tester, bool Function() done) async {
  for (var attempt = 0; attempt < 40; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    if (done()) return;
  }
}
