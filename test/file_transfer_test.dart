import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:termup/file_transfer.dart';

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('termup_transfer_');
  });

  tearDown(() {
    root.deleteSync(recursive: true);
  });

  test('copies files and directories locally', () async {
    final source = Directory(p.join(root.path, 'source'))..createSync();
    File(p.join(source.path, 'file.txt')).writeAsStringSync('hello');
    final nested = Directory(p.join(source.path, 'nested'))..createSync();
    File(p.join(nested.path, 'child.txt')).writeAsStringSync('child');
    final destination = p.join(root.path, 'copy');

    await copyLocalPath(source.path, destination);

    expect(File(p.join(destination, 'file.txt')).readAsStringSync(), 'hello');
    expect(
      File(p.join(destination, 'nested', 'child.txt')).readAsStringSync(),
      'child',
    );
  });

  test('moves files and directories locally', () async {
    final source = File(p.join(root.path, 'move.txt'))
      ..writeAsStringSync('moving');
    final destination = p.join(root.path, 'moved.txt');

    await moveLocalPath(source.path, destination);

    expect(source.existsSync(), isFalse);
    expect(File(destination).readAsStringSync(), 'moving');
  });

  test('overwrites an existing directory when requested', () async {
    final source = Directory(p.join(root.path, 'source'))..createSync();
    File(p.join(source.path, 'fresh.txt')).writeAsStringSync('new');
    final destination = Directory(p.join(root.path, 'dest'))..createSync();
    File(p.join(destination.path, 'old.txt')).writeAsStringSync('old');

    await copyLocalPath(source.path, destination.path, overwrite: true);

    expect(File(p.join(destination.path, 'fresh.txt')).existsSync(), isTrue);
    expect(File(p.join(destination.path, 'old.txt')).existsSync(), isFalse);
  });

  test('generates unique local destination names', () {
    final directory = Directory(p.join(root.path, 'dest'))..createSync();
    File(p.join(directory.path, 'photo.png')).writeAsStringSync('a');

    expect(
      uniqueLocalDestination(directory.path, 'photo.png', isDirectory: false),
      p.join(directory.path, 'photo (1).png'),
    );
    File(p.join(directory.path, 'photo (1).png')).writeAsStringSync('b');
    expect(
      uniqueLocalDestination(directory.path, 'photo.png', isDirectory: false),
      p.join(directory.path, 'photo (2).png'),
    );

    Directory(p.join(directory.path, 'folder')).createSync();
    expect(
      uniqueLocalDestination(directory.path, 'folder', isDirectory: true),
      p.join(directory.path, 'folder (1)'),
    );
  });
}
