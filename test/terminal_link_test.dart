import 'package:flutter_test/flutter_test.dart';
import 'package:xterm3/xterm.dart' as xterm;

import 'package:termup/terminal_link.dart';

void main() {
  test('detects a plain URL under the pointer with its cell range', () {
    final terminal = xterm.Terminal(maxLines: 100)
      ..write('veja http://localhost:5173/ agora');

    final link = terminalLinkAt(terminal, const xterm.CellOffset(8, 0));

    expect(link, isNotNull);
    expect(link!.uri, 'http://localhost:5173/');
    expect(link.range.begin, const xterm.CellOffset(5, 0));
    expect(link.range.end, const xterm.CellOffset(27, 0));
    expect(terminalLinkAt(terminal, const xterm.CellOffset(30, 0)), isNull);
  });

  test('detects an OSC 8 hyperlink and returns the complete run', () {
    final terminal = xterm.Terminal(maxLines: 100)
      ..write(
        '\x1b]8;;https://example.com\x1b\\clique aqui\x1b]8;;\x1b\\ fim',
      );

    final link = terminalLinkAt(terminal, const xterm.CellOffset(3, 0));

    expect(link, isNotNull);
    expect(link!.uri, 'https://example.com');
    expect(link.range.begin, const xterm.CellOffset(0, 0));
    expect(link.range.end, const xterm.CellOffset(11, 0));
    expect(terminalLinkAt(terminal, const xterm.CellOffset(12, 0)), isNull);
  });

  test('ignores OSC 8 links with unsupported schemes', () {
    final terminal = xterm.Terminal(maxLines: 100)
      ..write('\x1b]8;;ftp://example.com/file\x1b\\arquivo\x1b]8;;\x1b\\');

    expect(terminalLinkAt(terminal, const xterm.CellOffset(1, 0)), isNull);
  });

  test('normalizes links accepted by the terminal', () {
    expect(
      terminalLinkTarget(' www.example.com/docs '),
      'https://www.example.com/docs',
    );
    expect(
      terminalLinkTarget('https://example.com'),
      'https://example.com',
    );
    expect(terminalLinkTarget('mailto:dev@example.com'), 'mailto:dev@example.com');
    expect(terminalLinkTarget('ftp://example.com'), isNull);
    expect(terminalLinkTarget('javascript:alert(1)'), isNull);
    expect(terminalLinkTarget('   '), isNull);
  });
}
