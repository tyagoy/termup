import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// Where a script is executed from. Stored per catalog entry.
enum RunContext {
  /// Run in whatever directory the shell is currently sitting in.
  pwd,

  /// Run inside the script's own folder (so relative files next to it work).
  scriptDirectory,
}

/// A script registered by the user: a display name plus the file to run.
@immutable
class ScriptEntry {
  const ScriptEntry({
    required this.id,
    required this.name,
    required this.path,
    this.context = RunContext.pwd,
    this.environment = const {},
  });

  final String id;
  final String name;
  final String path;

  /// Execution context chosen for this entry.
  final RunContext context;

  /// Extra environment variables applied only while the script runs.
  final Map<String, String> environment;

  String get fileName => p.basename(path);

  /// Lower-case extension, including the dot (`.sh`), or an empty string.
  String get extension => p.extension(path).toLowerCase();

  ScriptEntry copyWith({
    String? name,
    String? path,
    RunContext? context,
    Map<String, String>? environment,
  }) {
    return ScriptEntry(
      id: id,
      name: name ?? this.name,
      path: path ?? this.path,
      context: context ?? this.context,
      environment: Map.unmodifiable(environment ?? this.environment),
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'path': path,
    'context': context == RunContext.pwd ? 'pwd' : 'script',
    'environment': environment,
  };

  static ScriptEntry? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final name = raw['name'];
    final path = raw['path'];
    if (id is! String || name is! String || path is! String) return null;
    if (id.isEmpty || name.trim().isEmpty || path.trim().isEmpty) return null;
    final context = switch (raw['context']) {
      'script' || 'scriptDirectory' => RunContext.scriptDirectory,
      _ => RunContext.pwd,
    };
    final environment = <String, String>{};
    final rawEnvironment = raw['environment'];
    if (rawEnvironment is Map) {
      for (final entry in rawEnvironment.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is! String || value is! String) continue;
        if (!isValidEnvName(key)) continue;
        environment[key] = value;
      }
    }
    return ScriptEntry(
      id: id,
      name: name.trim(),
      path: path.trim(),
      context: context,
      environment: Map.unmodifiable(environment),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ScriptEntry &&
      other.id == id &&
      other.name == name &&
      other.path == path &&
      other.context == context &&
      mapEquals(other.environment, environment);

  @override
  int get hashCode => Object.hash(
    id,
    name,
    path,
    context,
    Object.hashAllUnordered(
      environment.entries.map((entry) => Object.hash(entry.key, entry.value)),
    ),
  );
}

final RegExp _envNamePattern = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');

/// Whether [name] can safely be emitted as a POSIX/PowerShell variable name.
bool isValidEnvName(String name) => _envNamePattern.hasMatch(name);

String defaultHomeDirectory() {
  final env = Platform.environment;
  final home = env['HOME'] ?? env['USERPROFILE'];
  if (home != null && home.isNotEmpty) return home;
  return Directory.current.path;
}

String defaultConfigDirectory() =>
    p.join(defaultHomeDirectory(), '.config', 'termup');

/// Config folder used by the previous app name (`flutter_term`).
String defaultPreviousConfigDirectory() =>
    p.join(defaultHomeDirectory(), '.config', 'flutter_term');

/// Registry file: name + path for every script known by the app.
String defaultRegistryPath() =>
    p.join(defaultConfigDirectory(), 'scripts.json');

/// Registry used by the previous app name (`flutter_term`).
String defaultPreviousRegistryPath() =>
    p.join(defaultPreviousConfigDirectory(), 'scripts.json');

/// Folder used by older versions; imported once when the registry is created.
String defaultLegacyScriptsDirectory() =>
    p.join(defaultPreviousConfigDirectory(), 'scripts');

/// Expands a leading `~` and normalizes separators.
String expandScriptPath(String raw) {
  var value = raw.trim();
  if (value == '~') {
    value = defaultHomeDirectory();
  } else if (value.startsWith('~/') || value.startsWith(r'~\')) {
    value = p.join(defaultHomeDirectory(), value.substring(2));
  }
  return p.normalize(value);
}

/// Persistent CRUD catalog of scripts.
///
/// Stored as JSON in `~/.config/termup/scripts.json`. On the very first
/// run (registry absent), files from the legacy scripts folder are imported
/// once so nothing is lost.
class ScriptStore extends ChangeNotifier {
  ScriptStore({
    String? filePath,
    String? legacyDirectory,
    String? previousRegistryPath,
  }) : _file = File(filePath ?? defaultRegistryPath()),
       _legacyDirectory = Directory(
         legacyDirectory ?? defaultLegacyScriptsDirectory(),
       ),
       _previousRegistry = previousRegistryPath != null
           ? File(previousRegistryPath)
           : (filePath == null ? File(defaultPreviousRegistryPath()) : null);

  final File _file;
  final Directory _legacyDirectory;
  final File? _previousRegistry;

  List<ScriptEntry> _entries = const [];
  bool _loaded = false;
  String? _error;
  Future<void>? _pending;
  int _idSeed = 0;

  List<ScriptEntry> get entries => List.unmodifiable(_entries);
  bool get isLoaded => _loaded;
  String? get error => _error;
  String get filePath => _file.path;

  /// Reads the registry, creating it (and importing the legacy folder) on the
  /// first run.
  Future<void> load({bool seedLegacyIfMissing = true}) {
    final pending = _pending;
    if (pending != null) return pending;
    late final Future<void> future;
    future = _load(seedLegacyIfMissing: seedLegacyIfMissing).whenComplete(() {
      if (identical(_pending, future)) _pending = null;
    });
    _pending = future;
    return future;
  }

  Future<void> _load({required bool seedLegacyIfMissing}) async {
    try {
      await _migratePreviousRegistry();
      if (await _file.exists()) {
        final decoded = jsonDecode(await _file.readAsString());
        if (decoded is! Map<String, Object?>) {
          throw const FormatException('registry is not a JSON object');
        }
        final rawList = decoded['scripts'];
        if (rawList is! List) {
          throw const FormatException('missing "scripts" array');
        }
        final parsed = <ScriptEntry>[];
        for (final raw in rawList) {
          final entry = ScriptEntry.tryParse(raw);
          if (entry != null) parsed.add(entry);
        }
        _entries = _sorted(parsed);
        _error = null;
      } else if (seedLegacyIfMissing) {
        _entries = _sorted(await _importLegacy());
        _error = null;
        await _persist();
      } else {
        _entries = const [];
        _error = null;
      }
    } catch (_) {
      _entries = const [];
      _error = 'não foi possível ler ${_file.path}';
    }
    _loaded = true;
    notifyListeners();
  }

  Future<ScriptEntry> create({
    required String name,
    required String path,
    RunContext context = RunContext.pwd,
    Map<String, String> environment = const {},
  }) async {
    final entry = ScriptEntry(
      id: _newId(),
      name: name.trim(),
      path: expandScriptPath(path),
      context: context,
      environment: Map.unmodifiable(environment),
    );
    _entries = _sorted([..._entries, entry]);
    await _persist();
    notifyListeners();
    return entry;
  }

  Future<void> update(ScriptEntry entry) async {
    final normalized = ScriptEntry(
      id: entry.id,
      name: entry.name.trim(),
      path: expandScriptPath(entry.path),
      context: entry.context,
      environment: Map.unmodifiable(entry.environment),
    );
    _entries = _sorted([
      for (final current in _entries)
        if (current.id == normalized.id) normalized else current,
    ]);
    await _persist();
    notifyListeners();
  }

  Future<void> delete(ScriptEntry entry) async {
    _entries = _entries.where((current) => current.id != entry.id).toList();
    await _persist();
    notifyListeners();
  }

  /// Re-reads the file from disk (e.g. after editing it by hand).
  Future<void> refresh() => load(seedLegacyIfMissing: false);

  /// Copies the catalog of the previous app name once, so renaming the
  /// project does not lose the user's scripts.
  Future<void> _migratePreviousRegistry() async {
    final previous = _previousRegistry;
    if (previous == null) return;
    if (await _file.exists()) return;
    if (!await previous.exists()) return;
    await _file.parent.create(recursive: true);
    await previous.copy(_file.path);
  }

  Future<List<ScriptEntry>> _importLegacy() async {
    if (!await _legacyDirectory.exists()) return const [];
    final imported = <ScriptEntry>[];
    try {
      await for (final entity in _legacyDirectory.list(followLinks: false)) {
        final fileName = p.basename(entity.path);
        if (fileName.startsWith('.')) continue;
        try {
          final stat = await entity.stat();
          if (stat.type != FileSystemEntityType.file) continue;
        } on FileSystemException {
          continue;
        }
        imported.add(
          ScriptEntry(
            id: _newId(),
            name: p.basenameWithoutExtension(fileName),
            path: entity.path,
          ),
        );
      }
    } on FileSystemException {
      // Folder vanished mid-listing: keep what was read.
    }
    return imported;
  }

  Future<void> _persist() async {
    await _file.parent.create(recursive: true);
    final payload = const JsonEncoder.withIndent('  ').convert({
      'version': 1,
      'scripts': [for (final entry in _entries) entry.toJson()],
    });
    final temp = File('${_file.path}.tmp');
    await temp.writeAsString('$payload\n', flush: true);
    await temp.rename(_file.path);
  }

  List<ScriptEntry> _sorted(Iterable<ScriptEntry> entries) {
    final list = entries.toList();
    list.sort((a, b) {
      final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return byName != 0
          ? byName
          : a.path.toLowerCase().compareTo(b.path.toLowerCase());
    });
    return list;
  }

  String _newId() => 's${DateTime.now().microsecondsSinceEpoch}_${_idSeed++}';
}
