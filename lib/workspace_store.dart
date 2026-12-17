import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'script_store.dart' show defaultConfigDirectory;

/// How a tab renders its workspace.
enum WorkspaceView { terminal, explorer }

/// Persisted state of one tab workspace.
@immutable
class WorkspaceTabState {
  const WorkspaceTabState({
    required this.directory,
    this.view = WorkspaceView.terminal,
    this.sshConnectionId,
    this.sshConnectionName,
  });

  final String directory;
  final WorkspaceView view;
  final String? sshConnectionId;
  final String? sshConnectionName;

  WorkspaceTabState copyWith({
    String? directory,
    WorkspaceView? view,
    String? sshConnectionId,
    String? sshConnectionName,
  }) {
    return WorkspaceTabState(
      directory: directory ?? this.directory,
      view: view ?? this.view,
      sshConnectionId: sshConnectionId ?? this.sshConnectionId,
      sshConnectionName: sshConnectionName ?? this.sshConnectionName,
    );
  }

  Map<String, Object?> toJson() => {
    'directory': directory,
    'view': view.name,
    if (sshConnectionId != null) 'sshConnectionId': sshConnectionId,
    if (sshConnectionName != null) 'sshConnectionName': sshConnectionName,
  };

  static WorkspaceTabState? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final directory = raw['directory'];
    if (directory is! String || directory.trim().isEmpty) return null;
    final view = raw['view'];
    final rawConnectionId = raw['sshConnectionId'];
    final rawConnectionName = raw['sshConnectionName'];
    final connectionId = rawConnectionId is String
        ? rawConnectionId.trim()
        : '';
    final connectionName = rawConnectionName is String
        ? rawConnectionName.trim()
        : '';
    return WorkspaceTabState(
      directory: directory.trim(),
      view: view == 'explorer'
          ? WorkspaceView.explorer
          : WorkspaceView.terminal,
      sshConnectionId: connectionId.isEmpty ? null : connectionId,
      sshConnectionName: connectionName.isEmpty ? null : connectionName,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is WorkspaceTabState &&
      other.directory == directory &&
      other.view == view &&
      other.sshConnectionId == sshConnectionId &&
      other.sshConnectionName == sshConnectionName;

  @override
  int get hashCode =>
      Object.hash(directory, view, sshConnectionId, sshConnectionName);
}

/// Persisted list of tabs plus the active index.
@immutable
class WorkspaceSnapshot {
  const WorkspaceSnapshot({required this.tabs, this.active = 0});

  final List<WorkspaceTabState> tabs;
  final int active;

  Map<String, Object?> toJson() => {
    'version': 1,
    'active': active,
    'tabs': [for (final tab in tabs) tab.toJson()],
  };

  static WorkspaceSnapshot? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final rawTabs = raw['tabs'];
    if (rawTabs is! List) return null;
    final tabs = <WorkspaceTabState>[];
    for (final item in rawTabs) {
      final tab = WorkspaceTabState.fromJson(item);
      if (tab != null) tabs.add(tab);
    }
    if (tabs.isEmpty) return null;
    final activeRaw = raw['active'];
    final active = activeRaw is int ? activeRaw.clamp(0, tabs.length - 1) : 0;
    return WorkspaceSnapshot(tabs: tabs, active: active);
  }
}

String defaultWorkspacesPath() =>
    p.join(defaultConfigDirectory(), 'workspaces.json');

/// Loads and persists the tabs and their workspace state.
class WorkspaceStore {
  WorkspaceStore({String? filePath})
    : _file = File(filePath ?? defaultWorkspacesPath());

  final File _file;
  Future<void> _pending = Future<void>.value();

  Future<WorkspaceSnapshot?> load() async {
    try {
      if (await _file.exists()) {
        final raw = jsonDecode(await _file.readAsString());
        return WorkspaceSnapshot.fromJson(raw);
      }
    } catch (_) {
      // Corrupt or unreadable state falls back to a fresh workspace.
    }
    return null;
  }

  Future<void> save(List<WorkspaceTabState> tabs, int active) {
    final snapshot = WorkspaceSnapshot(
      tabs: List<WorkspaceTabState>.of(tabs),
      active: active,
    );
    final next = _pending.then((_) => _write(snapshot));
    _pending = next;
    return next;
  }

  Future<void> _write(WorkspaceSnapshot snapshot) async {
    try {
      await _file.parent.create(recursive: true);
      final temporary = File('${_file.path}.tmp');
      await temporary.writeAsString(
        '${const JsonEncoder.withIndent('  ').convert(snapshot.toJson())}\n',
      );
      await temporary.rename(_file.path);
    } catch (_) {
      // Persistence is best effort; the app keeps running in memory.
    }
  }
}
