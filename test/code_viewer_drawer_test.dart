import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:re_editor/re_editor.dart';

import 'package:termup/code_viewer_drawer.dart';
import 'package:termup/terminal_controller.dart';

void main() {
  testWidgets('renders a code file in the drawer', (tester) async {
    final directory = Directory.systemTemp.createTempSync('termup_code_');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File(p.join(directory.path, 'main.dart'));
    file.writeAsStringSync('void main() {}\n');

    final controller = TerminalController(initialDirectory: directory.path);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CodeViewerDrawer(
            controller: controller,
            title: 'main.dart',
            path: file.path,
            remote: false,
          ),
        ),
      ),
    );

    for (var attempt = 0; attempt < 25; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      if (find.byType(CodeEditor).evaluate().isNotEmpty) break;
    }

    expect(find.byType(CodeEditor), findsOneWidget);
    final editor = tester.widget<CodeEditor>(find.byType(CodeEditor));
    expect(editor.controller?.text, contains('void main'));
    expect(find.text('main.dart'), findsOneWidget);
  });
}
