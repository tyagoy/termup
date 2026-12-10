import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:termup/cli.dart';

void main() {
  late Directory root;
  late Directory first;
  late Directory second;
  late File file;

  setUp(() {
    root = Directory.systemTemp.createTempSync('termup_cli_');
    first = Directory(p.join(root.path, 'first'))..createSync();
    second = Directory(p.join(root.path, 'second'))..createSync();
    file = File(p.join(first.path, 'script.sh'))..writeAsStringSync('echo hi');
  });

  tearDown(() {
    root.deleteSync(recursive: true);
  });

  test('uses a plain directory argument', () {
    expect(launchDirectories([first.path]), [first.path]);
  });

  test('accepts --directory, --dir and -C', () {
    expect(launchDirectories(['--directory', first.path]), [first.path]);
    expect(launchDirectories(['--dir=${second.path}']), [second.path]);
    expect(launchDirectories(['-C', first.path]), [first.path]);
  });

  test('maps a selected file to its parent folder', () {
    expect(launchDirectories([file.path]), [first.path]);
  });

  test('opens one tab per unique folder and ignores invalid paths', () {
    final result = launchDirectories([
      first.path,
      second.path,
      file.path,
      first.path,
      p.join(root.path, 'missing'),
      '--some-flutter-flag',
    ]);
    expect(result, [first.path, second.path]);
  });
}
