import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:termup/clipboard_drawer.dart';
import 'package:termup/clipboard_store.dart';
import 'package:termup/terminal_controller.dart';

Future<void> _waitFor(WidgetTester tester, bool Function() done) async {
  for (var attempt = 0; attempt < 60; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    if (done()) return;
  }
}

Future<void> _pumpDrawer(
  WidgetTester tester, {
  required TerminalController controller,
  required String directory,
  required ClipboardStore store,
  required VoidCallback onChanged,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ClipboardDrawer(
          controller: controller,
          directory: directory,
          remote: false,
          store: store,
          onChanged: onChanged,
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('copies a queued file into the current directory', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('termup_clip_');
    addTearDown(() => root.deleteSync(recursive: true));
    final sourceDir = Directory(p.join(root.path, 'source'))..createSync();
    final source = File(p.join(sourceDir.path, 'a.txt'))
      ..writeAsStringSync('hello');
    final destination = Directory(p.join(root.path, 'dest'))..createSync();

    final store = ClipboardStore();
    store.add(
      ClipboardItem(
        name: 'a.txt',
        path: source.path,
        isDirectory: false,
        operation: ClipboardOperation.copy,
        remote: false,
      ),
    );
    final controller = TerminalController(initialDirectory: destination.path);
    addTearDown(controller.dispose);
    var changed = false;

    await _pumpDrawer(
      tester,
      controller: controller,
      directory: destination.path,
      store: store,
      onChanged: () => changed = true,
    );

    expect(find.text('Área de transferência'), findsOneWidget);
    expect(find.text('Destino'), findsNothing);
    expect(find.byTooltip('Limpar área de transferência'), findsNothing);
    expect(find.text('a.txt'), findsOneWidget);
    expect(find.text(source.path), findsNothing);
    expect(find.byTooltip(source.path), findsOneWidget);
    expect(find.text('Copiar'), findsOneWidget);

    await tester.tap(find.text('a.txt'));
    await tester.pump();
    await _waitFor(
      tester,
      () => File(p.join(destination.path, 'a.txt')).existsSync(),
    );

    expect(File(p.join(destination.path, 'a.txt')).readAsStringSync(), 'hello');
    expect(changed, isTrue);
    expect(store.items, hasLength(1));
    expect(find.textContaining('copiado'), findsOneWidget);
  });

  testWidgets('moves an item and removes it from the clipboard', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('termup_clip_');
    addTearDown(() => root.deleteSync(recursive: true));
    final sourceDir = Directory(p.join(root.path, 'source'))..createSync();
    final source = File(p.join(sourceDir.path, 'b.txt'))
      ..writeAsStringSync('bye');
    final destination = Directory(p.join(root.path, 'dest'))..createSync();

    final store = ClipboardStore();
    store.add(
      ClipboardItem(
        name: 'b.txt',
        path: source.path,
        isDirectory: false,
        operation: ClipboardOperation.move,
        remote: false,
      ),
    );
    final controller = TerminalController(initialDirectory: destination.path);
    addTearDown(controller.dispose);

    await _pumpDrawer(
      tester,
      controller: controller,
      directory: destination.path,
      store: store,
      onChanged: () {},
    );

    await tester.tap(find.text('b.txt'));
    await tester.pump();
    await _waitFor(
      tester,
      () => File(p.join(destination.path, 'b.txt')).existsSync(),
    );

    expect(source.existsSync(), isFalse);
    expect(File(p.join(destination.path, 'b.txt')).readAsStringSync(), 'bye');
    expect(store.items, isEmpty);
    expect(find.textContaining('movido'), findsOneWidget);
  });

  testWidgets('offers to keep both when the destination exists', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('termup_clip_');
    addTearDown(() => root.deleteSync(recursive: true));
    final sourceDir = Directory(p.join(root.path, 'source'))..createSync();
    final source = File(p.join(sourceDir.path, 'c.txt'))
      ..writeAsStringSync('new');
    final destination = Directory(p.join(root.path, 'dest'))..createSync();
    File(p.join(destination.path, 'c.txt')).writeAsStringSync('old');

    final store = ClipboardStore();
    store.add(
      ClipboardItem(
        name: 'c.txt',
        path: source.path,
        isDirectory: false,
        operation: ClipboardOperation.copy,
        remote: false,
      ),
    );
    final controller = TerminalController(initialDirectory: destination.path);
    addTearDown(controller.dispose);

    await _pumpDrawer(
      tester,
      controller: controller,
      directory: destination.path,
      store: store,
      onChanged: () {},
    );

    await tester.tap(find.text('c.txt'));
    await tester.pumpAndSettle();
    expect(find.text('Já existe um item com esse nome'), findsOneWidget);

    await tester.tap(find.text('MANTER AMBOS'));
    await tester.pump();
    await _waitFor(
      tester,
      () => File(p.join(destination.path, 'c (1).txt')).existsSync(),
    );

    expect(File(p.join(destination.path, 'c.txt')).readAsStringSync(), 'old');
    expect(
      File(p.join(destination.path, 'c (1).txt')).readAsStringSync(),
      'new',
    );
  });
}
