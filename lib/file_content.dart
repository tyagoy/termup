import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'terminal_controller.dart';

/// Reads a binary file locally or through the active shell/SSH session.
Future<Uint8List> readBinaryFile({
  required TerminalController controller,
  required String path,
  required bool remote,
}) async {
  if (!remote) {
    return File(path).readAsBytes();
  }

  return controller.readRemoteFileBytes(path);
}

/// Reads a UTF-8 text file locally or through the active shell.
Future<String> readTextFile({
  required TerminalController controller,
  required String path,
  required bool remote,
}) async {
  final bytes = await readBinaryFile(
    controller: controller,
    path: path,
    remote: remote,
  );
  return utf8.decode(bytes, allowMalformed: true);
}

/// Writes a UTF-8 text file locally or through the active shell.
Future<void> writeTextFile({
  required TerminalController controller,
  required String path,
  required bool remote,
  required String content,
}) async {
  if (!remote) {
    await File(path).writeAsString(content);
    return;
  }

  await controller.writeRemoteTextFile(path, content);
}

/// Single-quotes [value] for a POSIX shell, escaping embedded quotes.
String quoteShellPath(String value) => "'${value.replaceAll("'", "'\\''")}'";
