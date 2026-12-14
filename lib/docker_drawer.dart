import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

import 'file_content.dart';
import 'interface_theme.dart';
import 'script_drawer.dart' show Corner, IconSize, Palette, Space, Type;
import 'terminal_controller.dart';

/// Right-side drawer that reads and runs a Docker Compose file.
class DockerDrawer extends StatefulWidget {
  const DockerDrawer({
    super.key,
    required this.controller,
    required this.path,
    required this.visible,
    required this.onClose,
    this.statusLoader,
  });

  final TerminalController controller;

  /// Folder selected in the files drawer.
  final String path;
  final bool visible;
  final VoidCallback onClose;

  /// Reads each service state. Injected by tests; defaults to `compose ps`.
  final Future<Map<String, DockerServiceState>> Function(String composePath)?
  statusLoader;

  @override
  State<DockerDrawer> createState() => _DockerDrawerState();
}

class _ComposeService {
  const _ComposeService({required this.name, required this.image});

  final String name;
  final String image;
}

/// State of a service as reported by `docker compose ps`.
@immutable
class DockerServiceState {
  const DockerServiceState({required this.state, required this.detail});

  final String state;
  final String detail;

  bool get isRunning => state == 'running';
}

class _DockerResult {
  const _DockerResult(this.exitCode, this.output);

  final int exitCode;
  final String output;
}

class _DockerDrawerState extends State<DockerDrawer> {
  static const _exitMarker = '__TERMUP_DOCKER_EXIT__';

  late String _path = widget.path;
  bool _remote = false;
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String? _message;
  String? _composePath;
  List<String> _composeFiles = const [];
  List<_ComposeService> _services = const [];
  Map<String, DockerServiceState> _states = const {};
  bool _statusLoaded = false;
  Set<String> _selected = <String>{};
  String _content = '';
  String? _feedback;
  bool _feedbackError = false;
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    if (widget.visible) _load();
  }

  @override
  void didUpdateWidget(covariant DockerDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final opened = !oldWidget.visible && widget.visible;
    final pathChanged = widget.visible && oldWidget.path != widget.path;
    if (opened || pathChanged) {
      _path = widget.path;
      _load();
    }
  }

  bool _isComposeFile(String name) {
    final lower = name.toLowerCase();
    if (!lower.endsWith('.yml') && !lower.endsWith('.yaml')) return false;
    return lower.contains('compose');
  }

  int _composeRank(String name) {
    const order = [
      'compose.yaml',
      'compose.yml',
      'docker-compose.yaml',
      'docker-compose.yml',
    ];
    final index = order.indexOf(name.toLowerCase());
    return index < 0 ? order.length : index;
  }

  Future<List<String>> _discoverComposeFiles() async {
    final names = <String>[];
    try {
      if (_remote) {
        final entries = await widget.controller.listShellDirectory(_path);
        if (entries != null) {
          for (final entry in entries) {
            if (!entry.isDirectory && _isComposeFile(entry.name)) {
              names.add(entry.name);
            }
          }
        }
      } else {
        final directory = Directory(_path);
        if (await directory.exists()) {
          await for (final entity in directory.list(followLinks: false)) {
            final name = p.basename(entity.path);
            if (entity is Directory) continue;
            if (_isComposeFile(name)) names.add(name);
          }
        }
      }
    } catch (_) {
      // Discovery is best effort; the empty message explains the result.
    }
    names.sort((a, b) {
      final rank = _composeRank(a).compareTo(_composeRank(b));
      return rank != 0 ? rank : a.toLowerCase().compareTo(b.toLowerCase());
    });
    return [
      for (final name in names)
        _remote ? p.posix.join(_path, name) : p.join(_path, name),
    ];
  }

  List<_ComposeService> _parseServices(String content) {
    final document = loadYaml(content);
    final rawServices = document is Map ? document['services'] : null;
    final services = <_ComposeService>[];
    if (rawServices is! Map) return services;
    for (final entry in rawServices.entries) {
      final name = '${entry.key}'.trim();
      if (name.isEmpty) continue;
      var image = '';
      final value = entry.value;
      if (value is Map) {
        final rawImage = value['image'];
        if (rawImage != null) image = '$rawImage';
      }
      services.add(_ComposeService(name: name, image: image));
    }
    return services;
  }

  Future<void> _load() async {
    final id = ++_requestId;
    setState(() {
      _loading = true;
      _error = null;
      _message = null;
      _feedback = null;
      _states = const {};
      _statusLoaded = false;
    });

    try {
      final remote = await widget.controller.isRemoteShell(force: true);
      if (!mounted || id != _requestId) return;
      _remote = remote;

      final files = await _discoverComposeFiles();
      if (!mounted || id != _requestId) return;

      final selected = files.contains(_composePath)
          ? _composePath
          : (files.isEmpty ? null : files.first);
      if (selected == null) {
        setState(() {
          _composeFiles = files;
          _composePath = null;
          _services = const [];
          _selected = <String>{};
          _content = '';
          _loading = false;
          _message = 'Nenhum arquivo Docker Compose encontrado nesta pasta.';
        });
        return;
      }

      final content = await readTextFile(
        controller: widget.controller,
        path: selected,
        remote: remote,
      );
      if (!mounted || id != _requestId) return;
      final services = _parseServices(content);
      if (!mounted || id != _requestId) return;

      setState(() {
        _composeFiles = files;
        _composePath = selected;
        _content = content;
        _services = services;
        _selected = {for (final service in services) service.name};
        _loading = false;
      });
      unawaited(_refreshStatus());
    } catch (_) {
      if (!mounted || id != _requestId) return;
      setState(() {
        _loading = false;
        _error = 'Não foi possível ler o Docker Compose.';
      });
    }
  }

  Future<_DockerResult> _composeCommand(
    String composePath,
    List<String> args, {
    Duration? timeout = const Duration(seconds: 120),
  }) async {
    if (!_remote) {
      try {
        final process = Process.run('docker', [
          'compose',
          '-f',
          composePath,
          ...args,
        ], workingDirectory: _path);
        final result = timeout == null
            ? await process
            : await process.timeout(timeout);
        return _DockerResult(
          result.exitCode,
          '${result.stdout}\n${result.stderr}',
        );
      } on TimeoutException {
        return const _DockerResult(1, 'Tempo esgotado ao executar o Docker.');
      } catch (_) {
        return const _DockerResult(127, 'Docker não encontrado.');
      }
    }

    final quotedArgs = args.map(quoteShellPath).join(' ');
    final command =
        'cd -- ${quoteShellPath(_path)} && '
        'docker compose -f ${quoteShellPath(composePath)} $quotedArgs 2>&1; '
        "printf '$_exitMarker%s' \"\$?\"";
    final output = await widget.controller.runShellCommand(
      command,
      hideTrailingPrompt: true,
      timeout: timeout ?? const Duration(seconds: 120),
    );
    if (output == null) {
      return const _DockerResult(1, 'Falha ao executar o Docker.');
    }
    final index = output.lastIndexOf(_exitMarker);
    if (index < 0) return _DockerResult(0, output);
    final code =
        int.tryParse(output.substring(index + _exitMarker.length).trim()) ?? 0;
    return _DockerResult(code, output.substring(0, index));
  }

  Future<void> _refreshStatus() async {
    final compose = _composePath;
    if (compose == null) return;
    final loader = widget.statusLoader;
    final states = loader != null
        ? await loader(compose)
        : await _queryStatus(compose);
    if (!mounted) return;
    setState(() {
      _states = states;
      _statusLoaded = true;
    });
  }

  Future<Map<String, DockerServiceState>> _queryStatus(String compose) async {
    final result = await _composeCommand(compose, [
      'ps',
      '--all',
      '--format',
      '{{.Service}}\t{{.State}}\t{{.Status}}',
    ], timeout: null);
    final states = <String, DockerServiceState>{};
    if (result.exitCode == 0) {
      for (final raw in result.output.split('\n')) {
        final line = raw.trim();
        if (line.isEmpty) continue;
        final parts = line.split('\t');
        if (parts.length < 2) continue;
        final name = parts[0].trim();
        if (name.isEmpty) continue;
        final state = parts[1].trim();
        final detail = parts.length > 2 ? parts[2].trim() : '';
        final previous = states[name];
        if (previous == null ||
            _stateRank(state) > _stateRank(previous.state)) {
          states[name] = DockerServiceState(state: state, detail: detail);
        }
      }
    }
    return states;
  }

  int _stateRank(String state) => switch (state) {
    'running' => 5,
    'restarting' => 4,
    'paused' => 3,
    'created' => 2,
    'dead' => 0,
    _ => 1,
  };

  String _stateLabel(String? state) => switch (state) {
    'running' => 'Rodando',
    'restarting' => 'Reiniciando',
    'paused' => 'Pausado',
    'created' => 'Criado',
    'dead' => 'Morto',
    _ => 'Parado',
  };

  Color _stateColor(BuildContext context, String? state) {
    if (state == 'running') {
      return Theme.of(context).brightness == Brightness.light
          ? const Color(0xFF1A7F37)
          : const Color(0xFF98C379);
    }
    if (state == 'restarting' || state == 'paused') {
      return context.appColors.accent;
    }
    if (state == 'dead') return context.appColors.danger;
    return context.appColors.muted;
  }

  Future<void> _run(List<String> args, {required String label}) async {
    final compose = _composePath;
    if (compose == null || _busy) return;
    setState(() {
      _busy = true;
      _feedback = null;
    });
    final result = await _composeCommand(compose, args);
    if (!mounted) return;
    final output = result.output.trim();
    setState(() {
      _busy = false;
      _feedbackError = result.exitCode != 0;
      _feedback = output.isEmpty
          ? (result.exitCode == 0 ? '$label: concluído.' : '$label: falhou.')
          : output;
    });
    unawaited(_refreshStatus());
  }

  List<String> get _selectedNames => [
    for (final service in _services)
      if (_selected.contains(service.name)) service.name,
  ];

  Future<void> _runSelected() async {
    final names = _selectedNames;
    if (names.isEmpty) {
      setState(() {
        _feedbackError = true;
        _feedback = 'Marque ao menos um serviço.';
      });
      return;
    }
    await _run(['up', '-d', ...names], label: 'Executar selecionados');
  }

  Future<void> _runOne(String name) =>
      _run(['up', '-d', name], label: 'Executar $name');

  Future<void> _stopSelected() async {
    final names = _selectedNames;
    if (names.isEmpty) {
      setState(() {
        _feedbackError = true;
        _feedback = 'Marque ao menos um serviço.';
      });
      return;
    }
    await _run(['stop', ...names], label: 'Parar selecionados');
  }

  Future<void> _down() async {
    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: context.appColors.scrim,
      builder: (_) => _DownDialog(composePath: _composePath ?? ''),
    );
    if (confirmed != true || !mounted) return;
    await _run(['down'], label: 'Derrubar');
  }

  void _toggle(String name) {
    setState(() {
      if (!_selected.remove(name)) _selected.add(name);
    });
  }

  bool get _allSelected =>
      _services.isNotEmpty && _selected.length == _services.length;

  bool get _noneSelected => _selected.isEmpty;

  bool? get _selectionValue =>
      _allSelected ? true : (_noneSelected ? false : null);

  void _toggleAll(bool? value) {
    setState(() {
      if (value == true) {
        _selected = {for (final service in _services) service.name};
      } else {
        _selected = <String>{};
      }
    });
  }

  Map? _serviceData(String name) {
    try {
      final document = loadYaml(_content);
      if (document is Map) {
        final services = document['services'];
        if (services is Map) {
          final value = services[name];
          if (value is Map) return value;
        }
      }
    } catch (_) {
      // Fall back to an empty form when the file cannot be parsed.
    }
    return null;
  }

  Future<void> _editService(_ComposeService service) async {
    final compose = _composePath;
    if (compose == null || _busy) return;
    final data = _serviceData(service.name);
    final updates = await showGeneralDialog<Map<String, Object?>>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Editar serviço',
      barrierColor: context.appColors.scrim,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, _, _) => _ServiceEditDrawer(
        name: service.name,
        data: data ?? const <String, Object?>{},
      ),
      transitionBuilder: (_, animation, _, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        );
      },
    );
    if (updates == null || updates.isEmpty || !mounted) return;

    final editor = YamlEditor(_content);
    var failed = false;
    for (final entry in updates.entries) {
      final path = ['services', service.name, entry.key];
      try {
        if (entry.value == null) {
          if (data != null && data.containsKey(entry.key)) {
            editor.remove(path);
          }
        } else {
          editor.update(path, entry.value);
        }
      } catch (_) {
        failed = true;
      }
    }
    if (failed) {
      setState(() {
        _feedbackError = true;
        _feedback = 'Não foi possível editar o serviço.';
      });
      return;
    }

    final updated = editor.toString();
    setState(() {
      _busy = true;
      _feedback = null;
    });
    try {
      await writeTextFile(
        controller: widget.controller,
        path: compose,
        remote: _remote,
        content: updated,
      );
      if (!mounted) return;
      final services = _parseServices(updated);
      setState(() {
        _content = updated;
        _services = services;
        _selected = {
          for (final item in services)
            if (_selected.contains(item.name)) item.name,
        };
        _busy = false;
        _feedbackError = false;
        _feedback = 'Serviço ${service.name} atualizado.';
      });
      unawaited(_refreshStatus());
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _feedbackError = true;
        _feedback = 'Não foi possível salvar o serviço.';
      });
    }
  }

  void _selectCompose(String path) {
    if (path == _composePath) return;
    setState(() => _composePath = path);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.appColors.surface,
      elevation: 24,
      shadowColor: Colors.black,
      child: Container(
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: context.appColors.line)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(),
            Expanded(child: _body()),
          ],
        ),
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
            SvgPicture.asset(
              'assets/icons/docker.svg',
              width: IconSize.base,
              height: IconSize.base,
            ),
            const SizedBox(width: Space.gap),
            Expanded(
              child: Text(
                'Docker Compose',
                style: TextStyle(
                  fontSize: Type.base,
                  fontWeight: FontWeight.w600,
                  color: context.appColors.text,
                ),
              ),
            ),
            if (_composeFiles.length > 1) ...[
              _composeSelector(),
              const SizedBox(width: Space.gap),
            ],
            _DockerIconButton(
              icon: Icons.close_rounded,
              tooltip: 'Fechar',
              onTap: widget.onClose,
            ),
          ],
        ),
      ),
    );
  }

  Widget _composeSelector() {
    final current = _composePath;
    return PopupMenuButton<String>(
      tooltip: 'Escolher arquivo',
      color: context.appColors.panel,
      onSelected: _selectCompose,
      itemBuilder: (context) => [
        for (final file in _composeFiles)
          PopupMenuItem<String>(
            value: file,
            child: Text(
              p.basename(file),
              style: TextStyle(
                fontSize: Type.base,
                fontFamily: Palette.mono,
                color: context.appColors.text,
              ),
            ),
          ),
      ],
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 180),
            child: Text(
              current == null ? 'Compose' : p.basename(current),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: Type.base,
                fontFamily: Palette.mono,
                color: context.appColors.muted,
              ),
            ),
          ),
          const SizedBox(width: 4),
          Icon(
            Icons.expand_more_rounded,
            size: 18,
            color: context.appColors.muted,
          ),
        ],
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
      return _centeredMessage(_error!, action: _load);
    }
    if (_composePath == null) {
      return _centeredMessage(
        _message ?? 'Nenhum arquivo Docker Compose encontrado nesta pasta.',
        action: _load,
      );
    }
    return _contentBody();
  }

  Widget _centeredMessage(String text, {required VoidCallback action}) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Space.pad),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.inbox_outlined,
              size: 48,
              color: context.appColors.muted,
            ),
            const SizedBox(height: Space.pad),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: Type.base,
                height: 1.5,
                color: context.appColors.muted,
              ),
            ),
            const SizedBox(height: Space.pad),
            _DockerTextButton(label: 'PESQUISAR NOVAMENTE', onTap: action),
          ],
        ),
      ),
    );
  }

  Widget _contentBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _servicesHeader(),
        Expanded(
          child: _services.isEmpty
              ? Center(
                  child: Text(
                    'Nenhum serviço configurado.',
                    style: TextStyle(
                      fontSize: Type.base,
                      color: context.appColors.muted,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: EdgeInsets.zero,
                  itemCount: _services.length,
                  itemBuilder: (context, index) {
                    final service = _services[index];
                    return _serviceRow(service);
                  },
                ),
        ),
        if (_feedback != null) _feedbackView(_feedback!),
        _actionBar(),
      ],
    );
  }

  Widget _servicesHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(
        Space.pad,
        Space.gap,
        Space.pad,
        Space.gap,
      ),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.appColors.line)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 24,
            height: 24,
            child: Checkbox(
              value: _selectionValue,
              tristate: true,
              onChanged: _toggleAll,
              activeColor: context.appColors.accent,
              checkColor: context.appColors.bg,
              side: BorderSide(color: context.appColors.line, width: 2),
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
            ),
          ),
          const SizedBox(width: Space.gap),
          Expanded(
            child: Text(
              'Serviços',
              style: TextStyle(
                fontSize: Type.base,
                fontWeight: FontWeight.w600,
                color: context.appColors.muted,
              ),
            ),
          ),
          Text(
            '${_selected.length} / ${_services.length}',
            style: TextStyle(
              fontSize: Type.base,
              fontFamily: Palette.mono,
              color: context.appColors.muted,
            ),
          ),
        ],
      ),
    );
  }

  Widget _serviceRow(_ComposeService service) {
    final selected = _selected.contains(service.name);
    final state = _states[service.name];
    final statusLabel = _statusLoaded
        ? _stateLabel(state?.state)
        : 'Verificando…';
    final statusColor = _statusLoaded
        ? _stateColor(context, state?.state)
        : context.appColors.muted;
    return InkWell(
      onTap: () => _editService(service),
      mouseCursor: SystemMouseCursors.click,
      hoverColor: context.appColors.hover,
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
            SizedBox(
              width: 24,
              height: 24,
              child: Checkbox(
                value: selected,
                onChanged: (_) => _toggle(service.name),
                activeColor: context.appColors.accent,
                checkColor: context.appColors.bg,
                side: BorderSide(color: context.appColors.line, width: 2),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
            ),
            const SizedBox(width: Space.gap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    service.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: Type.base,
                      fontFamily: Palette.mono,
                      fontWeight: FontWeight.w600,
                      color: context.appColors.text,
                    ),
                  ),
                  if (service.image.isNotEmpty)
                    Text(
                      service.image,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: Type.base,
                        fontFamily: Palette.mono,
                        color: context.appColors.muted,
                      ),
                    ),
                ],
              ),
            ),
            _statusChip(
              label: statusLabel,
              color: statusColor,
              detail: state?.detail,
            ),
            const SizedBox(width: Space.gap),
            _DockerIconButton(
              icon: Icons.play_arrow_rounded,
              tooltip: 'Executar ${service.name}',
              onTap: _busy ? null : () => _runOne(service.name),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusChip({
    required String label,
    required Color color,
    String? detail,
  }) {
    return Tooltip(
      message: detail == null || detail.isEmpty ? label : detail,
      waitDuration: const Duration(milliseconds: 400),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(shape: BoxShape.circle, color: color),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(fontSize: Type.base - 2, color: color),
          ),
        ],
      ),
    );
  }

  Widget _feedbackView(String text) {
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
          text,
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

  Widget _actionBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(
        Space.pad,
        Space.gap,
        Space.gap,
        Space.gap,
      ),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.appColors.line)),
      ),
      child: Row(
        children: [
          if (_busy)
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          const Spacer(),
          _groupedActions([
            _DockerActionButton(
              icon: Icons.refresh_rounded,
              tooltip: 'Atualizar',
              onTap: _busy ? null : _load,
            ),
          ]),
          const SizedBox(width: Space.gap),
          _groupedActions([
            _DockerActionButton(
              icon: Icons.play_arrow_rounded,
              tooltip: 'Executar selecionados',
              onTap: _busy || _noneSelected ? null : _runSelected,
            ),
            _DockerActionButton(
              icon: Icons.stop_rounded,
              tooltip: 'Parar selecionados',
              onTap: _busy || _noneSelected ? null : _stopSelected,
            ),
          ]),
          const SizedBox(width: Space.gap),
          _groupedActions([
            _DockerActionButton(
              icon: Icons.delete_outline_rounded,
              tooltip: 'Derrubar (remove os containers)',
              onTap: _busy ? null : _down,
            ),
          ]),
        ],
      ),
    );
  }

  Widget _groupedActions(List<Widget> buttons) {
    return Material(
      color: context.appColors.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corner.radius),
        side: BorderSide(color: context.appColors.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var index = 0; index < buttons.length; index++) ...[
            buttons[index],
            if (index < buttons.length - 1)
              Container(width: 1, height: 24, color: context.appColors.line),
          ],
        ],
      ),
    );
  }
}

String _scalar(Object? value) => value == null ? '' : '$value';

String _commandText(Object? value) {
  if (value is List) return value.map((item) => '$item').join(' ');
  return _scalar(value);
}

List<String> _scalarList(Object? value) {
  if (value is! List) return const [];
  return [for (final item in value) '$item'];
}

Map<String, String> _scalarMap(Object? value) {
  if (value is Map) {
    return {
      for (final entry in value.entries)
        '${entry.key}': entry.value == null ? '' : '${entry.value}',
    };
  }
  if (value is List) {
    final result = <String, String>{};
    for (final item in value) {
      final text = '$item';
      final index = text.indexOf('=');
      if (index > 0) {
        result[text.substring(0, index).trim()] = text
            .substring(index + 1)
            .trim();
      }
    }
    return result;
  }
  return const {};
}

List<String> _parseLines(String text) => [
  for (final line in text.split('\n'))
    if (line.trim().isNotEmpty) line.trim(),
];

bool _listEquals(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var index = 0; index < a.length; index++) {
    if (a[index] != b[index]) return false;
  }
  return true;
}

bool _mapEquals(Map<String, String> a, Map<String, String> b) {
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    if (b[entry.key] != entry.value) return false;
  }
  return true;
}

class _ServiceEditDrawer extends StatefulWidget {
  const _ServiceEditDrawer({required this.name, required this.data});

  final String name;
  final Map data;

  @override
  State<_ServiceEditDrawer> createState() => _ServiceEditDrawerState();
}

class _ServiceEditDrawerState extends State<_ServiceEditDrawer> {
  late final TextEditingController _image;
  late final TextEditingController _containerName;
  late final TextEditingController _command;
  late final TextEditingController _restart;
  late final TextEditingController _ports;
  late final TextEditingController _environment;
  late final TextEditingController _volumes;

  late final String _initialImage;
  late final String _initialContainerName;
  late final String _initialCommand;
  late final String _initialRestart;
  late final List<String> _initialPorts;
  late final List<String> _initialVolumes;
  late final Map<String, String> _initialEnvironment;

  String? _error;

  @override
  void initState() {
    super.initState();
    final data = widget.data;
    _initialImage = _scalar(data['image']);
    _initialContainerName = _scalar(data['container_name']);
    _initialCommand = _commandText(data['command']);
    _initialRestart = _scalar(data['restart']);
    _initialPorts = _scalarList(data['ports']);
    _initialVolumes = _scalarList(data['volumes']);
    _initialEnvironment = _scalarMap(data['environment']);

    _image = TextEditingController(text: _initialImage);
    _containerName = TextEditingController(text: _initialContainerName);
    _command = TextEditingController(text: _initialCommand);
    _restart = TextEditingController(text: _initialRestart);
    _ports = TextEditingController(text: _initialPorts.join('\n'));
    _volumes = TextEditingController(text: _initialVolumes.join('\n'));
    _environment = TextEditingController(
      text: [
        for (final entry in _initialEnvironment.entries)
          '${entry.key}=${entry.value}',
      ].join('\n'),
    );
  }

  @override
  void dispose() {
    _image.dispose();
    _containerName.dispose();
    _command.dispose();
    _restart.dispose();
    _ports.dispose();
    _environment.dispose();
    _volumes.dispose();
    super.dispose();
  }

  void _submit() {
    final updates = <String, Object?>{};

    void scalar(String key, TextEditingController controller, String initial) {
      final value = controller.text.trim();
      if (value == initial.trim()) return;
      updates[key] = value.isEmpty ? null : value;
    }

    scalar('image', _image, _initialImage);
    scalar('container_name', _containerName, _initialContainerName);
    scalar('command', _command, _initialCommand);
    scalar('restart', _restart, _initialRestart);

    final ports = _parseLines(_ports.text);
    if (!_listEquals(ports, _initialPorts)) {
      updates['ports'] = ports.isEmpty ? null : ports;
    }

    final volumes = _parseLines(_volumes.text);
    if (!_listEquals(volumes, _initialVolumes)) {
      updates['volumes'] = volumes.isEmpty ? null : volumes;
    }

    final environment = <String, String>{};
    for (final line in _parseLines(_environment.text)) {
      final index = line.indexOf('=');
      if (index <= 0) {
        setState(() => _error = 'Use KEY=VALOR em cada linha do ambiente.');
        return;
      }
      environment[line.substring(0, index).trim()] = line
          .substring(index + 1)
          .trim();
    }
    if (!_mapEquals(environment, _initialEnvironment)) {
      updates['environment'] = environment.isEmpty ? null : environment;
    }

    Navigator.of(context).pop(updates);
  }

  Widget _field({
    required String label,
    required TextEditingController controller,
    required String hint,
    int lines = 1,
  }) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(Corner.radius),
      borderSide: BorderSide(color: context.appColors.line),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: Type.base,
            fontWeight: FontWeight.w600,
            color: context.appColors.muted,
          ),
        ),
        const SizedBox(height: Space.gap),
        TextField(
          controller: controller,
          minLines: lines,
          maxLines: lines,
          style: TextStyle(
            fontSize: Type.base,
            fontFamily: Palette.mono,
            color: context.appColors.text,
          ),
          decoration: InputDecoration(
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
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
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
                    Material(
                      color: context.appColors.bg,
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(
                          Space.pad,
                          Space.gap,
                          Space.gap,
                          Space.gap,
                        ),
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(color: context.appColors.line),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.edit_outlined,
                              size: IconSize.base,
                              color: context.appColors.muted,
                            ),
                            const SizedBox(width: Space.gap),
                            Expanded(
                              child: Text(
                                'Editar serviço: ${widget.name}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: Type.base,
                                  fontWeight: FontWeight.w600,
                                  color: context.appColors.text,
                                ),
                              ),
                            ),
                            _DockerIconButton(
                              icon: Icons.close_rounded,
                              tooltip: 'Fechar',
                              onTap: () => Navigator.of(context).pop(),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(Space.pad),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _field(
                              label: 'Imagem',
                              controller: _image,
                              hint: 'nginx:alpine',
                            ),
                            const SizedBox(height: Space.pad),
                            _field(
                              label: 'Nome do container',
                              controller: _containerName,
                              hint: 'meu-container',
                            ),
                            const SizedBox(height: Space.pad),
                            _field(
                              label: 'Comando',
                              controller: _command,
                              hint: 'npm start',
                            ),
                            const SizedBox(height: Space.pad),
                            _field(
                              label: 'Reinício',
                              controller: _restart,
                              hint: 'unless-stopped',
                            ),
                            const SizedBox(height: Space.pad),
                            _field(
                              label: 'Portas',
                              controller: _ports,
                              hint: '8080:80',
                              lines: 3,
                            ),
                            const SizedBox(height: Space.pad),
                            _field(
                              label: 'Ambiente',
                              controller: _environment,
                              hint: 'KEY=VALOR',
                              lines: 4,
                            ),
                            const SizedBox(height: Space.pad),
                            _field(
                              label: 'Volumes',
                              controller: _volumes,
                              hint: './dados:/data',
                              lines: 3,
                            ),
                            if (_error != null) ...[
                              const SizedBox(height: Space.pad),
                              Text(
                                _error!,
                                style: TextStyle(
                                  fontSize: Type.base,
                                  height: 1.4,
                                  color: context.appColors.danger,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(Space.pad),
                      decoration: BoxDecoration(
                        color: context.appColors.panel,
                        border: Border(
                          top: BorderSide(color: context.appColors.line),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: _DockerTextButton(
                              label: 'CANCELAR',
                              onTap: () => Navigator.of(context).pop(),
                            ),
                          ),
                          const SizedBox(width: Space.gap),
                          Expanded(
                            child: _DockerTextButton(
                              label: 'SALVAR',
                              onTap: _submit,
                            ),
                          ),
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
}

class _DockerIconButton extends StatelessWidget {
  const _DockerIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        mouseCursor: enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        borderRadius: BorderRadius.circular(Corner.radius),
        hoverColor: context.appColors.hover,
        child: Padding(
          padding: const EdgeInsets.all(Space.gap),
          child: Icon(
            icon,
            size: IconSize.base,
            color: enabled
                ? context.appColors.muted
                : context.appColors.muted.withValues(alpha: 0.35),
          ),
        ),
      ),
    );
  }
}

class _DockerActionButton extends StatelessWidget {
  const _DockerActionButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        mouseCursor: enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        hoverColor: context.appColors.hover,
        child: SizedBox(
          height: 48,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.pad),
            child: Icon(
              icon,
              size: IconSize.base,
              semanticLabel: tooltip,
              color: enabled
                  ? context.appColors.text
                  : context.appColors.muted.withValues(alpha: 0.35),
            ),
          ),
        ),
      ),
    );
  }
}

class _DockerTextButton extends StatelessWidget {
  const _DockerTextButton({required this.label, required this.onTap});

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
            mouseCursor: WidgetStatePropertyAll(
              onTap == null
                  ? SystemMouseCursors.basic
                  : SystemMouseCursors.click,
            ),
          ),
      child: Text(label),
    );
  }
}

class _DownDialog extends StatelessWidget {
  const _DownDialog({required this.composePath});

  final String composePath;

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
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: context.appColors.bg,
              padding: const EdgeInsets.all(Space.pad),
              child: Text(
                'Derrubar serviços',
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
                'Isso executa "docker compose down" em '
                '${p.basename(composePath)}, removendo containers e redes '
                'do projeto.',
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
                    child: _DockerTextButton(
                      label: 'CANCELAR',
                      onTap: () => Navigator.of(context).pop(false),
                    ),
                  ),
                  const SizedBox(width: Space.gap),
                  Expanded(
                    child: _DockerTextButton(
                      label: 'DERRUBAR',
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
