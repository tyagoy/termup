import 'dart:convert';
import 'dart:io';

import 'terminal_controller.dart';

/// Reads a UTF-8 text file locally or through the active shell.
Future<String> readTextFile({
  required TerminalController controller,
  required String path,
  required bool remote,
}) async {
  if (!remote) {
    final bytes = await File(path).readAsBytes();
    return utf8.decode(bytes, allowMalformed: true);
  }

  final output = await controller.runShellCommand(
    'base64 < ${quoteShellPath(path)}',
    hideTrailingPrompt: true,
    timeout: const Duration(seconds: 20),
  );
  if (output == null) throw StateError('read failed');
  final encoded = output.replaceAll(RegExp(r'\s'), '');
  final bytes = encoded.isEmpty ? <int>[] : base64Decode(encoded);
  return utf8.decode(bytes, allowMalformed: true);
}

/// Single-quotes [value] for a POSIX shell, escaping embedded quotes.
String quoteShellPath(String value) => "'${value.replaceAll("'", "'\\''")}'";
