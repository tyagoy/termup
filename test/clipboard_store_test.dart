import 'package:flutter_test/flutter_test.dart';

import 'package:termup/clipboard_store.dart';

ClipboardItem _item(
  String path, {
  ClipboardOperation operation = ClipboardOperation.copy,
  bool remote = false,
}) {
  return ClipboardItem(
    name: path.split('/').last,
    path: path,
    isDirectory: false,
    operation: operation,
    remote: remote,
  );
}

void main() {
  test('adds most recent first, dedupes and caps the list', () {
    final store = ClipboardStore(maxItems: 3);

    store.add(_item('/a'));
    store.add(_item('/b'));
    store.add(_item('/c'));
    expect(store.items.map((item) => item.path), ['/c', '/b', '/a']);

    store.add(_item('/b', operation: ClipboardOperation.move));
    expect(store.items.map((item) => item.path), ['/b', '/c', '/a']);
    expect(store.items.first.operation, ClipboardOperation.move);

    store.add(_item('/d'));
    expect(store.items.map((item) => item.path), ['/d', '/b', '/c']);

    store.add(_item('/c', remote: true));
    expect(store.items.map((item) => item.path), ['/c', '/d', '/b']);
    expect(store.items.first.remote, isTrue);
  });

  test('remove and clear notify listeners only when changed', () {
    final store = ClipboardStore();
    var notifications = 0;
    store.addListener(() => notifications++);

    store.add(_item('/a'));
    expect(notifications, 1);

    store.remove(_item('/missing'));
    expect(notifications, 1);

    store.remove(_item('/a'));
    expect(notifications, 2);
    expect(store.items, isEmpty);

    store.clear();
    expect(notifications, 2);

    store.add(_item('/b'));
    store.clear();
    expect(notifications, 4);
    expect(store.items, isEmpty);
  });
}
