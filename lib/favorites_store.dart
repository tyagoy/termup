import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'script_store.dart' show defaultConfigDirectory, defaultHomeDirectory;

/// A path pinned by the user in the files drawer sidebar.
@immutable
class FavoriteEntry {
  const FavoriteEntry({required this.name, required this.path});

  final String name;
  final String path;

  Map<String, Object?> toJson() => {'name': name, 'path': path};

  static FavoriteEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name'];
    final path = raw['path'];
    if (name is! String || path is! String) return null;
    final cleanName = name.trim();
    final cleanPath = path.trim();
    if (cleanName.isEmpty || cleanPath.isEmpty) return null;
    return FavoriteEntry(name: cleanName, path: cleanPath);
  }

  @override
  bool operator ==(Object other) =>
      other is FavoriteEntry && other.name == name && other.path == path;

  @override
  int get hashCode => Object.hash(name, path);
}

String defaultFavoritesPath() =>
    p.join(defaultConfigDirectory(), 'favorites.json');

/// Persists the sidebar favorites; the first run seeds the common folders.
class FavoritesStore {
  FavoritesStore({String? filePath})
    : _file = File(filePath ?? defaultFavoritesPath());

  final File _file;

  Future<List<FavoriteEntry>> load() async {
    try {
      if (await _file.exists()) {
        final raw = jsonDecode(await _file.readAsString());
        if (raw is List) {
          return [for (final item in raw) ?FavoriteEntry.fromJson(item)];
        }
      }
    } catch (_) {
      // Fall through to the seed below.
    }

    final seeded = _seed();
    await save(seeded);
    return seeded;
  }

  Future<void> save(List<FavoriteEntry> entries) async {
    try {
      await _file.parent.create(recursive: true);
      final temporary = File('${_file.path}.tmp');
      await temporary.writeAsString(
        '${const JsonEncoder.withIndent('  ').convert([for (final entry in entries) entry.toJson()])}\n',
      );
      await temporary.rename(_file.path);
    } catch (_) {
      // Favorites are best effort; the drawer keeps working without them.
    }
  }

  List<FavoriteEntry> _seed() {
    final home = defaultHomeDirectory();
    final entries = <FavoriteEntry>[FavoriteEntry(name: 'Home', path: home)];

    void add(String name, List<String> candidates) {
      for (final candidate in candidates) {
        if (Directory(candidate).existsSync()) {
          entries.add(FavoriteEntry(name: name, path: candidate));
          return;
        }
      }
    }

    add('Documentos', [p.join(home, 'Documentos'), p.join(home, 'Documents')]);
    add('Downloads', [p.join(home, 'Downloads')]);
    add('Imagens', [p.join(home, 'Imagens'), p.join(home, 'Pictures')]);
    add('Músicas', [p.join(home, 'Músicas'), p.join(home, 'Music')]);
    add('Vídeos', [p.join(home, 'Vídeos'), p.join(home, 'Videos')]);
    add('Área de Trabalho', [
      p.join(home, 'Área de Trabalho'),
      p.join(home, 'Desktop'),
    ]);

    return entries;
  }
}
