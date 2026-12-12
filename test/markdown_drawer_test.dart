import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:termup/markdown_drawer.dart';
import 'package:termup/terminal_controller.dart';

void main() {
  testWidgets('renders a local markdown file in the drawer', (tester) async {
    final directory = Directory.systemTemp.createTempSync('termup_md_');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File(p.join(directory.path, 'README.md'));
    file.writeAsStringSync('# Hello\n\nThis is **Markdown**.');

    final controller = TerminalController(initialDirectory: directory.path);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarkdownDrawer(
            controller: controller,
            title: 'README.md',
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
      if (find.byType(MarkdownBody).evaluate().isNotEmpty) break;
    }

    expect(find.byType(MarkdownBody), findsOneWidget);
    final body = tester.widget<MarkdownBody>(find.byType(MarkdownBody));
    expect(body.data, contains('# Hello'));
    expect(body.data, contains('**Markdown**'));
    expect(find.text('README.md'), findsOneWidget);
  });
}
