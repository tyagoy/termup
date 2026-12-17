import 'package:xterm3/xterm.dart' as xterm;

/// Um link detectado no terminal, com o intervalo de células que o forma.
class TerminalLinkSpan {
  const TerminalLinkSpan({required this.uri, required this.range});

  /// URI original detectado (hiperlink OSC 8 ou URL do buffer).
  final String uri;

  /// Intervalo no buffer; [range.end] é exclusivo.
  final xterm.BufferRangeLine range;

  bool sameRangeAs(TerminalLinkSpan other) {
    return range.begin == other.range.begin && range.end == other.range.end;
  }
}

/// Normaliza um link para o alvo que pode ser aberto externamente.
///
/// Retorna `null` quando o esquema não é suportado (`http`, `https` ou
/// `mailto`). URLs iniciadas por `www.` recebem `https://`.
String? terminalLinkTarget(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final target = trimmed.startsWith('www.') ? 'https://$trimmed' : trimmed;
  final uri = Uri.tryParse(target);
  if (uri == null) return null;
  return switch (uri.scheme.toLowerCase()) {
    'http' || 'https' || 'mailto' => target,
    _ => null,
  };
}

/// Retorna o link (OSC 8 ou URL detectada) sob [position], se for abrível.
TerminalLinkSpan? terminalLinkAt(
  xterm.Terminal terminal,
  xterm.CellOffset position,
) {
  final hyperlinkId = terminal.hyperlinkIdAt(position);
  if (hyperlinkId != 0) {
    final uri = terminal.hyperlinkAt(position);
    if (uri == null || terminalLinkTarget(uri) == null) return null;
    final range = _hyperlinkRange(terminal, position, hyperlinkId);
    if (range == null) return null;
    return TerminalLinkSpan(uri: uri, range: range);
  }

  final match = terminal.urlAt(position);
  if (match == null || terminalLinkTarget(match.text) == null) return null;
  return TerminalLinkSpan(uri: match.text, range: match.range);
}

xterm.BufferRangeLine? _hyperlinkRange(
  xterm.Terminal terminal,
  xterm.CellOffset position,
  int hyperlinkId,
) {
  final buffer = terminal.buffer;
  final lines = buffer.lines;
  if (position.y < 0 || position.y >= lines.length) return null;

  var startY = position.y;
  var startX = position.x;
  while (true) {
    while (startX > 0 &&
        lines[startY].getHyperlinkId(startX - 1) == hyperlinkId) {
      startX--;
    }
    if (startX == 0 && startY > 0 && lines[startY].isWrapped) {
      final previous = lines[startY - 1];
      if (previous.length > 0 &&
          previous.getHyperlinkId(previous.length - 1) == hyperlinkId) {
        startY--;
        startX = previous.length - 1;
        continue;
      }
    }
    break;
  }

  var endY = position.y;
  var endX = position.x;
  while (true) {
    final line = lines[endY];
    while (endX + 1 < line.length &&
        line.getHyperlinkId(endX + 1) == hyperlinkId) {
      endX++;
    }
    final exclusiveX = endX + (line.getWidth(endX) == 2 ? 2 : 1);
    final nextY = endY + 1;
    if (exclusiveX >= line.length &&
        nextY < lines.length &&
        lines[nextY].isWrapped &&
        lines[nextY].getHyperlinkId(0) == hyperlinkId) {
      endY = nextY;
      endX = 0;
      continue;
    }
    return xterm.BufferRangeLine(
      xterm.CellOffset(startX, startY),
      xterm.CellOffset(exclusiveX, endY),
    );
  }
}
