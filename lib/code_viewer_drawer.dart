import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:re_editor/re_editor.dart';
import 'package:re_highlight/languages/c.dart';
import 'package:re_highlight/languages/cmake.dart';
import 'package:re_highlight/languages/cpp.dart';
import 'package:re_highlight/languages/csharp.dart';
import 'package:re_highlight/languages/css.dart';
import 'package:re_highlight/languages/dart.dart';
import 'package:re_highlight/languages/dockerfile.dart';
import 'package:re_highlight/languages/go.dart';
import 'package:re_highlight/languages/ini.dart';
import 'package:re_highlight/languages/java.dart';
import 'package:re_highlight/languages/javascript.dart';
import 'package:re_highlight/languages/json.dart';
import 'package:re_highlight/languages/kotlin.dart';
import 'package:re_highlight/languages/makefile.dart';
import 'package:re_highlight/languages/php.dart';
import 'package:re_highlight/languages/plaintext.dart';
import 'package:re_highlight/languages/python.dart';
import 'package:re_highlight/languages/ruby.dart';
import 'package:re_highlight/languages/rust.dart';
import 'package:re_highlight/languages/scss.dart';
import 'package:re_highlight/languages/shell.dart';
import 'package:re_highlight/languages/sql.dart';
import 'package:re_highlight/languages/swift.dart';
import 'package:re_highlight/languages/typescript.dart';
import 'package:re_highlight/languages/xml.dart';
import 'package:re_highlight/languages/yaml.dart';
import 'package:re_highlight/re_highlight.dart';
import 'package:re_highlight/styles/atom-one-dark.dart';
import 'package:re_highlight/styles/atom-one-light.dart';

import 'file_content.dart';
import 'interface_theme.dart';
import 'script_drawer.dart' show Corner, IconSize, Palette, Space, Type;
import 'terminal_controller.dart';

/// A code language supported by the viewer.
class CodeLanguage {
  const CodeLanguage({
    required this.id,
    required this.mode,
    this.extensions = const [],
    this.fileNames = const [],
  });

  final String id;
  final Mode mode;
  final List<String> extensions;
  final List<String> fileNames;
}

final CodeLanguage _plaintextLanguage = CodeLanguage(
  id: 'plaintext',
  mode: langPlaintext,
);

final List<CodeLanguage> _languages = [
  CodeLanguage(id: 'dart', mode: langDart, extensions: ['.dart']),
  CodeLanguage(
    id: 'javascript',
    mode: langJavascript,
    extensions: ['.js', '.mjs', '.cjs', '.jsx'],
  ),
  CodeLanguage(
    id: 'typescript',
    mode: langTypescript,
    extensions: ['.ts', '.tsx'],
  ),
  CodeLanguage(
    id: 'json',
    mode: langJson,
    extensions: ['.json', '.jsonc', '.json5', '.webmanifest'],
  ),
  CodeLanguage(id: 'yaml', mode: langYaml, extensions: ['.yaml', '.yml']),
  CodeLanguage(
    id: 'shell',
    mode: langShell,
    extensions: ['.sh', '.bash', '.zsh', '.ksh', '.fish'],
  ),
  CodeLanguage(id: 'python', mode: langPython, extensions: ['.py', '.pyw']),
  CodeLanguage(
    id: 'ruby',
    mode: langRuby,
    extensions: ['.rb', '.rake', '.gemspec'],
    fileNames: ['gemfile', 'rakefile', 'podfile', 'brewfile', 'vagrantfile'],
  ),
  CodeLanguage(id: 'rust', mode: langRust, extensions: ['.rs']),
  CodeLanguage(id: 'go', mode: langGo, extensions: ['.go']),
  CodeLanguage(id: 'java', mode: langJava, extensions: ['.java']),
  CodeLanguage(id: 'kotlin', mode: langKotlin, extensions: ['.kt', '.kts']),
  CodeLanguage(id: 'swift', mode: langSwift, extensions: ['.swift']),
  CodeLanguage(id: 'c', mode: langC, extensions: ['.c', '.h']),
  CodeLanguage(
    id: 'cpp',
    mode: langCpp,
    extensions: ['.cc', '.cpp', '.cxx', '.hpp', '.hh', '.hxx'],
  ),
  CodeLanguage(id: 'csharp', mode: langCsharp, extensions: ['.cs']),
  CodeLanguage(id: 'php', mode: langPhp, extensions: ['.php']),
  CodeLanguage(id: 'sql', mode: langSql, extensions: ['.sql']),
  CodeLanguage(
    id: 'xml',
    mode: langXml,
    extensions: [
      '.xml',
      '.html',
      '.htm',
      '.xhtml',
      '.svg',
      '.plist',
      '.xib',
      '.storyboard',
      '.csproj',
      '.xaml',
    ],
  ),
  CodeLanguage(id: 'css', mode: langCss, extensions: ['.css']),
  CodeLanguage(id: 'scss', mode: langScss, extensions: ['.scss', '.sass']),
  CodeLanguage(
    id: 'dockerfile',
    mode: langDockerfile,
    fileNames: ['dockerfile', 'containerfile'],
  ),
  CodeLanguage(
    id: 'makefile',
    mode: langMakefile,
    extensions: ['.mk'],
    fileNames: ['makefile', 'gnumakefile', 'bsdmakefile'],
  ),
  CodeLanguage(
    id: 'cmake',
    mode: langCmake,
    extensions: ['.cmake'],
    fileNames: ['cmakelists.txt'],
  ),
  CodeLanguage(
    id: 'ini',
    mode: langIni,
    extensions: ['.ini', '.cfg', '.conf', '.toml', '.properties'],
  ),
];

/// Returns the language for [name], or `null` when it is not a known code file.
CodeLanguage? codeLanguageForFile(String name) {
  final base = p.basename(name).toLowerCase();
  if (base == 'dockerfile' || base.startsWith('dockerfile.')) {
    return _languages.firstWhere((language) => language.id == 'dockerfile');
  }
  final extension = p.extension(base);
  for (final language in _languages) {
    if (language.fileNames.contains(base) ||
        language.extensions.contains(extension)) {
      return language;
    }
  }
  return null;
}

/// Right-side drawer that renders a source file with syntax highlighting.
class CodeViewerDrawer extends StatefulWidget {
  const CodeViewerDrawer({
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
  State<CodeViewerDrawer> createState() => _CodeViewerDrawerState();
}

class _CodeViewerDrawerState extends State<CodeViewerDrawer> {
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String? _saveError;
  CodeLineEditingController? _editingController;
  CodeLanguage? _language;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _editingController?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final content = await readTextFile(
        controller: widget.controller,
        path: widget.path,
        remote: widget.remote,
      );
      final language =
          codeLanguageForFile(widget.path) ??
          codeLanguageForFile(widget.title) ??
          _plaintextLanguage;
      final editingController = CodeLineEditingController.fromText(content);
      if (!mounted) {
        editingController.dispose();
        return;
      }
      setState(() {
        _editingController = editingController;
        _language = language;
        _error = null;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Não foi possível ler o arquivo.';
        _loading = false;
      });
    }
  }

  Future<void> _save() async {
    final editingController = _editingController;
    if (_saving || editingController == null) return;
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      await writeTextFile(
        controller: widget.controller,
        path: widget.path,
        remote: widget.remote,
        content: editingController.text,
      );
      if (!mounted) return;
      setState(() => _saving = false);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = 'Não foi possível salvar o arquivo.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1280),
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
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_saveError != null)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: Space.pad,
                                vertical: Space.gap,
                              ),
                              color: context.appColors.danger.withValues(
                                alpha: 0.15,
                              ),
                              child: Text(
                                _saveError!,
                                style: TextStyle(
                                  fontSize: Type.base,
                                  color: context.appColors.danger,
                                ),
                              ),
                            ),
                          Expanded(child: _body()),
                        ],
                      ),
                    ),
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
              Icons.code_rounded,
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
            _CodeIconButton(
              icon: Icons.close_rounded,
              tooltip: 'Fechar',
              onTap: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showContextMenu(Offset globalPosition) async {
    const menuWidth = 200.0;
    const itemHeight = 40.0;
    const menuHeight = 3 * itemHeight + 2 * Space.gap;
    final media = MediaQuery.sizeOf(context);
    final left = math.max(
      Space.gap,
      math.min(globalPosition.dx, media.width - menuWidth - Space.gap),
    );
    final top = math.max(
      Space.gap,
      math.min(globalPosition.dy, media.height - menuHeight - Space.gap),
    );
    final action = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Menu do editor',
      barrierColor: Colors.transparent,
      transitionDuration: Duration.zero,
      pageBuilder: (dialogContext, _, _) {
        return Focus(
          autofocus: true,
          onKeyEvent: (node, event) {
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.escape) {
              Navigator.of(dialogContext).pop();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Stack(
            children: [
              Positioned(
                left: left,
                top: top,
                child: _CodeContextMenu(
                  onAction: (value) => Navigator.of(dialogContext).pop(value),
                ),
              ),
            ],
          ),
        );
      },
      transitionBuilder: (_, _, _, child) => child,
    );
    final editingController = _editingController;
    if (!mounted || action == null || editingController == null) return;
    switch (action) {
      case 'copy':
        await editingController.copy();
      case 'paste':
        editingController.paste();
      case 'save':
        await _save();
    }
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

    final colors = context.appColors;
    final language = _language ?? _plaintextLanguage;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final codeTheme = <String, TextStyle>{
      ...(dark ? atomOneDarkTheme : atomOneLightTheme),
      'root': TextStyle(color: colors.text),
    };

    return Listener(
      onPointerDown: (event) {
        if ((event.buttons & kSecondaryMouseButton) != 0) {
          unawaited(_showContextMenu(event.position));
        }
      },
      child: CodeEditor(
        controller: _editingController,
        readOnly: false,
        wordWrap: false,
        style: CodeEditorStyle(
          fontSize: 15,
          fontFamily: Palette.mono,
          fontFamilyFallback: const [
            'JetBrains Mono',
            'Fira Code',
            'IBM Plex Mono',
            'DejaVu Sans Mono',
            'Menlo',
            'Consolas',
          ],
          fontHeight: 1.45,
          textColor: colors.text,
          backgroundColor: colors.surface,
          selectionColor: colors.accent.withValues(alpha: 0.25),
          cursorColor: colors.accent,
          cursorLineColor: colors.line.withValues(alpha: 0.35),
          chunkIndicatorColor: colors.muted,
          codeTheme: CodeHighlightTheme(
            languages: {
              language.id: CodeHighlightThemeMode(mode: language.mode),
            },
            theme: codeTheme,
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        margin: EdgeInsets.zero,
        indicatorBuilder:
            (context, editingController, chunkController, notifier) {
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DefaultCodeLineNumber(
                    controller: editingController,
                    notifier: notifier,
                    textStyle: TextStyle(
                      fontSize: 13,
                      fontFamily: Palette.mono,
                      color: colors.muted,
                    ),
                    focusedTextStyle: TextStyle(
                      fontSize: 13,
                      fontFamily: Palette.mono,
                      color: colors.text,
                    ),
                  ),
                  DefaultCodeChunkIndicator(
                    width: 18,
                    controller: chunkController,
                    notifier: notifier,
                  ),
                ],
              );
            },
      ),
    );
  }
}

class _CodeContextMenu extends StatelessWidget {
  const _CodeContextMenu({required this.onAction});

  final ValueChanged<String> onAction;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.appColors.panel,
      elevation: 16,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corner.radius),
        side: BorderSide(color: context.appColors.line),
      ),
      child: SizedBox(
        width: 200,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: Space.gap),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _CodeMenuAction(
                icon: Icons.content_copy_rounded,
                label: 'Copiar',
                onTap: () => onAction('copy'),
              ),
              _CodeMenuAction(
                icon: Icons.content_paste_rounded,
                label: 'Colar',
                onTap: () => onAction('paste'),
              ),
              _CodeMenuAction(
                icon: Icons.save_rounded,
                label: 'Salvar',
                onTap: () => onAction('save'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CodeMenuAction extends StatelessWidget {
  const _CodeMenuAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      mouseCursor: SystemMouseCursors.click,
      hoverColor: context.appColors.hover,
      child: SizedBox(
        height: 40,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Icon(icon, size: 18, color: context.appColors.muted),
              const SizedBox(width: Space.gap),
              Text(
                label,
                style: TextStyle(
                  fontSize: Type.base,
                  color: context.appColors.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CodeIconButton extends StatelessWidget {
  const _CodeIconButton({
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
