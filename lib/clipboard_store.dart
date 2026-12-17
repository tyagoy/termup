import 'package:flutter/foundation.dart';

import 'ssh_session.dart';

/// Operation to apply when an item is pasted from the file clipboard.
enum ClipboardOperation { copy, move }

/// One file or folder queued in the file clipboard.
@immutable
class ClipboardItem {
  const ClipboardItem({
    required this.name,
    required this.path,
    required this.isDirectory,
    required this.operation,
    required this.remote,
    this.sshSession,
  });

  final String name;
  final String path;
  final bool isDirectory;
  final ClipboardOperation operation;

  /// Whether [path] lives on the remote host of an SSH session.
  final bool remote;

  /// Direct SSH session owning [path], when available (used for remote→local
  /// transfers even from a local tab).
  final SshSession? sshSession;

  String get operationLabel =>
      operation == ClipboardOperation.move ? 'Mover' : 'Copiar';

  @override
  bool operator ==(Object other) =>
      other is ClipboardItem &&
      other.name == name &&
      other.path == path &&
      other.isDirectory == isDirectory &&
      other.operation == operation &&
      other.remote == remote &&
      other.sshSession == sshSession;

  @override
  int get hashCode =>
      Object.hash(name, path, isDirectory, operation, remote, sshSession);
}

/// App-wide, bounded clipboard of copy/move file operations.
///
/// It is intentionally kept in memory: paths can disappear or change across
/// sessions, so the list is ephemeral and finite ([maxItems]).
class ClipboardStore extends ChangeNotifier {
  ClipboardStore({this.maxItems = 20}) : assert(maxItems > 0);

  final int maxItems;
  final List<ClipboardItem> _items = [];

  List<ClipboardItem> get items => List.unmodifiable(_items);

  /// Adds [item] at the top. Re-adding a path replaces its previous entry
  /// (and operation) instead of duplicating it; oldest entries are dropped
  /// beyond [maxItems].
  void add(ClipboardItem item) {
    _items.removeWhere(
      (existing) =>
          existing.path == item.path &&
          existing.remote == item.remote &&
          existing.sshSession == item.sshSession,
    );
    _items.insert(0, item);
    if (_items.length > maxItems) {
      _items.removeRange(maxItems, _items.length);
    }
    notifyListeners();
  }

  void remove(ClipboardItem item) {
    final before = _items.length;
    _items.removeWhere(
      (existing) =>
          existing.path == item.path &&
          existing.remote == item.remote &&
          existing.sshSession == item.sshSession,
    );
    if (_items.length != before) notifyListeners();
  }

  void clear() {
    if (_items.isEmpty) return;
    _items.clear();
    notifyListeners();
  }
}
