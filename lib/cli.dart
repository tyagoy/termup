import 'dart:io';

import 'package:path/path.dart' as p;

import 'script_store.dart';

/// Resolves the directories requested on the command line.
///
/// Accepts plain paths as well as `--directory`/`--dir`/`-C` (with either a
/// separate value or `--directory=...`). Files are mapped to their parent
/// folder, missing paths are ignored and duplicates are removed. This is what
/// the Nautilus "Abrir no TermUp" action uses to open one tab per folder.
List<String> launchDirectories(List<String> arguments) {
  final directories = <String>[];

  void add(String raw) {
    var value = raw.trim();
    if (value.isEmpty) return;

    if (value.startsWith('file://')) {
      try {
        value = Uri.parse(value).toFilePath();
      } catch (_) {
        return;
      }
    }

    value = p.normalize(p.absolute(expandScriptPath(value)));
    final type = FileSystemEntity.typeSync(value);
    final directory = switch (type) {
      FileSystemEntityType.directory => value,
      FileSystemEntityType.file => p.dirname(value),
      _ => null,
    };
    if (directory == null) return;
    if (!Directory(directory).existsSync()) return;
    if (!directories.contains(directory)) directories.add(directory);
  }

  for (var index = 0; index < arguments.length; index++) {
    final argument = arguments[index];
    if (argument == '--directory' || argument == '--dir' || argument == '-C') {
      if (index + 1 < arguments.length) add(arguments[++index]);
      continue;
    }
    if (argument.startsWith('--directory=')) {
      add(argument.substring('--directory='.length));
      continue;
    }
    if (argument.startsWith('--dir=')) {
      add(argument.substring('--dir='.length));
      continue;
    }
    if (argument.startsWith('-')) continue;
    add(argument);
  }

  return directories;
}
