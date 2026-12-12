import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:path/path.dart' as p;

import 'interface_theme.dart';
import 'script_drawer.dart' show Corner, IconSize, Palette, Space, Type;
import 'terminal_controller.dart';

/// Right-side drawer that renders a Markdown file from the active shell.
class MarkdownDrawer extends StatefulWidget {
  const MarkdownDrawer({
    super.key,
    required this.controller,
    required this.title,
    required this.path,
    required this.remote,
  });

  final TerminalController controller;
  final String title;
  final String path;
  final bool remote;

  @override
  State<MarkdownDrawer> createState() => _MarkdownDrawerState();
}

class _MarkdownDrawerState extends State<MarkdownDrawer> {
  bool _loading = true;
  String? _error;
  String _content = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final content = widget.remote
          ? await _readRemote(widget.path)
          : await _readLocal(widget.path);
      if (!mounted) return;
      setState(() {
        _content = content;
        _error = null;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Não foi possível ler o arquivo Markdown.';
        _loading = false;
      });
    }
  }

  Future<String> _readLocal(String path) async {
    final bytes = await File(path).readAsBytes();
    return utf8.decode(bytes, allowMalformed: true);
  }

  Future<String> _readRemote(String path) async {
    final output = await widget.controller.runShellCommand(
      'base64 < ${_quoteShellPath(path)}',
      hideTrailingPrompt: true,
      timeout: const Duration(seconds: 20),
    );
    if (output == null) throw StateError('read failed');
    final encoded = output.replaceAll(RegExp(r'\s'), '');
    final bytes = encoded.isEmpty ? <int>[] : base64Decode(encoded);
    return utf8.decode(bytes, allowMalformed: true);
  }

  Future<void> _openLink(String href) async {
    final uri = Uri.tryParse(href);
    if (uri == null ||
        !const {'http', 'https', 'mailto'}.contains(uri.scheme)) {
      return;
    }
    try {
      if (Platform.isLinux) {
        await Process.run('xdg-open', [href]);
      } else if (Platform.isMacOS) {
        await Process.run('open', [href]);
      } else if (Platform.isWindows) {
        await Process.run('cmd', ['/c', 'start', '', href], runInShell: true);
      }
    } catch (_) {
      // Opening links is best effort.
    }
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1080),
        child: SizedBox(
          width: double.infinity,
          height: double.infinity,
          child: Material(
            color: context.appColors.surface,
            elevation: 24,
            shadowColor: Colors.black,
            child: Container(
              decoration: BoxDecoration(
                border: Border(left: BorderSide(color: context.appColors.line)),
              ),
              child: Focus(
                autofocus: true,
                onKeyEvent: (node, event) {
                  if (event is KeyDownEvent &&
                      event.logicalKey == LogicalKeyboardKey.escape) {
                    Navigator.of(context).pop();
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _titleBar(),
                    _pathBar(),
                    Expanded(child: _body()),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _titleBar() {
    return Material(
      color: context.appColors.bg,
      child: Container(
        padding: const EdgeInsets.fromLTRB(
          Space.pad,
          Space.gap,
          Space.gap,
          Space.gap,
        ),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: context.appColors.line)),
        ),
        child: Row(
          children: [
            Icon(
              Icons.article_outlined,
              size: IconSize.base,
              color: context.appColors.muted,
            ),
            const SizedBox(width: Space.gap),
            Expanded(
              child: Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: Type.base,
                  fontWeight: FontWeight.w600,
                  color: context.appColors.text,
                ),
              ),
            ),
            _MarkdownIconButton(
              icon: Icons.close_rounded,
              tooltip: 'Fechar',
              onTap: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pathBar() {
    return Material(
      color: context.appColors.panel,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: Space.pad,
          vertical: Space.gap,
        ),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: context.appColors.line)),
        ),
        child: Tooltip(
          message: widget.path,
          waitDuration: const Duration(milliseconds: 500),
          child: Text(
            widget.path,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: Type.base,
              fontFamily: Palette.mono,
              color: context.appColors.text,
            ),
          ),
        ),
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(Space.pad),
          child: Text(
            _error!,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: Type.base,
              height: 1.5,
              color: context.appColors.muted,
            ),
          ),
        ),
      );
    }
    if (_content.trim().isEmpty) {
      return Center(
        child: Text(
          'Arquivo vazio',
          style: TextStyle(fontSize: Type.base, color: context.appColors.muted),
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(Space.pad),
      child: MarkdownBody(
        data: _content,
        selectable: true,
        imageDirectory: widget.remote ? null : p.dirname(widget.path),
        styleSheet: _styleSheet(context),
        onTapLink: (text, href, title) {
          if (href != null) unawaited(_openLink(href));
        },
      ),
    );
  }

  MarkdownStyleSheet _styleSheet(BuildContext context) {
    final colors = context.appColors;
    final base = MarkdownStyleSheet.fromTheme(Theme.of(context));
    return base.copyWith(
      p: TextStyle(fontSize: Type.base, height: 1.6, color: colors.text),
      pPadding: EdgeInsets.zero,
      a: TextStyle(
        fontSize: Type.base,
        height: 1.6,
        color: colors.accent,
        decoration: TextDecoration.underline,
        decorationColor: colors.accent,
      ),
      em: TextStyle(fontStyle: FontStyle.italic, color: colors.text),
      strong: TextStyle(fontWeight: FontWeight.w700, color: colors.text),
      del: TextStyle(
        decoration: TextDecoration.lineThrough,
        color: colors.muted,
      ),
      h1: TextStyle(
        fontSize: 30,
        height: 1.2,
        fontWeight: FontWeight.w700,
        color: colors.text,
      ),
      h1Padding: const EdgeInsets.only(top: 24, bottom: 12),
      h2: TextStyle(
        fontSize: 25,
        height: 1.25,
        fontWeight: FontWeight.w700,
        color: colors.text,
      ),
      h2Padding: const EdgeInsets.only(top: 20, bottom: 8),
      h3: TextStyle(
        fontSize: 21,
        height: 1.3,
        fontWeight: FontWeight.w600,
        color: colors.text,
      ),
      h3Padding: const EdgeInsets.only(top: 16, bottom: 6),
      h4: TextStyle(
        fontSize: 18,
        height: 1.35,
        fontWeight: FontWeight.w600,
        color: colors.text,
      ),
      h4Padding: const EdgeInsets.only(top: 12, bottom: 4),
      h5: TextStyle(
        fontSize: Type.base,
        height: 1.4,
        fontWeight: FontWeight.w600,
        color: colors.text,
      ),
      h5Padding: const EdgeInsets.only(top: 12, bottom: 4),
      h6: TextStyle(
        fontSize: Type.base,
        height: 1.4,
        fontWeight: FontWeight.w600,
        color: colors.muted,
      ),
      h6Padding: const EdgeInsets.only(top: 12, bottom: 4),
      code: TextStyle(
        fontFamily: Palette.mono,
        fontSize: 15,
        color: colors.text,
        backgroundColor: colors.panel,
      ),
      blockSpacing: 12,
      listIndent: 24,
      listBullet: TextStyle(fontSize: Type.base, color: colors.muted),
      blockquote: TextStyle(
        fontSize: Type.base,
        height: 1.6,
        color: colors.muted,
      ),
      blockquotePadding: const EdgeInsets.all(Space.pad),
      blockquoteDecoration: BoxDecoration(
        color: colors.panel,
        borderRadius: BorderRadius.circular(Corner.radius),
        border: Border(left: BorderSide(color: colors.accent, width: 3)),
      ),
      codeblockPadding: const EdgeInsets.all(Space.pad),
      codeblockDecoration: BoxDecoration(
        color: colors.panel,
        borderRadius: BorderRadius.circular(Corner.radius),
        border: Border.all(color: colors.line),
      ),
      horizontalRuleDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: colors.line)),
      ),
      checkbox: TextStyle(fontSize: Type.base, color: colors.accent),
      tableHead: TextStyle(
        fontSize: 15,
        height: 1.4,
        fontWeight: FontWeight.w700,
        color: colors.text,
      ),
      tableBody: TextStyle(fontSize: 15, height: 1.45, color: colors.text),
      tableHeadAlign: TextAlign.left,
      tableBorder: TableBorder.all(color: colors.line),
      tablePadding: const EdgeInsets.only(bottom: 8),
      tableCellsPadding: const EdgeInsets.symmetric(
        horizontal: 12,
        vertical: 8,
      ),
      tableHeadCellsPadding: const EdgeInsets.symmetric(
        horizontal: 12,
        vertical: 8,
      ),
      tableCellsDecoration: BoxDecoration(color: colors.panel),
      tableHeadCellsDecoration: BoxDecoration(color: colors.panel),
    );
  }
}

class _MarkdownIconButton extends StatelessWidget {
  const _MarkdownIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(Corner.radius),
        hoverColor: context.appColors.hover,
        child: Padding(
          padding: const EdgeInsets.all(Space.gap),
          child: Icon(
            icon,
            size: IconSize.base,
            color: context.appColors.muted,
          ),
        ),
      ),
    );
  }
}

String _quoteShellPath(String value) => "'${value.replaceAll("'", "'\\''")}'";
