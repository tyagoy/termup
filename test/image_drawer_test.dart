import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:termup/image_drawer.dart';
import 'package:termup/terminal_controller.dart';

// A valid 2x2 PNG generated with ImageMagick.
const String _pngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACAQMAAABIeJ9nAAAAIGNIUk0AAHomAACAhAAA'
    '+gAAAIDoAAB1MAAA6mAAADqYAAAXcJy6UTwAAAADUExURTNmzCAiJKkAAAAHdElNRQfq'
    'DA4FCCJFVgFxAAAAJXRFWHRkYXRlOmNyZWF0ZQAyMDI2LTEyLTE0VDA1OjA4OjM0KzAw'
    'OjAwSBFWFgAAACV0RVh0ZGF0ZTptb2RpZnkAMjAyNi0xMi0xNFQwNTowODozNCswMDow'
    'MDlM7qoAAAAodEVYdGRhdGU6dGltZXN0YW1wADIwMjYtMTItMTRUMDU6MDg6MzQrMDA6'
    'MDBuWc91AAAADElEQVQI12NgYGAAAAAEAAEnNCcKAAAAAElFTkSuQmCC';

void main() {
  testWidgets('shows a single image and lazily builds the vertical list', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('termup_images_');
    addTearDown(() => directory.deleteSync(recursive: true));

    final bytes = base64Decode(_pngBase64);
    final first = File(p.join(directory.path, 'a.png'))
      ..writeAsBytesSync(bytes);
    final second = File(p.join(directory.path, 'b.png'))
      ..writeAsBytesSync(bytes);
    final extra = [
      for (var index = 0; index < 8; index++)
        File(p.join(directory.path, 'image_$index.png'))
          ..writeAsBytesSync(bytes),
    ];
    final images = [
      first.path,
      second.path,
      for (final file in extra) file.path,
    ];

    final controller = TerminalController(initialDirectory: directory.path);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ImageDrawer(
            controller: controller,
            title: 'a.png',
            initialPath: first.path,
            images: images,
            remote: false,
          ),
        ),
      ),
    );

    for (var attempt = 0; attempt < 40; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      if (find.byType(Image).evaluate().isNotEmpty) break;
    }

    expect(find.byType(Image), findsOneWidget);
    expect(find.text('a.png'), findsWidgets);
    expect(find.text('1 / 10'), findsWidgets);

    await tester.tap(find.byTooltip('Lista de imagens'));
    await tester.pump();

    for (var attempt = 0; attempt < 40; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      if (find.byType(Image).evaluate().isNotEmpty) break;
    }

    final built = find.byType(Image).evaluate().length;
    expect(built, greaterThan(0));
    expect(built, lessThan(images.length));
  });
}
