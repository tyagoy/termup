import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:termup/script_store.dart';
import 'package:termup/terminal_controller.dart';

/// End-to-end check against a real shell + real pty.
///
/// Opt-in because it needs the native pty library of a Linux build:
///
/// ```sh
/// flutter build linux --debug
/// TERMUP_E2E=1 \
/// LD_LIBRARY_PATH=build/linux/x64/debug/bundle/lib \
///   flutter test test/pty_integration_test.dart
/// ```
void main() {
  final enabled = Platform.environment['TERMUP_E2E'] == '1';

  test(
    'real pty: prompt, pwd tracking and script execution contexts',
    () async {
      final dir = Directory.systemTemp.createTempSync('termup_e2e_');
      addTearDown(() => dir.deleteSync(recursive: true));

      File(
        p.join(dir.path, 'sibling.txt'),
      ).writeAsStringSync('neighbor file loaded');
      final scriptPath = p.join(dir.path, 'relative.sh');
      File(scriptPath).writeAsStringSync(
        '#!/usr/bin/env bash\n'
        'echo "got: \$(cat sibling.txt)"\n'
        'echo "cwd: \$PWD"\n',
      );
      Process.runSync('chmod', ['+x', scriptPath]);

      final controller = TerminalController(initialDirectory: dir.path);
      addTearDown(controller.dispose);
      // Headless: widen so long commands don't wrap while we read the buffer.
      controller.terminal.resize(160, 40);
      await controller.start();

      // The shell is alive and responsive.
      controller.write('echo __RDY__\r');
      await _waitForLine(controller, '__RDY__');
      expect(controller.isRunning, isTrue);
      expect(controller.shellName, isNotEmpty);

      // Terminal resize reaches the pty (TerminalView.onResize path).
      controller.terminal.resize(100, 30);
      await _settle();
      controller.write('stty size\r');
      await _waitForLine(controller, '30 100');
      controller.terminal.resize(140, 40);
      await _settle();
      controller.write('stty size\r');
      await _waitForLine(controller, '40 140');

      // scriptDirectory context: the sibling relative file must resolve.
      final script = ScriptEntry(
        id: 'e2e',
        name: 'relative',
        path: scriptPath,
        context: RunContext.scriptDirectory,
      );
      controller.runScript(script);
      await _waitForLine(controller, 'got: neighbor file loaded');
      await _waitForLine(controller, 'cwd: ${dir.path}');
      await _settle();

      // pwd context: the shell's live directory is tracked via /proc or lsof.
      controller.write('cd /tmp\r');
      controller.write('echo __PWD__\r');
      await _waitForLine(controller, '__PWD__');
      expect(await controller.resolveCurrentDirectory(), '/tmp');
      await _settle();

      controller.write('cd ${dir.path}\r');
      controller.write('echo __PWD2__\r');
      await _waitForLine(controller, '__PWD2__');
      await _settle();
      controller.runScript(script.copyWith(context: RunContext.pwd));
      await _waitForLine(controller, 'cwd: ${dir.path}');
      await _settle();

      // A non-executable python file goes through the interpreter.
      final pyPath = p.join(dir.path, 'probe.py');
      File(pyPath).writeAsStringSync('print("python ran")\n');
      controller.runScript(
        ScriptEntry(
          id: 'e2e-py',
          name: 'probe',
          path: pyPath,
          context: RunContext.scriptDirectory,
        ),
      );
      await _waitForLine(controller, 'python ran');
    },
    skip: enabled
        ? false
        : 'set TERMUP_E2E=1 and LD_LIBRARY_PATH to the Linux bundle lib',
    timeout: const Timeout(Duration(seconds: 40)),
  );
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 250));

Future<void> _waitForLine(
  TerminalController controller,
  String needle, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    final lines = controller.terminal.buffer
        .getText()
        .split('\n')
        .map((line) => line.trim());
    if (lines.contains(needle)) return;
    await Future<void>.delayed(const Duration(milliseconds: 40));
  }
  fail(
    'Line "$needle" not found. Buffer was:\n'
    '${controller.terminal.buffer.getText()}',
  );
}
