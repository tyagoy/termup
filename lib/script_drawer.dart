import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'script_store.dart';
import 'interface_theme.dart';

/// Monospace font used by the terminal and technical labels.
abstract final class Palette {
  static const String mono = 'monospace';
}

/// Global spacing tokens.
abstract final class Space {
  /// Padding padrão.
  static const double pad = 16;

  /// Margem / gap padrão.
  static const double gap = 8;
}

/// Global font size token.
abstract final class Type {
  static const double base = 16;
}

/// Global corner radius token.
abstract final class Corner {
  static const double radius = 8;
}

/// Icon size token.
abstract final class IconSize {
  static const double base = 24;
}

/// Right-side drawer with the script catalog: create, edit, delete and run.
///
/// It is rendered inline in the page stack; the page animates it in/out and
/// paints the scrim behind it.
class ScriptDrawer extends StatefulWidget {
  const ScriptDrawer({
    super.key,
    required this.store,
    required this.visible,
    required this.onRun,
    required this.onClose,
  });

  final ScriptStore store;
  final bool visible;
  final ValueChanged<ScriptEntry> onRun;
  final VoidCallback onClose;

  @override
  State<ScriptDrawer> createState() => _ScriptDrawerState();
}

class _ScriptDrawerState extends State<ScriptDrawer> {
  @override
  void initState() {
    super.initState();
    widget.store.addListener(_onStoreChanged);
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStoreChanged);
    super.dispose();
  }

  void _onStoreChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _create() async {
    await showDialog<void>(
      context: context,
      barrierColor: context.appColors.scrim,
      builder: (_) => _ScriptFormDialog(store: widget.store),
    );
  }

  Future<void> _edit(ScriptEntry entry) async {
    await showDialog<void>(
      context: context,
      barrierColor: context.appColors.scrim,
      builder: (_) => _ScriptFormDialog(store: widget.store, initial: entry),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.appColors.surface,
      elevation: 24,
      shadowColor: Colors.black,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(),
          Expanded(child: _body()),
          Divider(height: 1, thickness: 1, color: context.appColors.line),
          Material(
            color: context.appColors.panel,
            child: Container(
              padding: const EdgeInsets.all(Space.pad),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: context.appColors.line)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _DialogButton(label: 'ADICIONAR', onTap: _create),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _header() {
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
              Icons.bolt_rounded,
              size: IconSize.base,
              color: context.appColors.muted,
            ),
            const SizedBox(width: Space.gap),
            Text(
              'Automações',
              style: TextStyle(
                fontSize: Type.base,
                fontWeight: FontWeight.w600,
                color: context.appColors.text,
              ),
            ),
            const Spacer(),
            _HeaderIconButton(
              icon: Icons.close_rounded,
              tooltip: 'Fechar',
              onTap: widget.onClose,
            ),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    if (!widget.store.isLoaded) {
      return const Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.symmetric(vertical: Space.gap),
      children: [
        if (widget.store.error != null) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.pad),
            child: _errorBanner(),
          ),
          const SizedBox(height: Space.gap),
        ],
        _scriptsSection(),
      ],
    );
  }

  Widget _errorBanner() {
    return Container(
      padding: const EdgeInsets.all(Space.pad),
      decoration: BoxDecoration(
        color: context.appColors.panel,
        borderRadius: BorderRadius.circular(Corner.radius),
        border: Border.all(
          color: context.appColors.danger.withValues(alpha: 0.5),
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.error_outline_rounded,
            size: IconSize.base,
            color: context.appColors.danger,
          ),
          const SizedBox(width: Space.gap),
          Expanded(
            child: Text(
              widget.store.error!,
              style: TextStyle(
                fontSize: Type.base,
                color: context.appColors.danger,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _scriptsSection() {
    final entries = widget.store.entries;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (entries.isEmpty)
          Padding(
            padding: const EdgeInsets.all(Space.pad),
            child: Column(
              children: [
                Icon(
                  Icons.playlist_add_rounded,
                  size: IconSize.base,
                  color: context.appColors.muted.withValues(alpha: 0.45),
                ),
                const SizedBox(height: Space.gap),
                Text(
                  'Nenhuma Automação',
                  style: TextStyle(
                    fontSize: Type.base,
                    color: context.appColors.muted,
                  ),
                ),
                const SizedBox(height: Space.gap),
                Text(
                  'use o botão + para cadastrar nome e caminho.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: Type.base,
                    height: 1.4,
                    color: context.appColors.muted.withValues(alpha: 0.55),
                  ),
                ),
              ],
            ),
          )
        else
          for (var i = 0; i < entries.length; i++) ...[
            if (i > 0)
              Divider(height: 1, thickness: 1, color: context.appColors.line),
            _ScriptRow(
              entry: entries[i],
              visible: widget.visible,
              onRun: () => widget.onRun(entries[i]),
              onEdit: () => _edit(entries[i]),
            ),
          ],
      ],
    );
  }
}

class _HeaderIconButton extends StatelessWidget {
  const _HeaderIconButton({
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

class _ScriptRow extends StatefulWidget {
  const _ScriptRow({
    required this.entry,
    required this.visible,
    required this.onRun,
    required this.onEdit,
  });

  final ScriptEntry entry;
  final bool visible;
  final VoidCallback onRun;
  final VoidCallback onEdit;

  @override
  State<_ScriptRow> createState() => _ScriptRowState();
}

class _ScriptRowState extends State<_ScriptRow> {
  bool _hover = false;

  @override
  void didUpdateWidget(covariant _ScriptRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible && !widget.visible && _hover) {
      _hover = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final hovered = _hover && widget.visible;
    return Tooltip(
      message: widget.entry.path,
      waitDuration: const Duration(milliseconds: 500),
      child: InkWell(
        onTap: widget.onRun,
        onHover: (value) => setState(() => _hover = value),
        mouseCursor: SystemMouseCursors.click,
        hoverColor: context.appColors.hover,
        child: Padding(
          padding: const EdgeInsets.only(left: Space.gap),
          child: Row(
            children: [
              Icon(
                Icons.bolt_rounded,
                size: IconSize.base,
                color: hovered
                    ? context.appColors.accent
                    : context.appColors.muted,
              ),
              const SizedBox(width: Space.gap),
              Expanded(
                child: Text(
                  widget.entry.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: Type.base,
                    height: 1.2,
                    fontFamily: Palette.mono,
                    fontWeight: FontWeight.w600,
                    color: hovered
                        ? context.appColors.text
                        : context.appColors.text.withValues(alpha: 0.85),
                  ),
                ),
              ),
              Tooltip(
                message: 'Editar',
                child: InkWell(
                  onTap: widget.onEdit,
                  mouseCursor: SystemMouseCursors.click,
                  borderRadius: BorderRadius.circular(Corner.radius),
                  hoverColor: context.appColors.hover,
                  child: Padding(
                    padding: const EdgeInsets.all(Space.gap),
                    child: Icon(
                      Icons.more_horiz_rounded,
                      size: IconSize.base,
                      color: context.appColors.muted,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Form used for both creating and editing an entry.
class _ScriptFormDialog extends StatefulWidget {
  const _ScriptFormDialog({required this.store, this.initial});

  final ScriptStore store;
  final ScriptEntry? initial;

  @override
  State<_ScriptFormDialog> createState() => _ScriptFormDialogState();
}

class _ScriptFormDialogState extends State<_ScriptFormDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.initial?.name ?? '',
  );
  late final TextEditingController _path = TextEditingController(
    text: widget.initial?.path ?? '',
  );
  final FocusNode _pathFocus = FocusNode();
  late RunContext _context = widget.initial?.context ?? RunContext.pwd;
  final List<_EnvPair> _allEnvPairs = [];
  final List<_EnvPair> _envPairs = [];
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final environment = widget.initial?.environment ?? const {};
    for (final entry in environment.entries) {
      final pair = _EnvPair(entry.key, entry.value);
      _allEnvPairs.add(pair);
      _envPairs.add(pair);
    }
    final empty = _EnvPair('', '');
    _allEnvPairs.add(empty);
    _envPairs.add(empty);
  }

  Future<void> _pickScriptFile() async {
    final file = await openFile();
    if (file == null || !mounted) return;
    setState(() => _path.text = file.path);
  }

  @override
  void dispose() {
    _name.dispose();
    _path.dispose();
    _pathFocus.dispose();
    for (final pair in _allEnvPairs) {
      pair.dispose();
    }
    super.dispose();
  }

  bool _envPairIsEmpty(_EnvPair pair) =>
      pair.key.text.trim().isEmpty && pair.value.text.isEmpty;

  void _onEnvChanged() {
    var changed = false;
    if (_envPairs.isEmpty || !_envPairIsEmpty(_envPairs.last)) {
      final empty = _EnvPair('', '');
      _allEnvPairs.add(empty);
      _envPairs.add(empty);
      changed = true;
    }
    final trailing = _envPairs.last;
    final kept = <_EnvPair>[];
    for (final pair in _envPairs) {
      if (!identical(pair, trailing) && _envPairIsEmpty(pair)) {
        changed = true;
      } else {
        kept.add(pair);
      }
    }
    if (changed) {
      _envPairs
        ..clear()
        ..addAll(kept);
      setState(() {});
    }
  }

  void _fail(String message) {
    setState(() {
      _saving = false;
      _error = message;
    });
  }

  bool _fileExists(String path) {
    try {
      return FileStat.statSync(path).type == FileSystemEntityType.file;
    } catch (_) {
      return false;
    }
  }

  bool _samePath(String a, String b) {
    final left = p.normalize(a);
    final right = p.normalize(b);
    return Platform.isWindows
        ? left.toLowerCase() == right.toLowerCase()
        : left == right;
  }

  Future<void> _delete() async {
    final entry = widget.initial;
    if (entry == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: context.appColors.scrim,
      builder: (_) => _DeleteScriptDialog(entry: entry),
    );
    if (confirmed != true) return;

    await widget.store.delete(entry);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final rawPath = _path.text.trim();

    if (name.isEmpty) return _fail('informe um nome');
    if (rawPath.isEmpty) return _fail('informe o caminho do arquivo');

    final path = expandScriptPath(rawPath);
    if (!p.isAbsolute(path)) {
      return _fail('use um caminho absoluto ou ~/...');
    }
    if (!_fileExists(path)) {
      return _fail('arquivo não encontrado');
    }

    final environment = <String, String>{};
    for (final pair in _envPairs) {
      final key = pair.key.text.trim();
      final value = pair.value.text;
      if (key.isEmpty && value.isEmpty) continue;
      if (key.isEmpty) {
        return _fail('informe o nome da variável de ambiente');
      }
      if (!isValidEnvName(key)) {
        return _fail('nome de variável inválido: $key');
      }
      if (environment.containsKey(key)) {
        return _fail('variável de ambiente repetida: $key');
      }
      environment[key] = value;
    }

    final currentId = widget.initial?.id;
    for (final entry in widget.store.entries) {
      if (entry.id == currentId) continue;
      if (entry.name.toLowerCase() == name.toLowerCase()) {
        return _fail('já existe uma automação com esse nome');
      }
      if (_samePath(entry.path, path)) {
        return _fail('esse caminho já está cadastrado');
      }
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      if (widget.initial == null) {
        await widget.store.create(
          name: name,
          path: path,
          context: _context,
          environment: environment,
        );
      } else {
        await widget.store.update(
          widget.initial!.copyWith(
            name: name,
            path: path,
            context: _context,
            environment: environment,
          ),
        );
      }
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'não foi possível salvar';
        });
      }
    }
  }

  InputDecoration _input(String hint) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(Corner.radius),
      borderSide: BorderSide(color: context.appColors.line),
    );
    return InputDecoration(
      isDense: true,
      filled: true,
      fillColor: context.appColors.panel,
      hintText: hint,
      hintStyle: TextStyle(
        fontSize: Type.base,
        fontFamily: Palette.mono,
        color: context.appColors.muted.withValues(alpha: 0.45),
      ),
      contentPadding: const EdgeInsets.all(Space.pad),
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: BorderSide(color: context.appColors.accent),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.initial != null;
    return Dialog(
      insetPadding: const EdgeInsets.all(Space.gap),
      backgroundColor: context.appColors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 16,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corner.radius),
        side: BorderSide(color: context.appColors.line),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 720),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: context.appColors.bg,
              padding: const EdgeInsets.all(Space.pad),
              child: Text(
                editing ? 'Editar Automação' : 'Nova Automação',
                style: TextStyle(
                  fontSize: Type.base,
                  fontWeight: FontWeight.w600,
                  color: context.appColors.text,
                ),
              ),
            ),
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(Space.pad),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const _FieldLabel('Nome'),
                    const SizedBox(height: Space.gap),
                    TextField(
                      controller: _name,
                      autofocus: true,
                      textInputAction: TextInputAction.next,
                      onSubmitted: (_) => _pathFocus.requestFocus(),
                      style: TextStyle(
                        fontSize: Type.base,
                        fontFamily: Palette.mono,
                        color: context.appColors.text,
                      ),
                      decoration: _input('ex.: deploy'),
                    ),
                    const SizedBox(height: Space.pad),
                    const _FieldLabel('Caminho'),
                    const SizedBox(height: Space.gap),
                    TextField(
                      controller: _path,
                      focusNode: _pathFocus,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _save(),
                      style: TextStyle(
                        fontSize: Type.base,
                        fontFamily: Palette.mono,
                        color: context.appColors.text,
                      ),
                      decoration: _input('/home/eu/bin/deploy.sh').copyWith(
                        suffixIcon: _HeaderIconButton(
                          icon: Icons.folder_open_rounded,
                          tooltip: 'Selecionar script',
                          onTap: _pickScriptFile,
                        ),
                        suffixIconConstraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                      ),
                    ),
                    const SizedBox(height: Space.pad),
                    const _FieldLabel('Variáveis de ambiente'),
                    const SizedBox(height: Space.gap),
                    for (var index = 0; index < _envPairs.length; index++)
                      Padding(
                        key: ObjectKey(_envPairs[index]),
                        padding: const EdgeInsets.only(bottom: Space.gap),
                        child: Row(
                          children: [
                            Expanded(
                              flex: 2,
                              child: TextField(
                                controller: _envPairs[index].key,
                                onChanged: (_) => _onEnvChanged(),
                                style: TextStyle(
                                  fontSize: Type.base,
                                  fontFamily: Palette.mono,
                                  color: context.appColors.text,
                                ),
                                decoration: _input('NOME'),
                              ),
                            ),
                            const SizedBox(width: Space.gap),
                            Expanded(
                              flex: 3,
                              child: TextField(
                                controller: _envPairs[index].value,
                                onChanged: (_) => _onEnvChanged(),
                                style: TextStyle(
                                  fontSize: Type.base,
                                  fontFamily: Palette.mono,
                                  color: context.appColors.text,
                                ),
                                decoration: _input('valor'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(height: Space.pad),
                    const _FieldLabel('Contexto'),
                    const SizedBox(height: Space.gap),
                    _ContextSelect(
                      value: _context,
                      onChanged: (value) => setState(() => _context = value),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: Space.pad),
                      Text(
                        _error!,
                        style: TextStyle(
                          fontSize: Type.base,
                          color: context.appColors.danger,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            Container(
              color: context.appColors.panel,
              padding: const EdgeInsets.all(Space.pad),
              child: Row(
                children: [
                  if (editing) ...[
                    Expanded(
                      child: _DialogButton(label: 'EXCLUIR', onTap: _delete),
                    ),
                    const SizedBox(width: Space.gap),
                  ],
                  Expanded(
                    child: _DialogButton(
                      label: 'CANCELAR',
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: Space.gap),
                  Expanded(
                    child: _DialogButton(
                      label: _saving ? 'SALVANDO' : 'SALVAR',
                      onTap: _saving ? null : _save,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DeleteScriptDialog extends StatelessWidget {
  const _DeleteScriptDialog({required this.entry});

  final ScriptEntry entry;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.all(Space.gap),
      backgroundColor: context.appColors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 16,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corner.radius),
        side: BorderSide(color: context.appColors.line),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: context.appColors.bg,
              padding: const EdgeInsets.all(Space.pad),
              child: Text(
                'Excluir Automação',
                style: TextStyle(
                  fontSize: Type.base,
                  fontWeight: FontWeight.w600,
                  color: context.appColors.text,
                ),
              ),
            ),
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            Padding(
              padding: const EdgeInsets.all(Space.pad),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Remover "${entry.name}" da lista?',
                    style: TextStyle(
                      fontSize: Type.base,
                      height: 1.5,
                      color: context.appColors.text,
                    ),
                  ),
                  const SizedBox(height: Space.gap),
                  Text(
                    'o arquivo no disco não é apagado.',
                    style: TextStyle(
                      fontSize: Type.base,
                      color: context.appColors.muted,
                    ),
                  ),
                  const SizedBox(height: Space.gap),
                  Text(
                    entry.path,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: Type.base,
                      height: 1.4,
                      fontFamily: Palette.mono,
                      color: context.appColors.muted.withValues(alpha: 0.6),
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            Container(
              color: context.appColors.panel,
              padding: const EdgeInsets.all(Space.pad),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  _DialogButton(
                    label: 'CANCELAR',
                    onTap: () => Navigator.of(context).pop(false),
                  ),
                  const SizedBox(width: Space.gap),
                  _DialogButton(
                    label: 'EXCLUIR',
                    onTap: () => Navigator.of(context).pop(true),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ContextSelect extends StatelessWidget {
  const _ContextSelect({required this.value, required this.onChanged});

  final RunContext value;
  final ValueChanged<RunContext> onChanged;

  @override
  Widget build(BuildContext context) {
    const options = <(RunContext, IconData, String)>[
      (RunContext.pwd, Icons.terminal_rounded, 'Executar no shell'),
      (RunContext.scriptDirectory, Icons.folder_outlined, 'Executar na pasta'),
    ];

    return Container(
      decoration: BoxDecoration(
        color: context.appColors.panel,
        borderRadius: BorderRadius.circular(Corner.radius),
        border: Border.all(color: context.appColors.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var index = 0; index < options.length; index++) ...[
            _ContextRow(
              icon: options[index].$2,
              label: options[index].$3,
              selected: value == options[index].$1,
              onTap: () => onChanged(options[index].$1),
            ),
            if (index < options.length - 1)
              Divider(height: 1, thickness: 1, color: context.appColors.line),
          ],
        ],
      ),
    );
  }
}

class _ContextRow extends StatelessWidget {
  const _ContextRow({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      mouseCursor: SystemMouseCursors.click,
      hoverColor: context.appColors.hover,
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(
          horizontal: Space.pad,
          vertical: Space.gap,
        ),
        color: selected ? context.appColors.selection : Colors.transparent,
        child: Row(
          children: [
            _ContextRadioDot(selected: selected),
            const SizedBox(width: Space.pad),
            Icon(icon, size: IconSize.base, color: context.appColors.muted),
            const SizedBox(width: Space.gap),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: Type.base,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: context.appColors.text,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ContextRadioDot extends StatelessWidget {
  const _ContextRadioDot({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? context.appColors.accent : context.appColors.line,
          width: 2,
        ),
      ),
      child: selected
          ? Center(
              child: Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: context.appColors.accent,
                ),
              ),
            )
          : null,
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        fontSize: Type.base,
        fontWeight: FontWeight.w600,
        color: context.appColors.muted,
      ),
    );
  }
}

class _DialogButton extends StatelessWidget {
  const _DialogButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onTap,
      style:
          OutlinedButton.styleFrom(
            foregroundColor: context.appColors.text,
            disabledForegroundColor: context.appColors.muted.withValues(
              alpha: 0.35,
            ),
            side: BorderSide(color: context.appColors.line),
            minimumSize: const Size(0, 48),
            padding: const EdgeInsets.symmetric(horizontal: Space.pad),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Corner.radius),
            ),
            textStyle: const TextStyle(
              fontSize: Type.base,
              fontWeight: FontWeight.w500,
            ),
          ).copyWith(
            mouseCursor: const WidgetStatePropertyAll(SystemMouseCursors.click),
          ),
      child: Text(label),
    );
  }
}

class _EnvPair {
  _EnvPair(String key, String value)
    : key = TextEditingController(text: key),
      value = TextEditingController(text: value);

  final TextEditingController key;
  final TextEditingController value;

  void dispose() {
    key.dispose();
    value.dispose();
  }
}
