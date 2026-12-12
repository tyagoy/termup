import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:termup/favorites_store.dart';

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('termup_favorites_');
  });

  tearDown(() {
    root.deleteSync(recursive: true);
  });

  test('persists favorites and reloads them', () async {
    final file = p.join(root.path, 'favorites.json');
    final store = FavoritesStore(filePath: file);

    await store.save(const [
      FavoriteEntry(name: 'Home', path: '/home/tiago'),
      FavoriteEntry(name: 'Documentos', path: '/home/tiago/Documentos'),
    ]);

    final loaded = await FavoritesStore(filePath: file).load();

    expect(loaded, const [
      FavoriteEntry(name: 'Home', path: '/home/tiago'),
      FavoriteEntry(name: 'Documentos', path: '/home/tiago/Documentos'),
    ]);
  });

  test('an empty file is not reseeded', () async {
    final file = p.join(root.path, 'favorites.json');
    final store = FavoritesStore(filePath: file);

    await store.save(const []);

    expect(await FavoritesStore(filePath: file).load(), isEmpty);
  });
}
