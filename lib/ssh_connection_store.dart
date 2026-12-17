import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'script_store.dart' show defaultConfigDirectory;

/// A saved SSH connection profile.
///
/// Passwords are intentionally not stored; authentication is expected to use
/// a key file or the system ssh-agent.
@immutable
class SshConnection {
  const SshConnection({
    required this.id,
    required this.name,
    required this.host,
    this.port = 22,
    this.user = '',
    this.identityFile = '',
  });

  final String id;
  final String name;
  final String host;
  final int port;
  final String user;
  final String identityFile;

  String get target {
    final hostPart = user.isEmpty ? host : '$user@$host';
    return port == 22 ? hostPart : '$hostPart:$port';
  }

  SshConnection copyWith({
    String? id,
    String? name,
    String? host,
    int? port,
    String? user,
    String? identityFile,
  }) {
    return SshConnection(
      id: id ?? this.id,
      name: name ?? this.name,
      host: host ?? this.host,
      port: port ?? this.port,
      user: user ?? this.user,
      identityFile: identityFile ?? this.identityFile,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'host': host,
    'port': port,
    'user': user,
    'identityFile': identityFile,
  };

  static SshConnection? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final name = raw['name'];
    final host = raw['host'];
    if (id is! String ||
        id.trim().isEmpty ||
        name is! String ||
        name.trim().isEmpty ||
        host is! String ||
        host.trim().isEmpty) {
      return null;
    }
    final rawPort = raw['port'];
    final port = switch (rawPort) {
      int value => value,
      String value => int.tryParse(value.trim()) ?? 0,
      _ => 22,
    };
    if (port < 1 || port > 65535) return null;
    final rawUser = raw['user'];
    final rawIdentity = raw['identityFile'];
    return SshConnection(
      id: id.trim(),
      name: name.trim(),
      host: host.trim(),
      port: port,
      user: rawUser is String ? rawUser.trim() : '',
      identityFile: rawIdentity is String ? rawIdentity.trim() : '',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SshConnection &&
      other.id == id &&
      other.name == name &&
      other.host == host &&
      other.port == port &&
      other.user == user &&
      other.identityFile == identityFile;

  @override
  int get hashCode => Object.hash(id, name, host, port, user, identityFile);
}

String defaultSshConnectionsPath() =>
    p.join(defaultConfigDirectory(), 'ssh_connections.json');

/// Persistent catalog of configured SSH connections.
class SshConnectionStore extends ChangeNotifier {
  SshConnectionStore({String? filePath})
    : _file = File(filePath ?? defaultSshConnectionsPath());

  final File _file;
  List<SshConnection> _connections = const [];
  bool _loaded = false;
  String? _error;
  Future<void>? _pending;
  int _idSeed = 0;

  List<SshConnection> get connections => _connections;
  bool get isLoaded => _loaded;
  String? get error => _error;
  String get filePath => _file.path;

  Future<void> load() {
    final pending = _pending;
    if (pending != null) return pending;
    late final Future<void> future;
    future = _load().whenComplete(() {
      if (identical(_pending, future)) _pending = null;
    });
    _pending = future;
    return future;
  }

  Future<void> _load() async {
    try {
      if (await _file.exists()) {
        final decoded = jsonDecode(await _file.readAsString());
        final Object? rawList = switch (decoded) {
          Map map when map['connections'] is List => map['connections'],
          List list => list,
          _ => throw const FormatException('missing "connections" array'),
        };
        final parsed = <SshConnection>[];
        for (final raw in rawList as List) {
          final connection = SshConnection.fromJson(raw);
          if (connection != null) parsed.add(connection);
        }
        _connections = _sorted(parsed);
      } else {
        _connections = const [];
      }
      _error = null;
    } catch (_) {
      _connections = const [];
      _error = 'não foi possível ler ${_file.path}';
    }
    _loaded = true;
    notifyListeners();
  }

  Future<SshConnection> create({
    required String name,
    required String host,
    int port = 22,
    String user = '',
    String identityFile = '',
  }) async {
    final entry = SshConnection(
      id: _newId(),
      name: name.trim(),
      host: host.trim(),
      port: port,
      user: user.trim(),
      identityFile: identityFile.trim(),
    );
    final next = _sorted([..._connections, entry]);
    await _persist(next);
    _connections = next;
    _error = null;
    notifyListeners();
    return entry;
  }

  Future<void> update(SshConnection connection) async {
    final normalized = SshConnection(
      id: connection.id,
      name: connection.name.trim(),
      host: connection.host.trim(),
      port: connection.port,
      user: connection.user.trim(),
      identityFile: connection.identityFile.trim(),
    );
    final next = _sorted([
      for (final current in _connections)
        if (current.id == normalized.id) normalized else current,
    ]);
    await _persist(next);
    _connections = next;
    _error = null;
    notifyListeners();
  }

  Future<void> delete(SshConnection connection) async {
    final next = [
      for (final current in _connections)
        if (current.id != connection.id) current,
    ];
    await _persist(next);
    _connections = next;
    _error = null;
    notifyListeners();
  }

  Future<void> _persist(List<SshConnection> connections) async {
    await _file.parent.create(recursive: true);
    final payload = const JsonEncoder.withIndent('  ').convert({
      'version': 1,
      'connections': [
        for (final connection in connections) connection.toJson(),
      ],
    });
    final temporary = File('${_file.path}.tmp');
    await temporary.writeAsString('$payload\n', flush: true);
    await temporary.rename(_file.path);
  }

  List<SshConnection> _sorted(Iterable<SshConnection> connections) {
    final list = connections.toList();
    list.sort((a, b) {
      final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      if (byName != 0) return byName;
      final byHost = a.host.toLowerCase().compareTo(b.host.toLowerCase());
      if (byHost != 0) return byHost;
      return a.port.compareTo(b.port);
    });
    return list;
  }

  String _newId() => 'c${DateTime.now().microsecondsSinceEpoch}_${_idSeed++}';
}
