import 'package:flutter/material.dart';

import 'script_drawer.dart' show Corner, IconSize, Palette, Space, Type;
import 'interface_theme.dart';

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
    barrierColor: context.appColors.scrim,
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
      borderSide: BorderSide(color: context.appColors.line),
    );
    return InputDecoration(
      isDense: true,
      filled: true,
      fillColor: context.appColors.panel,
      hintText: r'ex.: ^\d+$',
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
                'Pesquisar',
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
                    'Expressão',
                    style: TextStyle(
                      fontSize: Type.base,
                      fontWeight: FontWeight.w600,
                      color: context.appColors.muted,
                    ),
                  ),
                  const SizedBox(height: Space.gap),
                  TextField(
                    controller: _pattern,
                    autofocus: true,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _apply(),
                    style: TextStyle(
                      fontSize: Type.base,
                      fontFamily: Palette.mono,
                      color: context.appColors.text,
                    ),
                    decoration: _input(),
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
                  const SizedBox(height: Space.pad),
                  Text(
                    'Cor',
                    style: TextStyle(
                      fontSize: Type.base,
                      fontWeight: FontWeight.w600,
                      color: context.appColors.muted,
                    ),
                  ),
                  const SizedBox(height: Space.gap),
                  _ColorBar(
                    colors: searchHighlightColors,
                    selected: _color,
                    onSelected: (color) => setState(() => _color = color),
                  ),
                  const SizedBox(height: Space.gap),
                  Text(
                    'linhas que corresponderem serão destacadas; vazio remove o destaque',
                    style: TextStyle(
                      fontSize: Type.base,
                      height: 1.4,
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

class _ColorBar extends StatelessWidget {
  const _ColorBar({
    required this.colors,
    required this.selected,
    required this.onSelected,
  });

  final List<Color> colors;
  final Color selected;
  final ValueChanged<Color> onSelected;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 40,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Corner.radius),
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Corner.radius),
        border: Border.all(color: context.appColors.line),
      ),
      child: Row(
        children: [
          for (final color in colors)
            Expanded(
              child: Tooltip(
                message: 'Cor',
                child: InkWell(
                  onTap: () => onSelected(color),
                  mouseCursor: SystemMouseCursors.click,
                  child: Container(
                    color: color,
                    alignment: Alignment.center,
                    child: color == selected
                        ? Icon(
                            Icons.check_rounded,
                            size: IconSize.base,
                            color: color.computeLuminance() > 0.5
                                ? Colors.black87
                                : Colors.white,
                          )
                        : null,
                  ),
                ),
              ),
            ),
        ],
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
