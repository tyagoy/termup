import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'terminal_controller.dart';

/// Reads a binary file locally or through the active shell.
Future<Uint8List> readBinaryFile({
  required TerminalController controller,
  required String path,
  required bool remote,
}) async {
  if (!remote) {
    return File(path).readAsBytes();
  }

  final output = await controller.runShellCommand(
    'base64 < ${quoteShellPath(path)}',
    hideTrailingPrompt: true,
    timeout: const Duration(seconds: 30),
  );
  if (output == null) throw StateError('read failed');
  final encoded = output.replaceAll(RegExp(r'\s'), '');
  return encoded.isEmpty ? Uint8List(0) : base64Decode(encoded);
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

/// Single-quotes [value] for a POSIX shell, escaping embedded quotes.
String quoteShellPath(String value) => "'${value.replaceAll("'", "'\\''")}'";
