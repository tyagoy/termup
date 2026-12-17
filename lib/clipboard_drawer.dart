import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'clipboard_store.dart';
import 'file_transfer.dart';
import 'interface_theme.dart';
import 'script_drawer.dart' show Corner, IconSize, Palette, Space, Type;
import 'ssh_session.dart';
import 'terminal_controller.dart';

/// Right-side drawer listing the file clipboard and pasting items into
/// [directory].
class ClipboardDrawer extends StatefulWidget {
  const ClipboardDrawer({
    super.key,
    required this.controller,
    required this.directory,
    required this.remote,
    required this.store,
    this.onChanged,
  });

  final TerminalController controller;
  final String directory;
  final bool remote;
  final ClipboardStore store;

  /// Called after a successful copy/move so the explorer can reload.
  final VoidCallback? onChanged;

  @override
  State<ClipboardDrawer> createState() => _ClipboardDrawerState();
}

enum _ConflictChoice { keepBoth, overwrite }

class _ClipboardDrawerState extends State<ClipboardDrawer> {
  ClipboardItem? _busyItem;
  String? _feedback;
  bool _feedbackError = false;

  bool get _busy => _busyItem != null;

  void _setFeedback(String message, {bool error = false}) {
    setState(() {
      _feedback = message;
      _feedbackError = error;
    });
  }

  bool _isSameOrInside(String parent, String candidate) {
    var normalizedParent = widget.remote
        ? p.posix.normalize(parent)
        : p.normalize(parent);
    var normalizedCandidate = widget.remote
        ? p.posix.normalize(candidate)
        : p.normalize(candidate);
    if (Platform.isWindows && !widget.remote) {
      normalizedParent = normalizedParent.toLowerCase();
      normalizedCandidate = normalizedCandidate.toLowerCase();
    }
    if (normalizedParent == normalizedCandidate) return true;
    final separator = widget.remote ? '/' : p.separator;
    final prefix = normalizedParent.endsWith(separator)
        ? normalizedParent
        : '$normalizedParent$separator';
    return normalizedCandidate.startsWith(prefix);
  }

  Future<_ConflictChoice?> _chooseConflict(String name) {
    return showDialog<_ConflictChoice>(
      context: context,
      barrierColor: context.appColors.scrim,
      builder: (_) => _ConflictDialog(name: name),
    );
  }

  Future<void> _paste(ClipboardItem item) async {
    if (_busy) return;
    final sameContext = item.remote == widget.remote;
    SshSession? sourceSession;
    SshSession? destinationSession;
    if (!sameContext) {
      if (!item.remote && widget.remote) {
        destinationSession = widget.controller.sshSession;
        if (destinationSession == null) {
          _setFeedback(
            'Transferências entre local e SSH exigem uma conexão SSH direta.',
            error: true,
          );
          return;
        }
      } else {
        sourceSession = item.sshSession;
        if (sourceSession == null || sourceSession.isClosed) {
          _setFeedback(
            'A sessão SSH de origem não está mais disponível.',
            error: true,
          );
          return;
        }
      }
    }

    final directory = widget.directory;
    if (sameContext &&
        item.isDirectory &&
        _isSameOrInside(item.path, directory)) {
      _setFeedback(
        'Não é possível copiar ou mover uma pasta para dentro dela mesma.',
        error: true,
      );
      return;
    }

    var destination = widget.remote
        ? p.posix.join(directory, item.name)
        : p.join(directory, item.name);
    final samePath =
        sameContext &&
        (widget.remote
            ? p.posix.normalize(item.path) == p.posix.normalize(destination)
            : p.normalize(item.path) == p.normalize(destination));
    var overwrite = false;

    if (samePath) {
      if (item.operation == ClipboardOperation.move) {
        _setFeedback('${item.name} já está nesta pasta.');
        return;
      }
      destination = widget.remote
          ? await uniqueRemoteDestination(
              widget.controller,
              directory,
              item.name,
              isDirectory: item.isDirectory,
            )
          : uniqueLocalDestination(
              directory,
              item.name,
              isDirectory: item.isDirectory,
            );
    } else {
      final exists = widget.remote
          ? await remotePathExists(widget.controller, destination)
          : localPathExists(destination);
      if (exists) {
        final choice = await _chooseConflict(item.name);
        if (choice == null || !mounted) return;
        if (choice == _ConflictChoice.keepBoth) {
          destination = widget.remote
              ? await uniqueRemoteDestination(
                  widget.controller,
                  directory,
                  item.name,
                  isDirectory: item.isDirectory,
                )
              : uniqueLocalDestination(
                  directory,
                  item.name,
                  isDirectory: item.isDirectory,
                );
        } else {
          overwrite = true;
        }
      }
    }

    setState(() {
      _busyItem = item;
      _feedback = null;
    });
    try {
      if (item.operation == ClipboardOperation.move) {
        if (sameContext) {
          if (widget.remote) {
            await moveRemotePath(
              widget.controller,
              item.path,
              destination,
              overwrite: overwrite,
            );
          } else {
            await moveLocalPath(item.path, destination, overwrite: overwrite);
          }
        } else if (!item.remote && widget.remote) {
          await moveLocalToRemotePath(
            destinationSession!,
            item.path,
            destination,
            overwrite: overwrite,
          );
        } else {
          await moveRemoteToLocalPath(
            sourceSession!,
            item.path,
            destination,
            overwrite: overwrite,
          );
        }
        widget.store.remove(item);
        widget.onChanged?.call();
      } else {
        if (sameContext) {
          if (widget.remote) {
            await copyRemotePath(
              widget.controller,
              item.path,
              destination,
              overwrite: overwrite,
            );
          } else {
            await copyLocalPath(item.path, destination, overwrite: overwrite);
          }
        } else if (!item.remote && widget.remote) {
          await copyLocalToRemotePath(
            destinationSession!,
            item.path,
            destination,
            overwrite: overwrite,
          );
        } else {
          await copyRemoteToLocalPath(
            sourceSession!,
            item.path,
            destination,
            overwrite: overwrite,
          );
        }
        widget.onChanged?.call();
      }
    } catch (_) {
      if (!mounted) return;
      _setFeedback(
        item.operation == ClipboardOperation.move
            ? 'Não foi possível mover ${item.name}.'
            : 'Não foi possível copiar ${item.name}.',
        error: true,
      );
    } finally {
      if (mounted) {
        setState(() => _busyItem = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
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
                child: ListenableBuilder(
                  listenable: widget.store,
                  builder: (context, _) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _titleBar(),
                        _destinationBar(),
                        Expanded(child: _body()),
                        if (_feedback != null) _feedbackView(),
                      ],
                    );
                  },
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
              Icons.content_paste_rounded,
              size: IconSize.base,
              color: context.appColors.muted,
            ),
            const SizedBox(width: Space.gap),
            Expanded(
              child: Text(
                'Área de transferência',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: Type.base,
                  fontWeight: FontWeight.w600,
                  color: context.appColors.text,
                ),
              ),
            ),
            _ClipboardIconButton(
              icon: Icons.close_rounded,
              tooltip: 'Fechar',
              onTap: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _destinationBar() {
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
          message: widget.directory,
          waitDuration: const Duration(milliseconds: 500),
          child: Text(
            widget.directory,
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
    final items = widget.store.items;
    if (items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(Space.pad),
          child: Text(
            'A área de transferência está vazia.',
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
    return ListView.builder(
      padding: EdgeInsets.zero,
      itemCount: items.length,
      itemBuilder: (context, index) => _itemRow(items[index]),
    );
  }

  Widget _itemRow(ClipboardItem item) {
    final busyItem = _busyItem == item;
    final operationColor = item.operation == ClipboardOperation.move
        ? context.appColors.danger
        : context.appColors.accent;
    final icon = item.isDirectory
        ? Icons.folder
        : Icons.insert_drive_file_outlined;
    return InkWell(
      onTap: _busy ? null : () => _paste(item),
      mouseCursor: _busy ? SystemMouseCursors.basic : SystemMouseCursors.click,
      hoverColor: context.appColors.hover,
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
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
            Expanded(
              child: Tooltip(
                message: item.path,
                waitDuration: const Duration(milliseconds: 500),
                child: Row(
                  children: [
                    Icon(
                      icon,
                      size: IconSize.base,
                      color: item.isDirectory
                          ? context.appColors.accent
                          : context.appColors.muted,
                    ),
                    const SizedBox(width: Space.gap),
                    Expanded(
                      child: Text(
                        item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: Type.base,
                          fontFamily: Palette.mono,
                          fontWeight: FontWeight.w600,
                          color: context.appColors.text,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: Space.gap),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: operationColor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(Corner.radius),
              ),
              child: Text(
                item.operationLabel,
                style: TextStyle(
                  fontSize: Type.base - 2,
                  fontWeight: FontWeight.w600,
                  color: operationColor,
                ),
              ),
            ),
            const SizedBox(width: Space.gap),
            SizedBox(
              width: 40,
              height: 40,
              child: busyItem
                  ? const Center(
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : Center(
                      child: _ClipboardIconButton(
                        icon: Icons.close_rounded,
                        tooltip: 'Remover da área de transferência',
                        onTap: _busy ? null : () => widget.store.remove(item),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _feedbackView() {
    return Container(
      constraints: const BoxConstraints(maxHeight: 120),
      width: double.infinity,
      padding: const EdgeInsets.all(Space.pad),
      decoration: BoxDecoration(
        color: context.appColors.bg,
        border: Border(top: BorderSide(color: context.appColors.line)),
      ),
      child: SingleChildScrollView(
        child: Text(
          _feedback!,
          style: TextStyle(
            fontSize: Type.base,
            height: 1.35,
            fontFamily: Palette.mono,
            color: _feedbackError
                ? context.appColors.danger
                : context.appColors.text,
          ),
        ),
      ),
    );
  }
}

class _ClipboardIconButton extends StatefulWidget {
  const _ClipboardIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  State<_ClipboardIconButton> createState() => _ClipboardIconButtonState();
}

class _ClipboardIconButtonState extends State<_ClipboardIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final active = enabled && _hover;
    return Tooltip(
      message: widget.tooltip,
      child: InkWell(
        onTap: widget.onTap,
        onHover: enabled ? (value) => setState(() => _hover = value) : null,
        mouseCursor: enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        borderRadius: BorderRadius.circular(Corner.radius),
        hoverColor: Colors.transparent,
        child: Container(
          padding: const EdgeInsets.all(Space.gap),
          decoration: active
              ? BoxDecoration(
                  color: context.appColors.line,
                  borderRadius: BorderRadius.circular(Corner.radius),
                )
              : null,
          child: Icon(
            widget.icon,
            size: IconSize.base,
            color: enabled
                ? (active ? context.appColors.text : context.appColors.muted)
                : context.appColors.muted.withValues(alpha: 0.35),
          ),
        ),
      ),
    );
  }
}

class _ConflictDialog extends StatelessWidget {
  const _ConflictDialog({required this.name});

  final String name;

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
        constraints: const BoxConstraints(maxWidth: 620),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: context.appColors.bg,
              padding: const EdgeInsets.all(Space.pad),
              child: Text(
                'Já existe um item com esse nome',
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
              child: Text(
                'Já existe "$name" na pasta de destino. O que deseja fazer?',
                style: TextStyle(
                  fontSize: Type.base,
                  height: 1.5,
                  color: context.appColors.text,
                ),
              ),
            ),
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            Container(
              color: context.appColors.panel,
              padding: const EdgeInsets.all(Space.pad),
              child: Row(
                children: [
                  Expanded(
                    child: _ClipboardDialogButton(
                      label: 'CANCELAR',
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: Space.gap),
                  Expanded(
                    child: _ClipboardDialogButton(
                      label: 'MANTER AMBOS',
                      onTap: () =>
                          Navigator.of(context).pop(_ConflictChoice.keepBoth),
                    ),
                  ),
                  const SizedBox(width: Space.gap),
                  Expanded(
                    child: _ClipboardDialogButton(
                      label: 'SUBSTITUIR',
                      onTap: () =>
                          Navigator.of(context).pop(_ConflictChoice.overwrite),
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

class _ClipboardDialogButton extends StatelessWidget {
  const _ClipboardDialogButton({required this.label, required this.onTap});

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
            padding: const EdgeInsets.symmetric(horizontal: Space.gap),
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
