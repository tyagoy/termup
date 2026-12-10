import 'package:flutter/material.dart';

import 'script_drawer.dart' show Corner, IconSize, Palette, Space, Type;

/// Colors offered for the line highlight.
const List<Color> searchHighlightColors = <Color>[
  Color(0xFFE5C07B),
  Color(0xFF98C379),
  Color(0xFF61AFEF),
  Color(0xFFC678DD),
  Color(0xFF56B6C2),
  Color(0xFFE06C75),
];

const Color defaultSearchColor = Color(0xFFE5C07B);

/// Result of the search dialog.
class SearchQuery {
  const SearchQuery({required this.pattern, required this.color});

  final String pattern;
  final Color color;
}

Future<SearchQuery?> showSearchDialog(
  BuildContext context, {
  required String initialPattern,
  required Color initialColor,
}) {
  return showDialog<SearchQuery>(
    context: context,
    builder: (_) => SearchDialog(
      initialPattern: initialPattern,
      initialColor: initialColor,
    ),
  );
}

class SearchDialog extends StatefulWidget {
  const SearchDialog({
    super.key,
    required this.initialPattern,
    required this.initialColor,
  });

  final String initialPattern;
  final Color initialColor;

  @override
  State<SearchDialog> createState() => _SearchDialogState();
}

class _SearchDialogState extends State<SearchDialog> {
  late final TextEditingController _pattern = TextEditingController(
    text: widget.initialPattern,
  );
  late Color _color = widget.initialColor;
  String? _error;

  @override
  void dispose() {
    _pattern.dispose();
    super.dispose();
  }

  void _apply() {
    final pattern = _pattern.text.trim();
    if (pattern.isNotEmpty) {
      try {
        RegExp(pattern);
      } catch (_) {
        setState(() => _error = 'Expressão regular inválida');
        return;
      }
    }
    Navigator.of(context).pop(SearchQuery(pattern: pattern, color: _color));
  }

  InputDecoration _input() {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(Corner.radius),
      borderSide: const BorderSide(color: Palette.line),
    );
    return InputDecoration(
      isDense: true,
      filled: true,
      fillColor: Palette.bg,
      hintText: r'ex.: ^\d+$',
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
        constraints: const BoxConstraints(maxWidth: 720),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(Space.pad),
              child: const Text(
                'Pesquisar',
                style: TextStyle(
                  fontSize: Type.base,
                  fontWeight: FontWeight.w600,
                  color: Palette.text,
                ),
              ),
            ),
            const Divider(height: 1, thickness: 1, color: Palette.line),
            Padding(
              padding: const EdgeInsets.all(Space.pad),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Expressão Regular',
                    style: TextStyle(
                      fontSize: Type.base,
                      fontWeight: FontWeight.w600,
                      color: Palette.muted,
                    ),
                  ),
                  const SizedBox(height: Space.gap),
                  TextField(
                    controller: _pattern,
                    autofocus: true,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _apply(),
                    style: const TextStyle(
                      fontSize: Type.base,
                      fontFamily: Palette.mono,
                      color: Palette.text,
                    ),
                    decoration: _input(),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: Space.pad),
                    Text(
                      _error!,
                      style: const TextStyle(
                        fontSize: Type.base,
                        color: Palette.danger,
                      ),
                    ),
                  ],
                  const SizedBox(height: Space.pad),
                  const Text(
                    'Cor',
                    style: TextStyle(
                      fontSize: Type.base,
                      fontWeight: FontWeight.w600,
                      color: Palette.muted,
                    ),
                  ),
                  const SizedBox(height: Space.gap),
                  Wrap(
                    spacing: Space.gap,
                    runSpacing: Space.gap,
                    children: [
                      for (final color in searchHighlightColors)
                        _ColorSwatch(
                          color: color,
                          selected: color == _color,
                          onTap: () => setState(() => _color = color),
                        ),
                    ],
                  ),
                  const SizedBox(height: Space.gap),
                  Text(
                    'linhas que corresponderem serão destacadas; vazio remove o destaque',
                    style: TextStyle(
                      fontSize: Type.base,
                      height: 1.4,
                      color: Palette.muted.withValues(alpha: 0.6),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, thickness: 1, color: Palette.line),
            Padding(
              padding: const EdgeInsets.all(Space.pad),
              child: Row(
                children: [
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
    );
  }
}

class _ColorSwatch extends StatelessWidget {
  const _ColorSwatch({
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Cor',
      child: InkWell(
        onTap: onTap,
        mouseCursor: SystemMouseCursors.click,
        customBorder: const CircleBorder(),
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color,
            border: Border.all(
              color: selected ? Palette.text : Palette.line,
              width: selected ? 2 : 1,
            ),
          ),
          child: selected
              ? const Icon(
                  Icons.check_rounded,
                  size: IconSize.base,
                  color: Palette.bg,
                )
              : null,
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
