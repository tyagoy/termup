import 'dart:io';

import 'package:path/path.dart' as p;

import 'file_content.dart' show quoteShellPath;
import 'terminal_controller.dart';

/// Whether a local file, folder or link exists at [path] (without following
/// the final link).
bool localPathExists(String path) =>
    FileSystemEntity.typeSync(path, followLinks: false) !=
    FileSystemEntityType.notFound;

/// Finds a free local destination name in [directory], using `nome (1)`,
/// `nome (2)`, ... when [name] is already taken.
String uniqueLocalDestination(
  String directory,
  String name, {
  required bool isDirectory,
}) {
  var candidate = p.join(directory, name);
  if (!localPathExists(candidate)) return candidate;
  final base = isDirectory ? name : p.basenameWithoutExtension(name);
  final extension = isDirectory ? '' : p.extension(name);
  for (var index = 1; ; index++) {
    final nextName = extension.isEmpty
        ? '$base ($index)'
        : '$base ($index)$extension';
    candidate = p.join(directory, nextName);
    if (!localPathExists(candidate)) return candidate;
  }
}

Future<void> deleteLocalPath(String path) async {
  final type = FileSystemEntity.typeSync(path, followLinks: false);
  if (type == FileSystemEntityType.notFound) return;
  if (type == FileSystemEntityType.directory) {
    await Directory(path).delete(recursive: true);
  } else if (type == FileSystemEntityType.link) {
    await Link(path).delete();
  } else {
    await File(path).delete();
  }
}

Future<void> copyLocalPath(
  String source,
  String destination, {
  bool overwrite = false,
}) async {
  final type = _checkedLocalType(source);
  if (overwrite) await deleteLocalPath(destination);
  switch (type) {
    case FileSystemEntityType.directory:
      await _copyLocalDirectory(Directory(source), Directory(destination));
    case FileSystemEntityType.link:
      await Link(destination).create(await Link(source).target());
    case FileSystemEntityType.file:
      await File(source).copy(destination);
    default:
      throw FileSystemException('tipo de arquivo não suportado', source);
  }
}

FileSystemEntityType _checkedLocalType(String source) {
  final type = FileSystemEntity.typeSync(source, followLinks: false);
  if (type == FileSystemEntityType.notFound) {
    throw FileSystemException('origem não encontrada', source);
  }
  if (type != FileSystemEntityType.directory &&
      type != FileSystemEntityType.file &&
      type != FileSystemEntityType.link) {
    throw FileSystemException('tipo de arquivo não suportado', source);
  }
  return type;
}

Future<void> moveLocalPath(
  String source,
  String destination, {
  bool overwrite = false,
}) async {
  final type = _checkedLocalType(source);
  if (overwrite) await deleteLocalPath(destination);
  try {
    switch (type) {
      case FileSystemEntityType.directory:
        await Directory(source).rename(destination);
      case FileSystemEntityType.link:
        await Link(source).rename(destination);
      case FileSystemEntityType.file:
        await File(source).rename(destination);
      default:
        throw FileSystemException('tipo de arquivo não suportado', source);
    }
  } on FileSystemException {
    // Cross-device move (rename fails with EXDEV): copy, then delete source.
    await copyLocalPath(source, destination);
    await deleteLocalPath(source);
  }
}

Future<void> _copyLocalDirectory(
  Directory source,
  Directory destination,
) async {
  await destination.create(recursive: true);
  await for (final entity in source.list(followLinks: false)) {
    final name = p.basename(entity.path);
    final target = p.join(destination.path, name);
    if (entity is Directory) {
      await _copyLocalDirectory(entity, Directory(target));
    } else if (entity is File) {
      await entity.copy(target);
    } else if (entity is Link) {
      await Link(target).create(await entity.target());
    }
  }
}

Future<bool> remotePathExists(TerminalController controller, String path) =>
    controller.shellPathExists(path);

Future<String> uniqueRemoteDestination(
  TerminalController controller,
  String directory,
  String name, {
  required bool isDirectory,
}) async {
  var candidate = p.posix.join(directory, name);
  if (!await controller.shellPathExists(candidate)) return candidate;
  final base = isDirectory ? name : p.posix.basenameWithoutExtension(name);
  final extension = isDirectory ? '' : p.posix.extension(name);
  for (var index = 1; ; index++) {
    final nextName = extension.isEmpty
        ? '$base ($index)'
        : '$base ($index)$extension';
    candidate = p.posix.join(directory, nextName);
    if (!await controller.shellPathExists(candidate)) return candidate;
  }
}

Future<void> _runRemoteTransfer(
  TerminalController controller,
  String command,
) async {
  const marker = '__TERMUP_TRANSFER_OK__';
  final output = await controller.runShellCommand(
    '$command && printf "$marker"',
    hideTrailingPrompt: true,
    timeout: const Duration(seconds: 60),
  );
  if (output == null || !output.contains(marker)) {
    throw StateError('remote transfer failed');
  }
}

Future<void> copyRemotePath(
  TerminalController controller,
  String source,
  String destination, {
  bool overwrite = false,
}) async {
  if (!await controller.shellPathExists(source)) {
    throw StateError('source missing');
  }
  if (overwrite) {
    await _runRemoteTransfer(
      controller,
      'rm -rf -- ${quoteShellPath(destination)}',
    );
  }
  await _runRemoteTransfer(
    controller,
    'cp -a -- ${quoteShellPath(source)} ${quoteShellPath(destination)}',
  );
}

Future<void> moveRemotePath(
  TerminalController controller,
  String source,
  String destination, {
  bool overwrite = false,
}) async {
  if (!await controller.shellPathExists(source)) {
    throw StateError('source missing');
  }
  if (overwrite) {
    await _runRemoteTransfer(
      controller,
      'rm -rf -- ${quoteShellPath(destination)}',
    );
  }
  await _runRemoteTransfer(
    controller,
    'mv -- ${quoteShellPath(source)} ${quoteShellPath(destination)}',
  );
}
