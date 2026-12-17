import 'dart:async';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart' show SSHUserInfoRequest;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'interface_theme.dart';
import 'script_drawer.dart' show Corner, IconSize, Palette, Space, Type;
import 'ssh_connection_store.dart';
import 'ssh_session.dart';

/// Opens a configured connection using UI prompts for host key confirmation,
/// passphrases, passwords and keyboard-interactive challenges.
Future<SshSession> connectSshWithDialogs(
  BuildContext context,
  SshConnection connection,
) async {
  final username = connection.user.trim().isNotEmpty
      ? connection.user.trim()
      : (Platform.environment['USER'] ??
            Platform.environment['USERNAME'] ??
            '');
  final session = SshSession(
    host: connection.host,
    port: connection.port,
    username: username,
    identityFile: connection.identityFile,
    interaction: _DrawerSshInteraction(context),
  );
  try {
    await session.connect();
    return session;
  } catch (_) {
    await session.close();
    rethrow;
  }
}

/// Right-side drawer listing configured SSH connections, with add/edit/delete.
class SshConnectionsDrawer extends StatefulWidget {
  const SshConnectionsDrawer({
    super.key,
    required this.store,
    this.onConnected,
  });

  final SshConnectionStore store;
  final FutureOr<void> Function(
    SshConnection connection,
    SshSession session,
    String directory,
  )?
  onConnected;

  @override
  State<SshConnectionsDrawer> createState() => _SshConnectionsDrawerState();
}

class _SshConnectionsDrawerState extends State<SshConnectionsDrawer> {
  String? _connectingId;
  String? _connectionError;

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_onStoreChanged);
    unawaited(widget.store.load());
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStoreChanged);
    super.dispose();
  }

  void _onStoreChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _connect(SshConnection connection) async {
    if (_connectingId != null) return;
    setState(() {
      _connectingId = connection.id;
      _connectionError = null;
    });
    SshSession? session;
    try {
      session = await connectSshWithDialogs(context, connection);
      final directory = await session.resolveHomeDirectory();
      if (!mounted) {
        await session.close();
        return;
      }
      final callback = widget.onConnected;
      if (callback != null) {
        await callback(connection, session, directory);
        session = null;
      } else {
        await session.close();
        session = null;
      }
      if (mounted) Navigator.of(context).pop();
    } on SshConnectionException catch (error) {
      await session?.close();
      if (mounted) setState(() => _connectionError = error.message);
    } catch (_) {
      await session?.close();
      if (mounted) {
        setState(() {
          _connectionError = 'Não foi possível conectar a ${connection.host}.';
        });
      }
    } finally {
      if (mounted) setState(() => _connectingId = null);
    }
  }

  Future<void> _create() async {
    await showDialog<void>(
      context: context,
      barrierColor: context.appColors.scrim,
      builder: (_) => _SshConnectionFormDialog(store: widget.store),
    );
  }

  Future<void> _edit(SshConnection connection) async {
    await showDialog<void>(
      context: context,
      barrierColor: context.appColors.scrim,
      builder: (_) =>
          _SshConnectionFormDialog(store: widget.store, initial: connection),
    );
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _titleBar(),
                    Expanded(child: _body()),
                    Divider(
                      height: 1,
                      thickness: 1,
                      color: context.appColors.line,
                    ),
                    Material(
                      color: context.appColors.panel,
                      child: Container(
                        padding: const EdgeInsets.all(Space.pad),
                        decoration: BoxDecoration(
                          border: Border(
                            top: BorderSide(color: context.appColors.line),
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: _SshDialogButton(
                                label: 'ADICIONAR',
                                onTap: _create,
                              ),
                            ),
                          ],
                        ),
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
              Icons.lan_rounded,
              size: IconSize.base,
              color: context.appColors.muted,
            ),
            const SizedBox(width: Space.gap),
            Expanded(
              child: Text(
                'Conexões SSH',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: Type.base,
                  fontWeight: FontWeight.w600,
                  color: context.appColors.text,
                ),
              ),
            ),
            _SshIconButton(
              icon: Icons.close_rounded,
              tooltip: 'Fechar',
              onTap: () => Navigator.of(context).pop(),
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
    final connections = widget.store.connections;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.store.error != null) _errorBanner(widget.store.error!),
        if (_connectionError != null) _errorBanner(_connectionError!),
        Expanded(
          child: connections.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(Space.pad),
                    child: Text(
                      'Nenhuma conexão SSH configurada.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: Type.base,
                        height: 1.5,
                        color: context.appColors.muted,
                      ),
                    ),
                  ),
                )
              : ListView.builder(
                  padding: EdgeInsets.zero,
                  itemCount: connections.length,
                  itemBuilder: (context, index) =>
                      _connectionRow(connections[index]),
                ),
        ),
      ],
    );
  }

  Widget _errorBanner(String message) {
    return Container(
      padding: const EdgeInsets.all(Space.pad),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.appColors.line)),
      ),
      child: Text(
        message,
        style: TextStyle(fontSize: Type.base, color: context.appColors.danger),
      ),
    );
  }

  Widget _connectionRow(SshConnection connection) {
    final connecting = _connectingId == connection.id;
    final busy = _connectingId != null;
    return InkWell(
      onTap: busy ? null : () => _connect(connection),
      mouseCursor: busy ? SystemMouseCursors.basic : SystemMouseCursors.click,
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
            Icon(
              connecting ? Icons.sync_rounded : Icons.dns_rounded,
              size: IconSize.base,
              color: connecting
                  ? context.appColors.accent
                  : context.appColors.muted,
            ),
            const SizedBox(width: Space.gap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    connection.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: Type.base,
                      fontFamily: Palette.mono,
                      fontWeight: FontWeight.w600,
                      color: context.appColors.text,
                    ),
                  ),
                  Text(
                    connecting ? 'Conectando…' : connection.target,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: Type.base - 2,
                      fontFamily: Palette.mono,
                      color: connecting
                          ? context.appColors.accent
                          : context.appColors.muted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: Space.gap),
            if (connecting)
              const Padding(
                padding: EdgeInsets.all(Space.gap),
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else
              _SshIconButton(
                icon: Icons.edit_outlined,
                tooltip: 'Editar conexão',
                onTap: busy ? null : () => _edit(connection),
              ),
          ],
        ),
      ),
    );
  }
}

class _SshConnectionFormDialog extends StatefulWidget {
  const _SshConnectionFormDialog({required this.store, this.initial});

  final SshConnectionStore store;
  final SshConnection? initial;

  @override
  State<_SshConnectionFormDialog> createState() =>
      _SshConnectionFormDialogState();
}

class _SshConnectionFormDialogState extends State<_SshConnectionFormDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.initial?.name ?? '',
  );
  late final TextEditingController _host = TextEditingController(
    text: widget.initial?.host ?? '',
  );
  late final TextEditingController _user = TextEditingController(
    text: widget.initial?.user ?? '',
  );
  late final TextEditingController _port = TextEditingController(
    text: '${widget.initial?.port ?? 22}',
  );
  late final TextEditingController _identityFile = TextEditingController(
    text: widget.initial?.identityFile ?? '',
  );
  final FocusNode _hostFocus = FocusNode();
  final FocusNode _userFocus = FocusNode();
  final FocusNode _portFocus = FocusNode();
  final FocusNode _identityFocus = FocusNode();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _host.dispose();
    _user.dispose();
    _port.dispose();
    _identityFile.dispose();
    _hostFocus.dispose();
    _userFocus.dispose();
    _portFocus.dispose();
    _identityFocus.dispose();
    super.dispose();
  }

  Future<void> _pickIdentityFile() async {
    final file = await openFile();
    if (file == null || !mounted) return;
    setState(() => _identityFile.text = file.path);
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Informe um nome.');
      return;
    }
    final host = _host.text.trim();
    if (host.isEmpty) {
      setState(() => _error = 'Informe o host.');
      return;
    }
    if (RegExp(r'\s').hasMatch(host)) {
      setState(() => _error = 'O host não pode conter espaços.');
      return;
    }
    final port = int.tryParse(_port.text.trim());
    if (port == null || port < 1 || port > 65535) {
      setState(() => _error = 'Informe uma porta entre 1 e 65535.');
      return;
    }
    final user = _user.text.trim();
    if (RegExp(r'\s').hasMatch(user)) {
      setState(() => _error = 'O usuário não pode conter espaços.');
      return;
    }
    final identityFile = _identityFile.text.trim();

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final initial = widget.initial;
      if (initial == null) {
        await widget.store.create(
          name: name,
          host: host,
          port: port,
          user: user,
          identityFile: identityFile,
        );
      } else {
        await widget.store.update(
          initial.copyWith(
            name: name,
            host: host,
            port: port,
            user: user,
            identityFile: identityFile,
          ),
        );
      }
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Não foi possível salvar a conexão.';
      });
    }
  }

  Future<void> _delete() async {
    final initial = widget.initial;
    if (initial == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: context.appColors.scrim,
      builder: (_) => _DeleteSshConnectionDialog(connection: initial),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.store.delete(initial);
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Não foi possível excluir a conexão.';
      });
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
    final textStyle = TextStyle(
      fontSize: Type.base,
      fontFamily: Palette.mono,
      color: context.appColors.text,
    );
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
                editing ? 'Editar conexão SSH' : 'Nova conexão SSH',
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
                    const _SshFieldLabel('Nome'),
                    const SizedBox(height: Space.gap),
                    TextField(
                      controller: _name,
                      autofocus: true,
                      textInputAction: TextInputAction.next,
                      onSubmitted: (_) => _hostFocus.requestFocus(),
                      style: textStyle,
                      decoration: _input('ex.: Servidor de produção'),
                    ),
                    const SizedBox(height: Space.pad),
                    const _SshFieldLabel('Host'),
                    const SizedBox(height: Space.gap),
                    TextField(
                      controller: _host,
                      focusNode: _hostFocus,
                      textInputAction: TextInputAction.next,
                      onSubmitted: (_) => _userFocus.requestFocus(),
                      style: textStyle,
                      decoration: _input('ex.: 192.168.0.10'),
                    ),
                    const SizedBox(height: Space.pad),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const _SshFieldLabel('Usuário'),
                              const SizedBox(height: Space.gap),
                              TextField(
                                controller: _user,
                                focusNode: _userFocus,
                                textInputAction: TextInputAction.next,
                                onSubmitted: (_) => _portFocus.requestFocus(),
                                style: textStyle,
                                decoration: _input('ex.: tiago'),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: Space.pad),
                        SizedBox(
                          width: 120,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const _SshFieldLabel('Porta'),
                              const SizedBox(height: Space.gap),
                              TextField(
                                controller: _port,
                                focusNode: _portFocus,
                                keyboardType: TextInputType.number,
                                inputFormatters: [
                                  FilteringTextInputFormatter.digitsOnly,
                                ],
                                textInputAction: TextInputAction.next,
                                onSubmitted: (_) =>
                                    _identityFocus.requestFocus(),
                                style: textStyle,
                                decoration: _input('22'),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: Space.pad),
                    const _SshFieldLabel('Chave privada'),
                    const SizedBox(height: Space.gap),
                    TextField(
                      controller: _identityFile,
                      focusNode: _identityFocus,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _save(),
                      style: textStyle,
                      decoration:
                          _input(
                            'ex.: /caminho/chave.pem ou ~/.ssh/id_ed25519',
                          ).copyWith(
                            suffixIcon: _SshIconButton(
                              icon: Icons.folder_open_rounded,
                              tooltip: 'Selecionar chave',
                              onTap: _pickIdentityFile,
                              hoverEffect: false,
                            ),
                            suffixIconConstraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                          ),
                    ),
                    const SizedBox(height: Space.gap),
                    Text(
                      'Aceita PEM (RSA, EC, Ed25519) e OpenSSH, com ou sem '
                      'senha. Senhas não são armazenadas.',
                      style: TextStyle(
                        fontSize: Type.base - 2,
                        height: 1.4,
                        color: context.appColors.muted,
                      ),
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
                      child: _SshDialogButton(
                        label: 'EXCLUIR',
                        onTap: _saving ? null : _delete,
                      ),
                    ),
                    const SizedBox(width: Space.gap),
                  ],
                  Expanded(
                    child: _SshDialogButton(
                      label: 'CANCELAR',
                      onTap: _saving ? null : () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: Space.gap),
                  Expanded(
                    child: _SshDialogButton(
                      label: _saving
                          ? 'SALVANDO'
                          : (editing ? 'SALVAR' : 'ADICIONAR'),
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

class _DeleteSshConnectionDialog extends StatelessWidget {
  const _DeleteSshConnectionDialog({required this.connection});

  final SshConnection connection;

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
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: context.appColors.bg,
              padding: const EdgeInsets.all(Space.pad),
              child: Text(
                'Excluir conexão SSH',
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
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Remover "${connection.name}" da lista de conexões?',
                    style: TextStyle(
                      fontSize: Type.base,
                      height: 1.5,
                      color: context.appColors.text,
                    ),
                  ),
                  const SizedBox(height: Space.gap),
                  Text(
                    connection.target,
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
                children: [
                  Expanded(
                    child: _SshDialogButton(
                      label: 'CANCELAR',
                      onTap: () => Navigator.of(context).pop(false),
                    ),
                  ),
                  const SizedBox(width: Space.gap),
                  Expanded(
                    child: _SshDialogButton(
                      label: 'EXCLUIR',
                      onTap: () => Navigator.of(context).pop(true),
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

class _SshFieldLabel extends StatelessWidget {
  const _SshFieldLabel(this.text);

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

class _SshDialogButton extends StatelessWidget {
  const _SshDialogButton({required this.label, required this.onTap});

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

class _SshIconButton extends StatefulWidget {
  const _SshIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.hoverEffect = true,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool hoverEffect;

  @override
  State<_SshIconButton> createState() => _SshIconButtonState();
}

class _SshIconButtonState extends State<_SshIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final active = enabled && widget.hoverEffect && _hover;
    return Tooltip(
      message: widget.tooltip,
      child: InkWell(
        onTap: widget.onTap,
        onHover: enabled && widget.hoverEffect
            ? (value) => setState(() => _hover = value)
            : null,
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

class _DrawerSshInteraction extends SshInteraction {
  _DrawerSshInteraction(this.context);

  final BuildContext context;

  @override
  Future<bool> confirmHostKey(SshHostKeyPrompt prompt) async {
    if (!context.mounted) return false;
    return await showDialog<bool>(
          context: context,
          barrierColor: context.appColors.scrim,
          builder: (_) => _HostKeyDialog(prompt: prompt),
        ) ??
        false;
  }

  @override
  Future<String?> requestPassphrase({
    required String identityPath,
    required bool retry,
  }) async {
    if (!context.mounted) return null;
    return showDialog<String>(
      context: context,
      barrierColor: context.appColors.scrim,
      builder: (_) => _SecretPromptDialog(
        title: 'Chave protegida',
        message: retry
            ? 'Senha incorreta. Tente novamente para desbloquear a chave.'
            : 'Digite a senha da chave de identidade $identityPath.',
        confirmLabel: 'DESBLOQUEAR',
      ),
    );
  }

  @override
  Future<String?> requestPassword({required bool retry}) async {
    if (!context.mounted) return null;
    return showDialog<String>(
      context: context,
      barrierColor: context.appColors.scrim,
      builder: (_) => _SecretPromptDialog(
        title: 'Autenticação SSH',
        message: retry
            ? 'Senha incorreta. Digite novamente.'
            : 'Digite a senha do servidor.',
        confirmLabel: 'CONECTAR',
      ),
    );
  }

  @override
  Future<List<String>?> requestUserInfo(SSHUserInfoRequest request) async {
    if (!context.mounted) return null;
    return showDialog<List<String>>(
      context: context,
      barrierColor: context.appColors.scrim,
      builder: (_) => _UserInfoDialog(request: request),
    );
  }
}

class _HostKeyDialog extends StatelessWidget {
  const _HostKeyDialog({required this.prompt});

  final SshHostKeyPrompt prompt;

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
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: context.appColors.bg,
              padding: const EdgeInsets.all(Space.pad),
              child: Text(
                'Confirmar host SSH',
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
                    Text(
                      'O host ${prompt.host}:${prompt.port} apresentou uma chave '
                      'desconhecida. Confira o fingerprint antes de confiar:',
                      style: TextStyle(
                        fontSize: Type.base,
                        height: 1.5,
                        color: context.appColors.text,
                      ),
                    ),
                    const SizedBox(height: Space.pad),
                    const _SshFieldLabel('Tipo da chave'),
                    const SizedBox(height: Space.gap),
                    SelectableText(
                      prompt.keyType,
                      style: TextStyle(
                        fontSize: Type.base,
                        fontFamily: Palette.mono,
                        color: context.appColors.text,
                      ),
                    ),
                    const SizedBox(height: Space.gap),
                    const _SshFieldLabel('Fingerprint SHA-256'),
                    const SizedBox(height: Space.gap),
                    Container(
                      padding: const EdgeInsets.all(Space.gap),
                      decoration: BoxDecoration(
                        color: context.appColors.panel,
                        borderRadius: BorderRadius.circular(Corner.radius),
                        border: Border.all(color: context.appColors.line),
                      ),
                      child: SelectableText(
                        prompt.fingerprint,
                        style: TextStyle(
                          fontSize: Type.base,
                          fontFamily: Palette.mono,
                          color: context.appColors.text,
                        ),
                      ),
                    ),
                    const SizedBox(height: Space.pad),
                    Text(
                      'Ao confirmar, esta chave será adicionada ao seu '
                      'known_hosts.',
                      style: TextStyle(
                        fontSize: Type.base - 2,
                        height: 1.4,
                        color: context.appColors.muted,
                      ),
                    ),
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
                  Expanded(
                    child: _SshDialogButton(
                      label: 'CANCELAR',
                      onTap: () => Navigator.of(context).pop(false),
                    ),
                  ),
                  const SizedBox(width: Space.gap),
                  Expanded(
                    child: _SshDialogButton(
                      label: 'CONFIRMAR',
                      onTap: () => Navigator.of(context).pop(true),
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

class _SecretPromptDialog extends StatefulWidget {
  const _SecretPromptDialog({
    required this.title,
    required this.message,
    required this.confirmLabel,
  });

  final String title;
  final String message;
  final String confirmLabel;

  @override
  State<_SecretPromptDialog> createState() => _SecretPromptDialogState();
}

class _SecretPromptDialogState extends State<_SecretPromptDialog> {
  final TextEditingController _value = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  void _submit() {
    if (_value.text.isEmpty) {
      setState(() => _error = 'Informe a senha.');
      return;
    }
    Navigator.of(context).pop(_value.text);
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
        constraints: const BoxConstraints(maxWidth: 480),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: context.appColors.bg,
              padding: const EdgeInsets.all(Space.pad),
              child: Text(
                widget.title,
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
                    widget.message,
                    style: TextStyle(
                      fontSize: Type.base,
                      height: 1.5,
                      color: context.appColors.text,
                    ),
                  ),
                  const SizedBox(height: Space.pad),
                  TextField(
                    controller: _value,
                    autofocus: true,
                    obscureText: true,
                    enableSuggestions: false,
                    autocorrect: false,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _submit(),
                    style: TextStyle(
                      fontSize: Type.base,
                      color: context.appColors.text,
                    ),
                    decoration: _input('Senha'),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: Space.gap),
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
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            Container(
              color: context.appColors.panel,
              padding: const EdgeInsets.all(Space.pad),
              child: Row(
                children: [
                  Expanded(
                    child: _SshDialogButton(
                      label: 'CANCELAR',
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: Space.gap),
                  Expanded(
                    child: _SshDialogButton(
                      label: widget.confirmLabel,
                      onTap: _submit,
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

class _UserInfoDialog extends StatefulWidget {
  const _UserInfoDialog({required this.request});

  final SSHUserInfoRequest request;

  @override
  State<_UserInfoDialog> createState() => _UserInfoDialogState();
}

class _UserInfoDialogState extends State<_UserInfoDialog> {
  late final List<TextEditingController> _controllers = [
    for (final _ in widget.request.prompts) TextEditingController(),
  ];

  @override
  void dispose() {
    for (final controller in _controllers) {
      controller.dispose();
    }
    super.dispose();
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

  void _submit() {
    Navigator.of(context).pop([for (final c in _controllers) c.text]);
  }

  @override
  Widget build(BuildContext context) {
    final request = widget.request;
    final title = request.name.trim().isEmpty
        ? 'Autenticação adicional'
        : request.name.trim();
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
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 640),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: context.appColors.bg,
              padding: const EdgeInsets.all(Space.pad),
              child: Text(
                title,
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
                    if (request.instruction.trim().isNotEmpty) ...[
                      Text(
                        request.instruction.trim(),
                        style: TextStyle(
                          fontSize: Type.base,
                          height: 1.5,
                          color: context.appColors.text,
                        ),
                      ),
                      const SizedBox(height: Space.pad),
                    ],
                    for (var i = 0; i < request.prompts.length; i++) ...[
                      if (i > 0) const SizedBox(height: Space.pad),
                      Text(
                        request.prompts[i].promptText.trim().isEmpty
                            ? 'Resposta'
                            : request.prompts[i].promptText.trim(),
                        style: TextStyle(
                          fontSize: Type.base,
                          fontWeight: FontWeight.w600,
                          color: context.appColors.muted,
                        ),
                      ),
                      const SizedBox(height: Space.gap),
                      TextField(
                        controller: _controllers[i],
                        autofocus: i == 0,
                        obscureText: !request.prompts[i].echo,
                        enableSuggestions: false,
                        autocorrect: false,
                        textInputAction: i == request.prompts.length - 1
                            ? TextInputAction.done
                            : TextInputAction.next,
                        onSubmitted: i == request.prompts.length - 1
                            ? (_) => _submit()
                            : null,
                        style: TextStyle(
                          fontSize: Type.base,
                          color: context.appColors.text,
                        ),
                        decoration: _input('Resposta'),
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
                  Expanded(
                    child: _SshDialogButton(
                      label: 'CANCELAR',
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: Space.gap),
                  Expanded(
                    child: _SshDialogButton(label: 'CONFIRMAR', onTap: _submit),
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
