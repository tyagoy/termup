import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:termup/favorites_store.dart';
import 'package:termup/files_drawer.dart';
import 'package:termup/terminal_controller.dart';

void main() {
  testWidgets('files drawer shows the sidebar and current directory', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('termup_files_');
    addTearDown(() => directory.deleteSync(recursive: true));
    File(p.join(directory.path, 'README.md')).writeAsStringSync('# hello');
    Directory(p.join(directory.path, 'src')).createSync();

    final store = FavoritesStore(
      filePath: p.join(directory.path, 'favorites.json'),
    );
    await tester.runAsync(
      () => store.save([FavoriteEntry(name: 'Home', path: directory.path)]),
    );

    final controller = TerminalController(initialDirectory: directory.path);
    addTearDown(controller.dispose);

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
    expect(find.text(p.basename(directory.path)), findsOneWidget);
  });
}
