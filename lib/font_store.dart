import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'script_store.dart' show defaultConfigDirectory;

/// A font file imported by the user and registered under [family].
@immutable
class ImportedFont {
  const ImportedFont({required this.family, required this.path});

  /// Family name used by Flutter and by the terminal.
  final String family;

  /// Absolute path of the copied font file.
  final String path;

  Map<String, Object?> toJson() => {'family': family, 'path': path};

  static ImportedFont? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final family = raw['family'];
    final path = raw['path'];
    if (family is! String || path is! String) return null;
    final cleanFamily = family.trim();
    final cleanPath = path.trim();
    if (cleanFamily.isEmpty || cleanPath.isEmpty) return null;
    return ImportedFont(family: cleanFamily, path: cleanPath);
  }

  @override
  bool operator ==(Object other) =>
      other is ImportedFont && other.family == family && other.path == path;

  @override
  int get hashCode => Object.hash(family, path);
}

/// Registers [fonts] in Flutter's font collection.
///
/// Missing or invalid files are skipped so a removed font never breaks the app.
Future<void> loadImportedFonts(Iterable<ImportedFont> fonts) async {
  for (final font in fonts) {
    try {
      final bytes = await File(font.path).readAsBytes();
      final loader = FontLoader(font.family)
        ..addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
      await loader.load();
    } catch (_) {
      // Keep the remaining fonts available.
    }
  }
}

/// Copies [source] into the app config folder and returns its registration.
///
/// [reservedFamilies] avoids clashing with bundled, system or previously
/// imported families by appending a counter to the file name.
Future<ImportedFont> importFontFile(
  String source, {
  Set<String> reservedFamilies = const {},
}) async {
  final directory = Directory(p.join(defaultConfigDirectory(), 'fonts'));
  await directory.create(recursive: true);

  final extension = p.extension(source).toLowerCase();
  final base = p.basenameWithoutExtension(source).trim();
  final root = base.isEmpty ? 'Fonte importada' : base;
  var family = root;
  var counter = 2;
  while (reservedFamilies.contains(family)) {
    family = '$root $counter';
    counter++;
  }

  final target = p.join(
    directory.path,
    '${DateTime.now().microsecondsSinceEpoch}$extension',
  );
  await File(source).copy(target);
  return ImportedFont(family: family, path: target);
}
