import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:termup/script_store.dart';
import 'package:termup/terminal_controller.dart';

void main() {
  final script = ScriptEntry(
    id: '1',
    name: 'hello',
    path: p.join('/tmp', 'demo', 'hello.sh'),
  );

  test('pwd context runs the absolute path directly', () {
    expect(
      buildScriptCommand(
        script,
        RunContext.pwd,
        windows: false,
        interpreter: null,
      ),
      "'/tmp/demo/hello.sh'",
    );
  });

  test('script context changes into the script folder first', () {
    expect(
      buildScriptCommand(
        script,
        RunContext.scriptDirectory,
        windows: false,
        interpreter: null,
      ),
      "(cd -- '/tmp/demo' && '/tmp/demo/hello.sh')",
    );
  });

  test('non executable files go through their interpreter', () {
    expect(
      buildScriptCommand(
        script,
        RunContext.pwd,
        windows: false,
        interpreter: 'sh',
      ),
      "sh '/tmp/demo/hello.sh'",
    );
  });

  test('paths with single quotes stay quoted', () {
    const tricky = ScriptEntry(
      id: '2',
      name: 'tricky',
      path: "/tmp/it's/hello.sh",
    );
    expect(
      buildScriptCommand(
        tricky,
        RunContext.pwd,
        windows: false,
        interpreter: null,
      ),
      r"'/tmp/it'\''s/hello.sh'",
    );
  });

  test('windows context uses PowerShell syntax', () {
    const windowsScript = ScriptEntry(
      id: '3',
      name: 'hello',
      path: r'C:\scripts\hello.ps1',
    );
    expect(
      buildScriptCommand(
        windowsScript,
        RunContext.scriptDirectory,
        windows: true,
        interpreter: null,
      ),
      r"Set-Location -LiteralPath 'C:\scripts'; & 'C:\scripts\hello.ps1'",
    );
  });
}
