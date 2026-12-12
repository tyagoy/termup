import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:termup/favorites_store.dart';
import 'package:termup/files_drawer.dart';
import 'package:termup/settings_store.dart';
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

    FilesSettings? savedSettings;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FilesDrawer(
            controller: controller,
            initialPath: directory.path,
            visible: true,
            onApplyPath: (_) {},
            onClose: () {},
            favoritesStore: store,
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

    await tester.tap(find.byIcon(Icons.visibility_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Exibição'), findsOneWidget);

    await tester.tap(find.text('Mostrar arquivos ocultos'));
    await tester.pump();
    await tester.tap(find.text('SALVAR'));
    await tester.pumpAndSettle();

    expect(find.text('.hidden'), findsOneWidget);
    expect(savedSettings?.showHidden, isTrue);
    expect(savedSettings?.layout, FilesLayout.inline);

    await tester.tap(find.byIcon(Icons.visibility_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Grade de ícones'));
    await tester.pump();
    await tester.tap(find.text('SALVAR'));
    await tester.pumpAndSettle();

    expect(savedSettings?.layout, FilesLayout.stacked);
    expect(find.text('.hidden'), findsOneWidget);
    expect(
      find.byWidgetPredicate((widget) => widget is Icon && widget.size == 96),
      findsWidgets,
    );

    await tester.tap(find.byIcon(Icons.visibility_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lista'));
    await tester.pump();
    await tester.tap(find.text('SALVAR'));
    await tester.pumpAndSettle();

    expect(savedSettings?.layout, FilesLayout.list);
    expect(find.text('Nome'), findsOneWidget);
    expect(find.text('Modificado'), findsOneWidget);
    expect(find.text('README.md'), findsOneWidget);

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
  });
}
