import 'package:flutter_test/flutter_test.dart';
import 'package:termup/git_drawer.dart';

void main() {
  test('decodes the C-style quoting from git status --porcelain', () {
    expect(unquoteGitPath('"novo arquivo.txt"'), 'novo arquivo.txt');
    expect(unquoteGitPath(r'"caf\303\251.txt"'), 'café.txt');
    expect(unquoteGitPath(r'"a\"b"'), 'a"b');
    expect(unquoteGitPath(r'"tab\there"'), 'tab\there');
    expect(unquoteGitPath('plain.txt'), 'plain.txt');
  });
}
