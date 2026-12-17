import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:termup/favorites_store.dart';
import 'package:termup/files_drawer.dart';
import 'package:termup/settings_store.dart';
import 'package:termup/ssh_connection_store.dart';
import 'package:termup/ssh_connections_drawer.dart';
import 'package:termup/terminal_controller.dart';

void main() {
  testWidgets('files drawer shows the sidebar and current directory', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('termup_files_');
    addTearDown(() => directory.deleteSync(recursive: true));
    File(p.join(directory.path, 'README.md')).writeAsStringSync('# hello');
    File(p.join(directory.path, '.hidden')).writeAsStringSync('secret');
    Directory(p.join(directory.path, 'src')).createSync();

    final store = FavoritesStore(
      filePath: p.join(directory.path, 'favorites.json'),
    );
    await tester.runAsync(
      () => store.save([
        FavoriteEntry(name: 'Home', path: p.join(directory.path, 'src')),
      ]),
    );

    final controller = TerminalController(initialDirectory: directory.path);
    addTearDown(controller.dispose);
    final sshConnections = SshConnectionStore(
      filePath: p.join(directory.path, 'ssh_connections.json'),
    );

    FilesSettings? savedSettings;
    String? gitPath;
    String? dockerPath;
    String? navigatedPath;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FilesDrawer(
            controller: controller,
            path: directory.path,
            visible: true,
            onNavigate: (path) => navigatedPath = path,
            onClose: () {},
            onOpenGit: (path) => gitPath = path,
            onOpenDocker: (path) => dockerPath = path,
            favoritesStore: store,
            sshConnections: sshConnections,
            onFilesSettingsChanged: (settings) => savedSettings = settings,
          ),
        ),
      ),
    );

    for (var attempt = 0; attempt < 30; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      if (find.text('README.md').evaluate().isNotEmpty &&
          find.text('Home').evaluate().isNotEmpty) {
        break;
      }
    }

    expect(find.text('Arquivos'), findsOneWidget);
    expect(find.text('Volumes'), findsOneWidget);
    expect(find.text('Favoritos'), findsOneWidget);
    expect(find.text('README.md'), findsOneWidget);
    expect(find.text('src'), findsOneWidget);
    expect(find.text('Home'), findsAtLeastNWidgets(1));
    final name = p.basename(directory.path);
    expect(find.text(name), findsOneWidget);
    expect(find.text('.hidden'), findsNothing);

    final gitSize = tester.getSize(find.byTooltip('Abrir GitGUI'));
    final dockerSize = tester.getSize(find.byTooltip('Abrir Docker'));
    expect(dockerSize, gitSize);
    expect(
      tester.getTopLeft(find.byTooltip('Abrir GitGUI')).dx,
      lessThan(tester.getTopLeft(find.byTooltip('Adicionar')).dx),
    );

    await tester.tap(find.byTooltip('Abrir GitGUI'));
    await tester.pump();
    expect(gitPath, directory.path);

    await tester.tap(find.byTooltip('Abrir Docker'));
    await tester.pump();
    expect(dockerPath, directory.path);

    await tester.tap(find.byTooltip('Conexões SSH'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Conexões SSH'), findsOneWidget);
    for (var attempt = 0; attempt < 30; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      if (find.text('Nenhuma conexão SSH configurada.').evaluate().isNotEmpty) {
        break;
      }
    }
    expect(find.text('Nenhuma conexão SSH configurada.'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(SshConnectionsDrawer),
        matching: find.byTooltip('Fechar'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Conexões SSH'), findsNothing);

    expect(find.text('Exibição'), findsNothing);
    await tester.tap(find.byTooltip('Mostrar arquivos ocultos'));
    await tester.pump();

    expect(find.text('.hidden'), findsOneWidget);
    expect(savedSettings?.showHidden, isTrue);
    expect(savedSettings?.layout, FilesLayout.inline);
    expect(find.byTooltip('Ocultar arquivos ocultos'), findsOneWidget);

    await tester.tap(find.byTooltip('Exibir em lista'));
    await tester.pump();

    expect(savedSettings?.layout, FilesLayout.list);
    expect(find.text('Nome'), findsOneWidget);
    expect(find.text('Modificado'), findsOneWidget);
    expect(find.text('README.md'), findsOneWidget);

    await tester.tap(find.byTooltip('Exibir em grade'));
    await tester.pump();
    expect(savedSettings?.layout, FilesLayout.inline);
    expect(find.text('Modificado'), findsNothing);

    await tester.tap(find.byTooltip('Ocultar arquivos ocultos'));
    await tester.pump();
    expect(find.text('.hidden'), findsNothing);
    expect(savedSettings?.showHidden, isFalse);

    expect(find.byIcon(Icons.star_outline_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.star_outline_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Favorito'), findsOneWidget);

    await tester.tap(find.text('Pasta atual como favorita'));
    await tester.pump();
    await tester.tap(find.text('SALVAR'));
    await tester.pump();

    for (var attempt = 0; attempt < 30; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      if (find.text(name).evaluate().length >= 2) break;
    }

    expect(find.text(name), findsAtLeastNWidgets(2));

    await tester.tap(find.text('src'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(navigatedPath, p.join(directory.path, 'src'));

    await tester.tap(find.byTooltip('Colar'));
    await tester.pumpAndSettle();
    expect(find.text('Área de transferência'), findsOneWidget);
    expect(find.text('A área de transferência está vazia.'), findsOneWidget);
  });
}
