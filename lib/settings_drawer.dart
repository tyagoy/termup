import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'interface_theme.dart';
import 'font_store.dart';
import 'script_drawer.dart' show Corner, IconSize, Palette, Space, Type;
import 'script_store.dart' show defaultHomeDirectory;
import 'settings_store.dart';
import 'terminal_themes.dart';

class OptionsDrawer extends StatefulWidget {
  const OptionsDrawer({
    super.key,
    required this.initial,
    required this.themes,
    required this.visible,
    required this.onApply,
    required this.onClose,
  });

  final TermupSettings initial;
  final InterfaceThemeCatalog themes;
  final bool visible;
  final ValueChanged<TermupSettings> onApply;
  final VoidCallback onClose;

  @override
  State<OptionsDrawer> createState() => _OptionsDrawerState();
}

class _OptionsDrawerState extends State<OptionsDrawer> {
  late TermupSettings _draft = widget.initial.normalized();
  late final TextEditingController _shell = TextEditingController(
    text: widget.initial.terminal.shell,
  );
  String? _interfaceError;

  @override
  void didUpdateWidget(covariant OptionsDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.visible && widget.visible) {
      _shell.text = widget.initial.terminal.shell;
      _draft = widget.initial.normalized();
      _interfaceError = null;
    }
  }

  @override
  void dispose() {
    _shell.dispose();
    super.dispose();
  }

  void _setTerminal(TerminalSettings value) {
    setState(() => _draft = _draft.copyWith(terminal: value));
  }

  void _setInterface(InterfaceSettings value) {
    setState(() {
      _draft = _draft.copyWith(interface: value);
      _interfaceError = null;
    });
  }

  Future<void> _importTheme() async {
    const typeGroup = XTypeGroup(label: 'Tema JSON', extensions: ['json']);
    final file = await openFile(acceptedTypeGroups: [typeGroup]);
    if (file == null || !mounted) return;

    try {
      final raw = jsonDecode(await file.readAsString());
      final theme = InterfaceTheme.fromJson(
        raw,
        fallbackId: 'custom',
        fallbackName: p.basenameWithoutExtension(file.name),
      );
      if (!mounted) return;
      setState(() {
        _draft = _draft.copyWith(
          interface: InterfaceSettings(themeId: 'custom', customTheme: theme),
        );
        _interfaceError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _interfaceError = 'Falha ao importar o tema: $error');
    }
  }

  void _reset() {
    _shell.clear();
    setState(() {
      _draft = const TermupSettings();
      _interfaceError = null;
    });
  }

  void _apply() => widget.onApply(_draft.normalized());

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.appColors.surface,
      elevation: 24,
      shadowColor: Colors.black,
      child: DefaultTabController(
        length: 3,
        initialIndex: 1,
        child: Column(
          mainAxisSize: MainAxisSize.max,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Material(
              color: context.appColors.bg,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  Space.pad,
                  Space.gap,
                  Space.gap,
                  Space.gap,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.settings_rounded,
                      size: IconSize.base,
                      color: context.appColors.muted,
                    ),
                    const SizedBox(width: Space.gap),
                    Text(
                      'Opções',
                      style: TextStyle(
                        fontSize: Type.base,
                        fontWeight: FontWeight.w600,
                        color: context.appColors.text,
                      ),
                    ),
                    const Spacer(),
                    _CloseButton(onTap: widget.onClose),
                  ],
                ),
              ),
            ),
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            Material(
              color: context.appColors.bg,
              child: TabBar(
                indicatorColor: context.appColors.accent,
                indicatorWeight: 2,
                indicatorSize: TabBarIndicatorSize.tab,
                labelColor: context.appColors.text,
                unselectedLabelColor: context.appColors.muted,
                dividerColor: context.appColors.line,
                labelStyle: TextStyle(
                  fontSize: Type.base,
                  fontWeight: FontWeight.w600,
                ),
                unselectedLabelStyle: TextStyle(
                  fontSize: Type.base,
                  fontWeight: FontWeight.w500,
                ),
                tabs: [
                  Tab(text: 'Interface'),
                  Tab(text: 'Terminal'),
                  Tab(text: 'Integração'),
                ],
              ),
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _InterfaceTab(
                    interface: _draft.interface,
                    themes: widget.themes,
                    onChanged: _setInterface,
                    onImport: _importTheme,
                    error: _interfaceError,
                  ),
                  _TerminalTab(
                    terminal: _draft.terminal,
                    shellController: _shell,
                    onChanged: _setTerminal,
                  ),
                  const _IntegrationTab(),
                ],
              ),
            ),
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            Container(
              color: context.appColors.panel,
              padding: const EdgeInsets.all(Space.pad),
              child: Row(
                children: [
                  Expanded(
                    child: _DialogButton(label: 'RESTAURAR', onTap: _reset),
                  ),
                  const SizedBox(width: Space.gap),
                  Expanded(
                    child: _DialogButton(
                      label: 'CANCELAR',
                      onTap: widget.onClose,
                    ),
                  ),
                  const SizedBox(width: Space.gap),
                  Expanded(
                    child: _DialogButton(label: 'APLICAR', onTap: _apply),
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

class _InterfaceTab extends StatelessWidget {
  const _InterfaceTab({
    required this.interface,
    required this.themes,
    required this.onChanged,
    required this.onImport,
    this.error,
  });

  final InterfaceSettings interface;
  final InterfaceThemeCatalog themes;
  final ValueChanged<InterfaceSettings> onChanged;
  final VoidCallback onImport;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final customTheme = interface.customTheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(Space.pad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _FieldLabel('Tema'),
          const SizedBox(height: Space.gap),
          Container(
            decoration: BoxDecoration(
              color: context.appColors.panel,
              borderRadius: BorderRadius.circular(Corner.radius),
              border: Border.all(color: context.appColors.line),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                _InterfaceThemeRow(
                  theme: themes.dark,
                  selected: interface.themeId == 'dark',
                  onTap: () => onChanged(interface.copyWith(themeId: 'dark')),
                ),
                Divider(height: 1, thickness: 1, color: context.appColors.line),
                _InterfaceThemeRow(
                  theme: themes.light,
                  selected: interface.themeId == 'light',
                  onTap: () => onChanged(interface.copyWith(themeId: 'light')),
                ),
                if (customTheme != null) ...[
                  Divider(
                    height: 1,
                    thickness: 1,
                    color: context.appColors.line,
                  ),
                  _InterfaceThemeRow(
                    theme: customTheme,
                    selected: interface.themeId == 'custom',
                    onTap: () =>
                        onChanged(interface.copyWith(themeId: 'custom')),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: Space.pad),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Importe um arquivo JSON com as cores da interface.',
                  style: TextStyle(
                    fontSize: Type.base,
                    height: 1.4,
                    color: context.appColors.muted.withValues(alpha: 0.75),
                  ),
                ),
              ),
              const SizedBox(width: Space.gap),
              _DialogButton(label: 'IMPORTAR', onTap: onImport),
            ],
          ),
          if (error != null) ...[
            const SizedBox(height: Space.pad),
            Container(
              padding: const EdgeInsets.all(Space.pad),
              decoration: BoxDecoration(
                color: context.appColors.panel,
                borderRadius: BorderRadius.circular(Corner.radius),
                border: Border.all(
                  color: context.appColors.danger.withValues(alpha: 0.5),
                ),
              ),
              child: Text(
                error!,
                style: TextStyle(
                  fontSize: Type.base,
                  height: 1.4,
                  color: context.appColors.danger,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _InterfaceThemeRow extends StatelessWidget {
  const _InterfaceThemeRow({
    required this.theme,
    required this.selected,
    required this.onTap,
  });

  final InterfaceTheme theme;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = theme.colors;
    return InkWell(
      onTap: onTap,
      mouseCursor: SystemMouseCursors.click,
      hoverColor: context.appColors.hover,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(
          horizontal: Space.pad,
          vertical: Space.gap,
        ),
        color: selected ? context.appColors.selection : Colors.transparent,
        child: Row(
          children: [
            _RadioDot(selected: selected),
            const SizedBox(width: Space.pad),
            Expanded(
              child: Text(
                theme.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: Type.base,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: context.appColors.text,
                ),
              ),
            ),
            const SizedBox(width: Space.pad),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ColorDot(color: colors.panel),
                _ColorDot(color: colors.surface),
                _ColorDot(color: colors.tabBar),
                _ColorDot(color: colors.accent),
                _ColorDot(color: colors.text),
                _ColorDot(color: colors.line),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RadioDot extends StatelessWidget {
  const _RadioDot({required this.selected});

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

class _FontRow extends StatelessWidget {
  const _FontRow({
    required this.family,
    required this.selected,
    required this.onTap,
    this.onDelete,
  });

  final String family;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      mouseCursor: SystemMouseCursors.click,
      hoverColor: context.appColors.hover,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(
          horizontal: Space.pad,
          vertical: Space.gap,
        ),
        color: selected ? context.appColors.selection : Colors.transparent,
        child: Row(
          children: [
            _RadioDot(selected: selected),
            const SizedBox(width: Space.pad),
            Expanded(
              child: Text(
                family,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: Type.base,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: context.appColors.text,
                ),
              ),
            ),
            const SizedBox(width: Space.pad),
            Text(
              'AaBb 0123',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: Type.base,
                fontFamily: family,
                color: context.appColors.muted,
              ),
            ),
            if (onDelete != null) ...[
              const SizedBox(width: Space.gap),
              _FontDeleteButton(onTap: onDelete!),
            ],
          ],
        ),
      ),
    );
  }
}

class _FontDeleteButton extends StatelessWidget {
  const _FontDeleteButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Excluir fonte',
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          mouseCursor: SystemMouseCursors.click,
          borderRadius: BorderRadius.circular(Corner.radius),
          hoverColor: context.appColors.hover,
          child: Padding(
            padding: const EdgeInsets.all(Space.gap),
            child: Icon(
              Icons.delete_outline_rounded,
              size: 20,
              color: context.appColors.muted,
            ),
          ),
        ),
      ),
    );
  }
}

class _ColorDot extends StatelessWidget {
  const _ColorDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 12,
      height: 12,
      margin: const EdgeInsets.only(right: 4),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(3),
      ),
    );
  }
}

class _TerminalTab extends StatefulWidget {
  const _TerminalTab({
    required this.terminal,
    required this.shellController,
    required this.onChanged,
  });

  final TerminalSettings terminal;
  final TextEditingController shellController;
  final ValueChanged<TerminalSettings> onChanged;

  @override
  State<_TerminalTab> createState() => _TerminalTabState();
}

class _TerminalTabState extends State<_TerminalTab> {
  static const Set<String> _bundledFonts = {
    'JetBrains Mono',
    'Fira Code',
    'IBM Plex Mono',
  };

  static const List<String> _systemFonts = [
    'monospace',
    'DejaVu Sans Mono',
    'Liberation Mono',
    'Ubuntu Mono',
    'Cascadia Mono',
    'Menlo',
    'Consolas',
  ];

  bool _importingFont = false;
  String? _fontError;

  List<String> get _fontOptions {
    final options = <String>[
      ..._bundledFonts,
      for (final font in widget.terminal.importedFonts) font.family,
      ..._systemFonts,
    ];
    final current = widget.terminal.fontFamily;
    if (!options.contains(current)) return [current, ...options];
    return options;
  }

  Future<void> _importFont() async {
    const typeGroup = XTypeGroup(label: 'Fontes', extensions: ['ttf', 'otf']);
    final file = await openFile(acceptedTypeGroups: [typeGroup]);
    if (file == null || !mounted) return;

    setState(() {
      _importingFont = true;
      _fontError = null;
    });

    try {
      final reserved = <String>{
        ..._bundledFonts,
        ..._systemFonts,
        ...widget.terminal.importedFonts.map((font) => font.family),
      };
      final imported = await importFontFile(
        file.path,
        reservedFamilies: reserved,
      );
      await loadImportedFonts([imported]);
      if (!mounted) return;

      final fonts = [
        ...widget.terminal.importedFonts.where(
          (font) => font.family != imported.family,
        ),
        imported,
      ];
      setState(() => _importingFont = false);
      widget.onChanged(
        widget.terminal.copyWith(
          fontFamily: imported.family,
          importedFonts: fonts,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _importingFont = false;
        _fontError = 'Falha ao importar a fonte: $error';
      });
    }
  }

  Future<void> _deleteFont(ImportedFont font) async {
    final fonts = [
      for (final item in widget.terminal.importedFonts)
        if (item.family != font.family) item,
    ];
    final selected = widget.terminal.fontFamily == font.family;
    widget.onChanged(
      widget.terminal.copyWith(
        fontFamily: selected ? 'monospace' : widget.terminal.fontFamily,
        importedFonts: fonts,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final terminal = widget.terminal;
    final importedByFamily = {
      for (final font in terminal.importedFonts) font.family: font,
    };

    return SingleChildScrollView(
      padding: const EdgeInsets.all(Space.pad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _FieldLabel('Esquema'),
          const SizedBox(height: Space.gap),
          Container(
            decoration: BoxDecoration(
              color: context.appColors.panel,
              borderRadius: BorderRadius.circular(Corner.radius),
              border: Border.all(color: context.appColors.line),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var i = 0; i < terminalThemePresets.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      thickness: 1,
                      color: context.appColors.line,
                    ),
                  _TerminalThemeRow(
                    preset: terminalThemePresets[i],
                    selected:
                        terminalThemePresets[i].id == terminal.colorScheme,
                    onTap: () => widget.onChanged(
                      widget.terminal.copyWith(
                        colorScheme: terminalThemePresets[i].id,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: Space.pad),
          _FieldLabel('Fonte'),
          const SizedBox(height: Space.gap),
          Container(
            decoration: BoxDecoration(
              color: context.appColors.panel,
              borderRadius: BorderRadius.circular(Corner.radius),
              border: Border.all(color: context.appColors.line),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var i = 0; i < _fontOptions.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      thickness: 1,
                      color: context.appColors.line,
                    ),
                  _FontRow(
                    family: _fontOptions[i],
                    selected: terminal.fontFamily == _fontOptions[i],
                    onTap: () => widget.onChanged(
                      widget.terminal.copyWith(fontFamily: _fontOptions[i]),
                    ),
                    onDelete: importedByFamily[_fontOptions[i]] == null
                        ? null
                        : () => _deleteFont(importedByFamily[_fontOptions[i]]!),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: Space.pad),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Importe um arquivo .ttf ou .otf.',
                  style: TextStyle(
                    fontSize: Type.base,
                    height: 1.4,
                    color: context.appColors.muted.withValues(alpha: 0.75),
                  ),
                ),
              ),
              const SizedBox(width: Space.gap),
              _DialogButton(
                label: _importingFont ? 'IMPORTANDO' : 'IMPORTAR',
                onTap: _importingFont ? () {} : _importFont,
              ),
            ],
          ),
          if (_fontError != null) ...[
            const SizedBox(height: Space.gap),
            Text(
              _fontError!,
              style: TextStyle(
                fontSize: Type.base,
                color: context.appColors.danger,
              ),
            ),
          ],
          const SizedBox(height: Space.pad),
          Row(
            children: [
              const _FieldLabel('Tamanho'),
              const Spacer(),
              Text(
                '${terminal.fontSize.round()} px',
                style: TextStyle(
                  fontSize: Type.base,
                  fontFamily: Palette.mono,
                  color: context.appColors.accent,
                ),
              ),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: context.appColors.accent,
              inactiveTrackColor: context.appColors.line,
              thumbColor: context.appColors.accent,
              overlayColor: context.appColors.accent.withValues(alpha: 0.12),
              trackHeight: 4,
            ),
            child: Slider(
              value: terminal.fontSize,
              min: 10,
              max: 32,
              divisions: 22,
              label: '${terminal.fontSize.round()} px',
              onChanged: (value) =>
                  widget.onChanged(widget.terminal.copyWith(fontSize: value)),
            ),
          ),
          const SizedBox(height: Space.gap),
          const _FieldLabel('Shell'),
          const SizedBox(height: Space.gap),
          Container(
            padding: const EdgeInsets.all(Space.pad),
            decoration: BoxDecoration(
              color: context.appColors.panel,
              borderRadius: BorderRadius.circular(Corner.radius),
              border: Border.all(color: context.appColors.line),
            ),
            child: TextField(
              controller: widget.shellController,
              onChanged: (value) =>
                  widget.onChanged(widget.terminal.copyWith(shell: value)),
              style: TextStyle(
                fontSize: Type.base,
                fontFamily: Palette.mono,
                color: context.appColors.text,
              ),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: 'Automático (shell padrão)',
                hintStyle: TextStyle(
                  fontSize: Type.base,
                  fontFamily: Palette.mono,
                  color: context.appColors.muted.withValues(alpha: 0.45),
                ),
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
          const SizedBox(height: Space.pad),
          Container(
            padding: const EdgeInsets.all(Space.pad),
            decoration: BoxDecoration(
              color: context.appColors.panel,
              borderRadius: BorderRadius.circular(Corner.radius),
              border: Border.all(color: context.appColors.line),
            ),
            child: Text(
              'Vazio usa o shell padrão. Informe o nome do binário '
              '(ex.: zsh) ou o caminho completo (ex.: /bin/zsh) para usar '
              'outro shell.',
              style: TextStyle(
                fontSize: Type.base,
                height: 1.4,
                color: context.appColors.muted.withValues(alpha: 0.6),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TerminalThemeRow extends StatelessWidget {
  const _TerminalThemeRow({
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  final TerminalThemePreset preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = preset.theme;
    return InkWell(
      onTap: onTap,
      mouseCursor: SystemMouseCursors.click,
      hoverColor: context.appColors.hover,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(
          horizontal: Space.pad,
          vertical: Space.gap,
        ),
        color: selected ? context.appColors.selection : Colors.transparent,
        child: Row(
          children: [
            _RadioDot(selected: selected),
            const SizedBox(width: Space.pad),
            Expanded(
              child: Text(
                preset.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: Type.base,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: context.appColors.text,
                ),
              ),
            ),
            const SizedBox(width: Space.pad),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ColorDot(color: theme.red),
                _ColorDot(color: theme.green),
                _ColorDot(color: theme.yellow),
                _ColorDot(color: theme.blue),
                _ColorDot(color: theme.magenta),
                _ColorDot(color: theme.cyan),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _IntegrationTab extends StatelessWidget {
  const _IntegrationTab();

  @override
  Widget build(BuildContext context) {
    if (!Platform.isLinux) {
      return const _PlannedTab(
        icon: Icons.extension_outlined,
        title: 'Integração',
        description:
            'O atalho do GNOME e o menu do Nautilus estão disponíveis apenas '
            'no Linux.',
        planned: [],
      );
    }
    final dataHome =
        Platform.environment['XDG_DATA_HOME'] ??
        p.join(defaultHomeDirectory(), '.local', 'share');
    final checks = <_IntegrationCheck>[
      _IntegrationCheck(
        label: 'Atalho do GNOME',
        detail: p.join(dataHome, 'applications', 'com.termup.termup.desktop'),
        icon: Icons.apps_rounded,
      ),
      _IntegrationCheck(
        label: 'Ícone no tema',
        detail: p.join(
          dataHome,
          'icons',
          'hicolor',
          '256x256',
          'apps',
          'com.termup.termup.png',
        ),
        icon: Icons.image_outlined,
      ),
      _IntegrationCheck(
        label: 'Extensão do Nautilus',
        detail: p.join(dataHome, 'nautilus-python', 'extensions', 'termup.py'),
        icon: Icons.extension_outlined,
      ),
      _IntegrationCheck(
        label: 'Suporte a extensões Python',
        detail: _nautilusPythonPath(),
        icon: Icons.code_rounded,
      ),
    ];

    return SingleChildScrollView(
      padding: const EdgeInsets.all(Space.pad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Integração',
            style: TextStyle(
              fontSize: Type.base,
              fontWeight: FontWeight.w600,
              color: context.appColors.text,
            ),
          ),
          const SizedBox(height: Space.gap),
          Text(
            'Atalho do GNOME, ícone e menu "Abrir no TermUp" do Nautilus.',
            style: TextStyle(
              fontSize: Type.base,
              height: 1.4,
              color: context.appColors.muted.withValues(alpha: 0.7),
            ),
          ),
          const SizedBox(height: Space.pad),
          for (final check in checks) ...[
            _IntegrationRow(check: check),
            if (check != checks.last)
              Divider(height: 1, thickness: 1, color: context.appColors.line),
          ],
          const SizedBox(height: Space.pad),
          Container(
            padding: const EdgeInsets.all(Space.pad),
            decoration: BoxDecoration(
              color: context.appColors.panel,
              borderRadius: BorderRadius.circular(Corner.radius),
              border: Border.all(color: context.appColors.line),
            ),
            child: Text(
              'A instalação automática pela interface entra na próxima etapa. '
              'Por enquanto, use o instalador do projeto para configurar a '
              'integração.',
              style: TextStyle(
                fontSize: Type.base,
                height: 1.4,
                color: context.appColors.muted.withValues(alpha: 0.75),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _nautilusPythonPath() {
    const candidates = [
      '/usr/lib/nautilus/extensions-4/libnautilus-python.so',
      '/usr/lib64/nautilus/extensions-4/libnautilus-python.so',
      '/usr/lib/x86_64-linux-gnu/nautilus/extensions-4/libnautilus-python.so',
    ];
    for (final path in candidates) {
      if (File(path).existsSync()) return path;
    }
    return candidates.first;
  }
}

class _IntegrationCheck {
  const _IntegrationCheck({
    required this.label,
    required this.detail,
    required this.icon,
  });

  final String label;
  final String detail;
  final IconData icon;

  bool get available => File(detail).existsSync();
}

class _IntegrationRow extends StatelessWidget {
  const _IntegrationRow({required this.check});

  final _IntegrationCheck check;

  @override
  Widget build(BuildContext context) {
    final color = check.available
        ? context.appColors.accent
        : context.appColors.danger;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.gap),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(check.icon, size: IconSize.base, color: context.appColors.muted),
          const SizedBox(width: Space.gap),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  check.label,
                  style: TextStyle(
                    fontSize: Type.base,
                    fontWeight: FontWeight.w600,
                    color: context.appColors.text,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  check.detail,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: Type.base,
                    fontFamily: Palette.mono,
                    color: context.appColors.muted.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: Space.gap),
          Icon(
            check.available ? Icons.check_circle_rounded : Icons.cancel_rounded,
            size: IconSize.base,
            color: color,
          ),
        ],
      ),
    );
  }
}

class _PlannedTab extends StatelessWidget {
  const _PlannedTab({
    required this.icon,
    required this.title,
    required this.description,
    required this.planned,
  });

  final IconData icon;
  final String title;
  final String description;
  final List<String> planned;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(Space.pad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(
            icon,
            size: 48,
            color: context.appColors.muted.withValues(alpha: 0.5),
          ),
          const SizedBox(height: Space.pad),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: Type.base,
              fontWeight: FontWeight.w600,
              color: context.appColors.text,
            ),
          ),
          const SizedBox(height: Space.gap),
          Text(
            description,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: Type.base,
              height: 1.5,
              color: context.appColors.muted.withValues(alpha: 0.75),
            ),
          ),
          if (planned.isNotEmpty) ...[
            const SizedBox(height: Space.pad),
            Container(
              padding: const EdgeInsets.all(Space.pad),
              decoration: BoxDecoration(
                color: context.appColors.panel,
                borderRadius: BorderRadius.circular(Corner.radius),
                border: Border.all(color: context.appColors.line),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Planejado',
                    style: TextStyle(
                      fontSize: Type.base,
                      fontWeight: FontWeight.w600,
                      color: context.appColors.muted,
                    ),
                  ),
                  const SizedBox(height: Space.gap),
                  for (final item in planned)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '•',
                            style: TextStyle(
                              fontSize: Type.base,
                              color: context.appColors.accent,
                            ),
                          ),
                          const SizedBox(width: Space.gap),
                          Expanded(
                            child: Text(
                              item,
                              style: TextStyle(
                                fontSize: Type.base,
                                height: 1.35,
                                color: context.appColors.text.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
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

class _CloseButton extends StatelessWidget {
  const _CloseButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Fechar',
      child: InkWell(
        onTap: onTap,
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(Corner.radius),
        hoverColor: context.appColors.hover,
        child: Padding(
          padding: EdgeInsets.all(Space.gap),
          child: Icon(
            Icons.close_rounded,
            size: IconSize.base,
            color: context.appColors.muted,
          ),
        ),
      ),
    );
  }
}

class _DialogButton extends StatelessWidget {
  const _DialogButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onTap,
      style:
          OutlinedButton.styleFrom(
            foregroundColor: context.appColors.text,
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
