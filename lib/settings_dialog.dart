import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'script_drawer.dart' show Corner, IconSize, Palette, Space, Type;
import 'script_store.dart' show defaultHomeDirectory;
import 'settings_store.dart';
import 'terminal_themes.dart';

Future<TermupSettings?> showOptionsDialog(
  BuildContext context, {
  required TermupSettings initial,
}) {
  return showDialog<TermupSettings>(
    context: context,
    builder: (_) => OptionsDialog(initial: initial),
  );
}

class OptionsDialog extends StatefulWidget {
  const OptionsDialog({super.key, required this.initial});

  final TermupSettings initial;

  @override
  State<OptionsDialog> createState() => _OptionsDialogState();
}

class _OptionsDialogState extends State<OptionsDialog> {
  late TermupSettings _draft = widget.initial.normalized();
  late final TextEditingController _shell = TextEditingController(
    text: widget.initial.terminal.shell,
  );

  @override
  void dispose() {
    _shell.dispose();
    super.dispose();
  }

  void _setTerminal(TerminalSettings value) {
    setState(() => _draft = _draft.copyWith(terminal: value));
  }

  void _reset() {
    _shell.clear();
    setState(() => _draft = const TermupSettings());
  }

  void _apply() => Navigator.of(context).pop(_draft.normalized());

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.all(Space.gap),
      backgroundColor: Palette.panel,
      surfaceTintColor: Colors.transparent,
      elevation: 16,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corner.radius),
        side: const BorderSide(color: Palette.line),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860, maxHeight: 720),
        child: DefaultTabController(
          length: 3,
          initialIndex: 1,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  Space.pad,
                  Space.gap,
                  Space.gap,
                  Space.gap,
                ),
                child: Row(
                  children: [
                    const Text(
                      'Opções',
                      style: TextStyle(
                        fontSize: Type.base,
                        fontWeight: FontWeight.w600,
                        color: Palette.text,
                      ),
                    ),
                    const Spacer(),
                    _CloseButton(onTap: () => Navigator.of(context).pop()),
                  ],
                ),
              ),
              const Divider(height: 1, thickness: 1, color: Palette.line),
              const TabBar(
                indicatorColor: Palette.accent,
                indicatorWeight: 2,
                indicatorSize: TabBarIndicatorSize.tab,
                labelColor: Palette.text,
                unselectedLabelColor: Palette.muted,
                dividerColor: Palette.line,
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
              SizedBox(
                height: math.max(
                  240,
                  math.min(470, MediaQuery.sizeOf(context).height - 260),
                ),
                child: TabBarView(
                  children: [
                    const _InterfaceTab(),
                    _TerminalTab(
                      terminal: _draft.terminal,
                      shellController: _shell,
                      onChanged: _setTerminal,
                    ),
                    const _IntegrationTab(),
                  ],
                ),
              ),
              const Divider(height: 1, thickness: 1, color: Palette.line),
              Padding(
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
                        onTap: () => Navigator.of(context).pop(),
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
      ),
    );
  }
}

class _InterfaceTab extends StatelessWidget {
  const _InterfaceTab();

  @override
  Widget build(BuildContext context) {
    return const _PlannedTab(
      icon: Icons.palette_outlined,
      title: 'Interface',
      description:
          'A personalização de cores, fontes e tamanhos da interface entra '
          'na próxima etapa.',
      planned: [
        'Cor de destaque e cores do painel',
        'Família da fonte e escala dos textos',
        'Tamanhos de componentes e ícones',
      ],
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
  final List<String> _detectedShells = <String>[];

  @override
  void initState() {
    super.initState();
    _detectedShells.addAll(_findShells());
  }

  static List<String> _findShells() {
    if (Platform.isWindows) return const [];
    final candidates = <String>[
      '/bin/bash',
      '/usr/bin/bash',
      '/bin/zsh',
      '/usr/bin/zsh',
      '/usr/bin/fish',
      '/bin/fish',
      '/usr/bin/pwsh',
      '/usr/local/bin/fish',
      '/usr/local/bin/zsh',
    ];
    final found = <String>[];
    for (final path in candidates) {
      if (!File(path).existsSync()) continue;
      if (found.any((shell) => p.basename(shell) == p.basename(path))) continue;
      found.add(path);
    }
    return found;
  }

  List<String> get _fontOptions {
    const curated = <String>[
      'monospace',
      'DejaVu Sans Mono',
      'Liberation Mono',
      'Ubuntu Mono',
      'JetBrains Mono',
      'Fira Code',
      'Cascadia Mono',
      'Menlo',
      'Consolas',
    ];
    final current = widget.terminal.fontFamily;
    if (!curated.contains(current)) return [current, ...curated];
    return curated;
  }

  @override
  Widget build(BuildContext context) {
    final terminal = widget.terminal;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(Space.pad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _FieldLabel('Esquema de Cores'),
          const SizedBox(height: Space.gap),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: terminalThemePresets.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              crossAxisSpacing: Space.gap,
              mainAxisSpacing: Space.gap,
              mainAxisExtent: 78,
            ),
            itemBuilder: (context, index) {
              final preset = terminalThemePresets[index];
              return _ThemeSwatch(
                preset: preset,
                selected: preset.id == terminal.colorScheme,
                onTap: () => widget.onChanged(
                  widget.terminal.copyWith(colorScheme: preset.id),
                ),
              );
            },
          ),
          const SizedBox(height: Space.pad),
          _FieldLabel('Fonte'),
          const SizedBox(height: Space.gap),
          _SelectField<String>(
            value: terminal.fontFamily,
            items: [
              for (final family in _fontOptions)
                _SelectOption(value: family, label: family),
            ],
            onChanged: (value) =>
                widget.onChanged(widget.terminal.copyWith(fontFamily: value)),
          ),
          const SizedBox(height: Space.pad),
          Row(
            children: [
              const _FieldLabel('Tamanho da Fonte'),
              const Spacer(),
              Text(
                '${terminal.fontSize.round()} px',
                style: const TextStyle(
                  fontSize: Type.base,
                  fontFamily: Palette.mono,
                  color: Palette.accent,
                ),
              ),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: Palette.accent,
              inactiveTrackColor: Palette.line,
              thumbColor: Palette.accent,
              overlayColor: Palette.accent.withValues(alpha: 0.12),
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
          TextField(
            controller: widget.shellController,
            onChanged: (value) =>
                widget.onChanged(widget.terminal.copyWith(shell: value)),
            style: const TextStyle(
              fontSize: Type.base,
              fontFamily: Palette.mono,
              color: Palette.text,
            ),
            decoration: _inputDecoration('Automático (shell padrão)'),
          ),
          if (_detectedShells.isNotEmpty) ...[
            const SizedBox(height: Space.gap),
            Wrap(
              spacing: Space.gap,
              runSpacing: Space.gap,
              children: [
                _ShellChip(
                  label: 'Automático',
                  selected: terminal.shell.isEmpty,
                  onTap: () {
                    widget.shellController.clear();
                    widget.onChanged(widget.terminal.copyWith(shell: ''));
                  },
                ),
                for (final shell in _detectedShells)
                  _ShellChip(
                    label: p.basename(shell),
                    selected: terminal.shell == shell,
                    onTap: () {
                      widget.shellController.text = shell;
                      widget.onChanged(widget.terminal.copyWith(shell: shell));
                    },
                  ),
              ],
            ),
          ],
          const SizedBox(height: Space.gap),
          Text(
            'A troca de shell vale para novas abas. Use REINICIAR no menu do '
            'terminal para aplicar nesta aba.',
            style: TextStyle(
              fontSize: Type.base,
              height: 1.4,
              color: Palette.muted.withValues(alpha: 0.6),
            ),
          ),
          const SizedBox(height: Space.pad),
          const _FieldLabel('Prévia'),
          const SizedBox(height: Space.gap),
          _TerminalPreview(settings: terminal),
        ],
      ),
    );
  }
}

class _ThemeSwatch extends StatelessWidget {
  const _ThemeSwatch({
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
    return Tooltip(
      message: preset.label,
      child: InkWell(
        onTap: onTap,
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(Corner.radius),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(Space.gap),
          decoration: BoxDecoration(
            color: theme.background,
            borderRadius: BorderRadius.circular(Corner.radius),
            border: Border.all(
              color: selected ? Palette.accent : Palette.line,
              width: selected ? 2 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                preset.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: Type.base,
                  fontWeight: FontWeight.w600,
                  color: theme.foreground,
                ),
              ),
              const SizedBox(height: Space.gap),
              Row(
                children: [
                  for (final color in [
                    theme.red,
                    theme.green,
                    theme.yellow,
                    theme.blue,
                    theme.magenta,
                    theme.cyan,
                  ])
                    Container(
                      width: 14,
                      height: 14,
                      margin: const EdgeInsets.only(right: 4),
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TerminalPreview extends StatelessWidget {
  const _TerminalPreview({required this.settings});

  final TerminalSettings settings;

  @override
  Widget build(BuildContext context) {
    final theme = terminalThemePreset(settings.colorScheme).theme;
    return Container(
      padding: const EdgeInsets.all(Space.pad),
      decoration: BoxDecoration(
        color: theme.background,
        borderRadius: BorderRadius.circular(Corner.radius),
        border: Border.all(color: Palette.line),
      ),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '> ',
              style: TextStyle(color: theme.green),
            ),
            TextSpan(
              text: 'echo ',
              style: TextStyle(color: theme.foreground),
            ),
            TextSpan(
              text: '"Termup"',
              style: TextStyle(color: theme.yellow),
            ),
            TextSpan(
              text: '\nTermup',
              style: TextStyle(color: theme.foreground),
            ),
          ],
        ),
        style: TextStyle(
          fontSize: settings.fontSize.clamp(10, 24).toDouble(),
          height: 1.25,
          fontFamily: settings.fontFamily,
          fontFamilyFallback: const [
            'DejaVu Sans Mono',
            'Menlo',
            'Consolas',
            'Liberation Mono',
          ],
        ),
      ),
    );
  }
}

class _ShellChip extends StatelessWidget {
  const _ShellChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      mouseCursor: SystemMouseCursors.click,
      borderRadius: BorderRadius.circular(Corner.radius),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: Space.gap,
          vertical: Space.gap,
        ),
        decoration: BoxDecoration(
          color: selected ? Palette.hover : Palette.bg,
          borderRadius: BorderRadius.circular(Corner.radius),
          border: Border.all(color: selected ? Palette.accent : Palette.line),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: Type.base,
            fontFamily: Palette.mono,
            color: selected ? Palette.accent : Palette.muted,
          ),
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
          const Text(
            'Integração',
            style: TextStyle(
              fontSize: Type.base,
              fontWeight: FontWeight.w600,
              color: Palette.text,
            ),
          ),
          const SizedBox(height: Space.gap),
          Text(
            'Atalho do GNOME, ícone e menu "Abrir no TermUp" do Nautilus.',
            style: TextStyle(
              fontSize: Type.base,
              height: 1.4,
              color: Palette.muted.withValues(alpha: 0.7),
            ),
          ),
          const SizedBox(height: Space.pad),
          for (final check in checks) ...[
            _IntegrationRow(check: check),
            if (check != checks.last)
              const Divider(height: 1, thickness: 1, color: Palette.line),
          ],
          const SizedBox(height: Space.pad),
          Container(
            padding: const EdgeInsets.all(Space.pad),
            decoration: BoxDecoration(
              color: Palette.surface,
              borderRadius: BorderRadius.circular(Corner.radius),
              border: Border.all(color: Palette.line),
            ),
            child: Text(
              'A instalação automática pela interface entra na próxima etapa. '
              'Por enquanto, use o instalador do projeto para configurar a '
              'integração.',
              style: TextStyle(
                fontSize: Type.base,
                height: 1.4,
                color: Palette.muted.withValues(alpha: 0.75),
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
    final color = check.available ? Palette.accent : Palette.danger;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.gap),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(check.icon, size: IconSize.base, color: Palette.muted),
          const SizedBox(width: Space.gap),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  check.label,
                  style: const TextStyle(
                    fontSize: Type.base,
                    fontWeight: FontWeight.w600,
                    color: Palette.text,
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
                    color: Palette.muted.withValues(alpha: 0.6),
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
          Icon(icon, size: 48, color: Palette.muted.withValues(alpha: 0.5)),
          const SizedBox(height: Space.pad),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: Type.base,
              fontWeight: FontWeight.w600,
              color: Palette.text,
            ),
          ),
          const SizedBox(height: Space.gap),
          Text(
            description,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: Type.base,
              height: 1.5,
              color: Palette.muted.withValues(alpha: 0.75),
            ),
          ),
          if (planned.isNotEmpty) ...[
            const SizedBox(height: Space.pad),
            Container(
              padding: const EdgeInsets.all(Space.pad),
              decoration: BoxDecoration(
                color: Palette.surface,
                borderRadius: BorderRadius.circular(Corner.radius),
                border: Border.all(color: Palette.line),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Planejado',
                    style: TextStyle(
                      fontSize: Type.base,
                      fontWeight: FontWeight.w600,
                      color: Palette.muted,
                    ),
                  ),
                  const SizedBox(height: Space.gap),
                  for (final item in planned)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '•',
                            style: TextStyle(
                              fontSize: Type.base,
                              color: Palette.accent,
                            ),
                          ),
                          const SizedBox(width: Space.gap),
                          Expanded(
                            child: Text(
                              item,
                              style: TextStyle(
                                fontSize: Type.base,
                                height: 1.35,
                                color: Palette.text.withValues(alpha: 0.8),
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

class _SelectOption<T> {
  const _SelectOption({required this.value, required this.label});

  final T value;
  final String label;
}

class _SelectField<T> extends StatelessWidget {
  const _SelectField({
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final T value;
  final List<_SelectOption<T>> items;
  final ValueChanged<T> onChanged;

  String get _label {
    for (final item in items) {
      if (item.value == value) return item.label;
    }
    return value.toString();
  }

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<T>(
      initialValue: value,
      onSelected: onChanged,
      tooltip: '',
      position: PopupMenuPosition.under,
      color: Palette.surface,
      elevation: 16,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corner.radius),
        side: const BorderSide(color: Palette.line),
      ),
      constraints: const BoxConstraints(minWidth: 360),
      itemBuilder: (context) => [
        for (final item in items)
          PopupMenuItem<T>(
            value: item.value,
            height: 44,
            mouseCursor: SystemMouseCursors.click,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: Type.base,
                      color: Palette.text,
                    ),
                  ),
                ),
                if (item.value == value)
                  const Icon(
                    Icons.check_rounded,
                    size: IconSize.base,
                    color: Palette.accent,
                  ),
              ],
            ),
          ),
      ],
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Container(
          padding: const EdgeInsets.all(Space.pad),
          decoration: BoxDecoration(
            color: Palette.bg,
            borderRadius: BorderRadius.circular(Corner.radius),
            border: Border.all(color: Palette.line),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: Type.base,
                    color: Palette.text,
                  ),
                ),
              ),
              const Icon(
                Icons.expand_more_rounded,
                size: IconSize.base,
                color: Palette.muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

InputDecoration _inputDecoration(String hint) {
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(Corner.radius),
    borderSide: const BorderSide(color: Palette.line),
  );
  return InputDecoration(
    isDense: true,
    filled: true,
    fillColor: Palette.bg,
    hintText: hint,
    hintStyle: TextStyle(
      fontSize: Type.base,
      fontFamily: Palette.mono,
      color: Palette.muted.withValues(alpha: 0.45),
    ),
    contentPadding: const EdgeInsets.all(Space.pad),
    border: border,
    enabledBorder: border,
    focusedBorder: border.copyWith(
      borderSide: const BorderSide(color: Palette.accent),
    ),
  );
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: Type.base,
        fontWeight: FontWeight.w600,
        color: Palette.muted,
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
        hoverColor: Palette.hover,
        child: const Padding(
          padding: EdgeInsets.all(Space.gap),
          child: Icon(
            Icons.close_rounded,
            size: IconSize.base,
            color: Palette.muted,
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
            foregroundColor: Palette.text,
            side: const BorderSide(color: Palette.line),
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
