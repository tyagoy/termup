import 'dart:io';

import 'package:path/path.dart' as p;

import 'file_content.dart' show quoteShellPath;
import 'ssh_session.dart';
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

/// Copies a local file, folder or link to the remote host over SFTP.
Future<void> copyLocalToRemotePath(
  SshSession session,
  String source,
  String destination, {
  bool overwrite = false,
}) async {
  final type = _checkedLocalType(source);
  if (overwrite) await session.deleteRecursive(destination);
  switch (type) {
    case FileSystemEntityType.directory:
      await _uploadDirectory(session, Directory(source), destination);
    case FileSystemEntityType.link:
      final target = await Link(source).target();
      await session.createLink(target, destination);
    case FileSystemEntityType.file:
      await session.uploadFile(source, destination, overwrite: true);
    default:
      throw FileSystemException('tipo de arquivo não suportado', source);
  }
}

Future<void> moveLocalToRemotePath(
  SshSession session,
  String source,
  String destination, {
  bool overwrite = false,
}) async {
  await copyLocalToRemotePath(
    session,
    source,
    destination,
    overwrite: overwrite,
  );
  await deleteLocalPath(source);
}

Future<void> _uploadDirectory(
  SshSession session,
  Directory source,
  String destination,
) async {
  await session.createDirectory(destination);
  await for (final entity in source.list(followLinks: false)) {
    final name = p.basename(entity.path);
    final target = p.posix.join(destination, name);
    if (entity is Directory) {
      await _uploadDirectory(session, entity, target);
    } else if (entity is File) {
      await session.uploadFile(entity.path, target);
    } else if (entity is Link) {
      await session.createLink(await entity.target(), target);
    }
  }
}

/// Copies a remote file, folder or link to the local computer over SFTP.
Future<void> copyRemoteToLocalPath(
  SshSession session,
  String source,
  String destination, {
  bool overwrite = false,
}) async {
  final type = await session.remoteType(source, followLink: false);
  if (type == FileSystemEntityType.notFound) {
    throw FileSystemException('origem não encontrada', source);
  }
  if (overwrite) await deleteLocalPath(destination);
  switch (type) {
    case FileSystemEntityType.directory:
      await _downloadDirectory(session, source, Directory(destination));
    case FileSystemEntityType.link:
      final target = await session.readLink(source);
      await Link(destination).create(target);
    case FileSystemEntityType.file:
      await session.downloadFile(source, destination, overwrite: true);
    default:
      throw FileSystemException('tipo de arquivo não suportado', source);
  }
}

Future<void> moveRemoteToLocalPath(
  SshSession session,
  String source,
  String destination, {
  bool overwrite = false,
}) async {
  await copyRemoteToLocalPath(
    session,
    source,
    destination,
    overwrite: overwrite,
  );
  await session.deleteRecursive(source);
}

Future<void> _downloadDirectory(
  SshSession session,
  String source,
  Directory destination,
) async {
  await destination.create(recursive: true);
  final entries = await session.listDirectory(source);
  for (final entry in entries) {
    final name = entry.filename;
    if (name.isEmpty || name == '.' || name == '..') continue;
    final remotePath = p.posix.join(source, name);
    final localPath = p.join(destination.path, name);
    final type = await session.remoteType(remotePath, followLink: false);
    if (type == FileSystemEntityType.directory) {
      await _downloadDirectory(session, remotePath, Directory(localPath));
    } else if (type == FileSystemEntityType.link) {
      final target = await session.readLink(remotePath);
      await Link(localPath).create(target);
    } else if (type == FileSystemEntityType.file) {
      await session.downloadFile(remotePath, localPath);
    }
  }
}
