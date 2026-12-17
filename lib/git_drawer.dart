import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'interface_theme.dart';
import 'script_drawer.dart' show Corner, IconSize, Palette, Space, Type;
import 'svg_icon.dart';
import 'terminal_controller.dart';

class GitDrawer extends StatefulWidget {
  const GitDrawer({
    super.key,
    required this.controller,
    required this.visible,
    required this.onClose,
    this.path,
  });

  final TerminalController controller;
  final bool visible;
  final VoidCallback onClose;

  /// Folder to inspect instead of the shell's current directory.
  final String? path;

  @override
  State<GitDrawer> createState() => _GitDrawerState();
}

class _GitDrawerState extends State<GitDrawer>
    with SingleTickerProviderStateMixin {
  static const _exitMarker = '__TERMUP_GIT_EXIT__';

  late final TabController _tabController = TabController(
    length: 3,
    vsync: this,
  );

  String _path = '';
  String? _root;
  List<_GitBranch> _branches = const [];
  List<_GitChange> _changes = const [];
  List<String> _remotes = const [];
  List<_GitRemote> _remoteEntries = const [];
  bool _loading = true;
  bool _remote = false;
  String? _message;
  int _requestId = 0;
  int _statusRequestId = 0;
  final Set<String> _staging = {};
  final Map<String, int> _changeOrder = {};
  int _nextChangeOrder = 0;
  bool _stagingAll = false;

  String get _targetPath => widget.path ?? widget.controller.currentDirectory;

  @override
  void initState() {
    super.initState();
    _path = _targetPath;
    if (widget.visible) _load();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant GitDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final opened = !oldWidget.visible && widget.visible;
    final controllerChanged = oldWidget.controller != widget.controller;
    final pathChanged = widget.visible && _path != _targetPath;
    if (opened || controllerChanged || pathChanged) {
      _path = _targetPath;
      _load();
    }
  }

  /// Runs Git locally, or through the active shell when the session is remote.
  ///
  /// Remote output merges stderr into stdout, so the command appends an exit
  /// marker to recover the exit status without relying on dart:io.
  Future<_GitResult> _git(
    List<String> args, {
    String? directory,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final dir = directory ?? _path;

    if (!_remote) {
      try {
        final result = await Process.run('git', ['-C', dir, ...args]);
        return _GitResult(
          result.exitCode,
          result.stdout.toString(),
          result.stderr.toString(),
        );
      } catch (_) {
        return const _GitResult(127, '', '');
      }
    }

    if (!widget.controller.isRunning) return const _GitResult(125, '', '');

    final quoted = args.map(_shellQuote).join(' ');
    // Wrap in `sh -c` so it works regardless of the interactive shell
    // (bash, zsh, fish, ...), while `$1` carries the directory untouched.
    final script =
        'cd -- "\$1" && GIT_PAGER=cat GIT_TERMINAL_PROMPT=0 git $quoted ; '
        "printf '\\n$_exitMarker%s\\n' \$?";
    final command = 'sh -c ${_shellQuote(script)} sh ${_shellQuote(dir)}';
    final output = await widget.controller.runShellCommand(
      command,
      hideTrailingPrompt: true,
      timeout: timeout,
    );
    if (output == null) return const _GitResult(125, '', '');

    final markerIndex = output.lastIndexOf(_exitMarker);
    if (markerIndex == -1) {
      return _GitResult(125, output.trimRight(), '');
    }
    final code =
        int.tryParse(
          output.substring(markerIndex + _exitMarker.length).trim(),
        ) ??
        125;
    return _GitResult(code, output.substring(0, markerIndex).trimRight(), '');
  }

  Future<void> _load() async {
    final id = ++_requestId;
    final previousRoot = _root;
    setState(() {
      _loading = true;
      _message = null;
      _root = null;
      _branches = const [];
      _changes = const [];
      _remotes = const [];
      _remoteEntries = const [];
    });

    try {
      final remote = await widget.controller.isRemoteShell(force: true);
      if (!mounted || id != _requestId) return;
      _remote = remote;

      if (widget.path == null) {
        if (remote) {
          await widget.controller.resolveCurrentDirectoryFromShell();
          if (!mounted || id != _requestId) return;
        }
        final path = widget.controller.currentDirectory;
        if (path.isNotEmpty) _path = path;
      }

      final rootResult = await _git(['rev-parse', '--show-toplevel']);
      if (!mounted || id != _requestId) return;
      if (rootResult.exitCode != 0) {
        final details = '${rootResult.stdout}\n${rootResult.stderr}'
            .toLowerCase();
        final missing =
            rootResult.exitCode == 127 ||
            details.contains('not found') ||
            details.contains('não encontrado');
        setState(() {
          _loading = false;
          _message = missing
              ? 'O Git não está instalado ou não está no PATH desta sessão.'
              : 'A pasta atual não é um repositório Git.';
        });
        return;
      }

      final root = rootResult.stdout
          .split('\n')
          .map((line) => line.trim())
          .lastWhere((line) => line.isNotEmpty, orElse: () => '');
      if (root.isEmpty) {
        setState(() {
          _loading = false;
          _message = 'A pasta atual não é um repositório Git.';
        });
        return;
      }

      final results = await Future.wait([
        _git([
          'branch',
          '--sort=refname',
          '--format=%(refname:short)%09%(HEAD)%09%(upstream:short)',
        ], directory: root),
        _git([
          'status',
          '--porcelain=v1',
          '--untracked-files=all',
        ], directory: root),
        _git(['remote', '-v'], directory: root),
      ]);

      if (!mounted || id != _requestId) return;
      if (results[0].exitCode != 0 || results[1].exitCode != 0) {
        setState(() {
          _loading = false;
          _message = 'Não foi possível consultar o repositório Git.';
        });
        return;
      }

      setState(() {
        if (previousRoot != root) {
          _changeOrder.clear();
          _nextChangeOrder = 0;
        }
        _root = root;
        _branches = _parseBranches(results[0].stdout);
        _changes = _stabilizeChanges(_parseChanges(results[1].stdout));
        final remoteEntries = results[2].exitCode == 0
            ? _parseRemoteEntries(results[2].stdout)
            : const <_GitRemote>[];
        _remoteEntries = remoteEntries;
        _remotes = [for (final remote in remoteEntries) remote.name];
        _loading = false;
      });
    } catch (_) {
      if (!mounted || id != _requestId) return;
      setState(() {
        _loading = false;
        _message = 'Não foi possível executar o Git.';
      });
    }
  }

  List<_GitBranch> _parseBranches(String output) {
    final branches = <_GitBranch>[];
    for (final raw in output.split('\n')) {
      final line = raw.trimRight();
      if (line.isEmpty) continue;
      final fields = line.split('\t');
      final name = fields.first.trim();
      if (name.isEmpty) continue;
      branches.add(
        _GitBranch(
          name: name,
          isCurrent: fields.length > 1 && fields[1] == '*',
          upstream: fields.length > 2 ? fields[2].trim() : '',
        ),
      );
    }
    return branches;
  }

  List<_GitChange> _parseChanges(String output) {
    final changes = <_GitChange>[];
    for (final raw in output.split('\n')) {
      final line = raw.trimRight();
      if (line.length < 4) continue;
      changes.add(
        _GitChange(
          code: line.substring(0, 2),
          path: unquoteGitPath(line.substring(3)),
        ),
      );
    }
    return changes;
  }

  List<_GitRemote> _parseRemoteEntries(String output) {
    final order = <String>[];
    final fetchUrls = <String, String>{};
    final pushUrls = <String, String>{};
    final pattern = RegExp(r'^(\S+)\s+(.+?)\s+\((fetch|push)\)\s*$');
    for (final raw in output.split('\n')) {
      final line = raw.trimRight();
      if (line.isEmpty) continue;
      final match = pattern.firstMatch(line);
      if (match == null) continue;
      final name = match.group(1)!;
      final url = match.group(2)!.trim();
      final kind = match.group(3)!;
      if (!fetchUrls.containsKey(name) && !pushUrls.containsKey(name)) {
        order.add(name);
      }
      if (kind == 'fetch') {
        fetchUrls[name] = url;
      } else {
        pushUrls[name] = url;
      }
    }
    return [
      for (final name in order)
        _GitRemote(
          name: name,
          fetchUrl: fetchUrls[name] ?? pushUrls[name] ?? '',
          pushUrl: pushUrls[name],
        ),
    ];
  }

  String _gitError(_GitResult result, String fallback) {
    final stderr = result.stderr.trim();
    if (stderr.isNotEmpty) return stderr;
    final stdout = result.stdout.trim();
    return stdout.isEmpty ? fallback : stdout;
  }

  Future<String?> _saveRemote({
    _GitRemote? original,
    required String name,
    required String url,
    required String pushUrl,
  }) async {
    final root = _root;
    if (root == null) return 'Repositório indisponível.';
    final cleanName = name.trim();
    final cleanUrl = url.trim();
    final cleanPushUrl = pushUrl.trim();
    var currentName = original?.name;

    if (original == null) {
      final result = await _git([
        'remote',
        'add',
        cleanName,
        cleanUrl,
      ], directory: root);
      if (result.exitCode != 0) {
        return _gitError(result, 'Não foi possível adicionar o remoto.');
      }
      currentName = cleanName;
    } else {
      if (original.name != cleanName) {
        final result = await _git([
          'remote',
          'rename',
          original.name,
          cleanName,
        ], directory: root);
        if (result.exitCode != 0) {
          return _gitError(result, 'Não foi possível renomear o remoto.');
        }
        currentName = cleanName;
      }
      if (original.fetchUrl != cleanUrl) {
        final result = await _git([
          'remote',
          'set-url',
          currentName!,
          cleanUrl,
        ], directory: root);
        if (result.exitCode != 0) {
          return _gitError(
            result,
            'Não foi possível atualizar a URL do remoto.',
          );
        }
      }
    }

    final activeName = currentName;
    if (activeName == null) return 'Repositório indisponível.';
    final wantsPush = cleanPushUrl.isNotEmpty && cleanPushUrl != cleanUrl;
    final hadPush =
        original?.pushUrl != null && original!.pushUrl != original.fetchUrl;
    if (wantsPush) {
      final result = await _git([
        'config',
        '--replace-all',
        'remote.$activeName.pushurl',
        cleanPushUrl,
      ], directory: root);
      if (result.exitCode != 0) {
        return _gitError(result, 'Não foi possível salvar a URL de push.');
      }
    } else if (hadPush) {
      await _git([
        'config',
        '--unset-all',
        'remote.$activeName.pushurl',
      ], directory: root);
    }
    return null;
  }

  Future<String?> _deleteRemote(_GitRemote remote) async {
    final root = _root;
    if (root == null) return 'Repositório indisponível.';
    final result = await _git([
      'remote',
      'remove',
      remote.name,
    ], directory: root);
    if (result.exitCode == 0) return null;
    return _gitError(result, 'Não foi possível excluir o remoto.');
  }

  Future<void> _openRemoteDialog([_GitRemote? remote]) async {
    final changed = await showDialog<bool>(
      context: context,
      barrierColor: context.appColors.scrim,
      builder: (_) => _RemoteDialog(
        remote: remote,
        onSave: (name, url, pushUrl) => _saveRemote(
          original: remote,
          name: name,
          url: url,
          pushUrl: pushUrl,
        ),
        onDelete: remote == null ? null : () => _deleteRemote(remote),
      ),
    );
    if (changed == true && mounted) _load();
  }

  Future<void> _showBranch(_GitBranch branch) async {
    final root = _root;
    if (root == null) return;

    final metadata = await _readBranchMetadata(root, branch);
    if (!mounted) return;

    final changed = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Branch',
      barrierColor: context.appColors.scrim,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, _, _) => _BranchDrawer(
        branch: branch,
        metadata: metadata,
        remotes: _remotes,
        initialRemote: _defaultRemote(branch),
        onCheckout: () => _checkoutBranch(branch),
        onCreateBranch: (name, checkout) =>
            _createBranch(name, branch, checkout: checkout),
        onPush: (remote, remoteBranch, args) =>
            _pushBranch(branch, remote, remoteBranch, args),
        onPull: _pullBranch,
        onDelete: (force) => _deleteBranch(branch, force: force),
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
    if (changed == true && mounted) _load();
  }

  String _defaultRemote(_GitBranch branch) {
    final upstream = branch.upstream;
    if (upstream.isNotEmpty) {
      final name = upstream.split('/').first;
      if (_remotes.contains(name)) return name;
    }
    return _remotes.isEmpty ? '' : _remotes.first;
  }

  Future<String?> _pushBranch(
    _GitBranch branch,
    String remote,
    String remoteBranch,
    List<String> args,
  ) async {
    final root = _root;
    if (root == null) return 'Repositório indisponível.';
    final result = await _git(
      ['push', ...args, remote, '${branch.name}:$remoteBranch'],
      directory: root,
      timeout: const Duration(minutes: 2),
    );
    if (result.exitCode == 0) return null;
    final message = result.stderr.trim().isNotEmpty
        ? result.stderr.trim()
        : result.stdout.trim();
    return message.isEmpty ? 'Não foi possível empurrar a branch.' : message;
  }

  Future<String?> _pullBranch(
    String remote,
    String remoteBranch,
    List<String> args,
  ) async {
    final root = _root;
    if (root == null) return 'Repositório indisponível.';
    final result = await _git(
      ['pull', ...args, remote, remoteBranch],
      directory: root,
      timeout: const Duration(minutes: 2),
    );
    if (result.exitCode == 0) return null;
    final message = result.stderr.trim().isNotEmpty
        ? result.stderr.trim()
        : result.stdout.trim();
    return message.isEmpty ? 'Não foi possível puxar a branch.' : message;
  }

  Future<String?> _createBranch(
    String name,
    _GitBranch base, {
    bool checkout = false,
  }) async {
    final root = _root;
    if (root == null) return 'Repositório indisponível.';
    final result = await _git(
      checkout
          ? ['checkout', '-b', name, base.name]
          : ['branch', name, base.name],
      directory: root,
    );
    if (result.exitCode == 0) return null;
    final message = result.stderr.trim().isNotEmpty
        ? result.stderr.trim()
        : result.stdout.trim();
    return message.isEmpty
        ? (checkout
              ? 'Não foi possível criar e fazer checkout da branch.'
              : 'Não foi possível criar a branch.')
        : message;
  }

  Future<String?> _checkoutBranch(_GitBranch branch) async {
    final root = _root;
    if (root == null) return 'Repositório indisponível.';
    final result = await _git(['checkout', branch.name], directory: root);
    if (result.exitCode == 0) return null;
    final message = result.stderr.trim().isNotEmpty
        ? result.stderr.trim()
        : result.stdout.trim();
    return message.isEmpty
        ? 'Não foi possível fazer checkout da branch.'
        : message;
  }

  Future<String?> _deleteBranch(_GitBranch branch, {bool force = false}) async {
    final root = _root;
    if (root == null) return 'Repositório indisponível.';
    final result = await _git([
      'branch',
      force ? '-D' : '-d',
      branch.name,
    ], directory: root);
    if (result.exitCode == 0) return null;
    final message = result.stderr.trim().isNotEmpty
        ? result.stderr.trim()
        : result.stdout.trim();
    return message.isEmpty ? 'Não foi possível excluir a branch.' : message;
  }

  Future<void> _toggleStage(_GitChange change) async {
    final root = _root;
    if (root == null || _staging.contains(change.path)) return;

    setState(() => _staging.add(change.path));
    try {
      var result = change.isStaged
          ? await _git([
              'restore',
              '--staged',
              '--',
              change.path,
            ], directory: root)
          : await _git(['add', '--', change.path], directory: root);

      if (change.isStaged && result.exitCode != 0) {
        // Older Git versions do not have `git restore`.
        result = await _git([
          'reset',
          '-q',
          'HEAD',
          '--',
          change.path,
        ], directory: root);
      }

      if (!mounted) return;
      if (result.exitCode != 0) {
        final message = result.stderr.trim().isNotEmpty
            ? result.stderr.trim()
            : result.stdout.trim();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              message.isEmpty ? 'Não foi possível alterar o stage.' : message,
            ),
          ),
        );
      } else {
        await _reloadStatus();
      }
    } finally {
      if (mounted) setState(() => _staging.remove(change.path));
    }
  }

  Future<void> _reloadStatus() async {
    final root = _root;
    if (root == null) return;
    final id = ++_statusRequestId;
    final result = await _git([
      'status',
      '--porcelain=v1',
      '--untracked-files=all',
    ], directory: root);
    if (!mounted || id != _statusRequestId || result.exitCode != 0) return;
    setState(() => _changes = _stabilizeChanges(_parseChanges(result.stdout)));
  }

  /// Keeps each path in the position it had when first seen, so staging or
  /// unstaging never reshuffles the list.
  List<_GitChange> _stabilizeChanges(List<_GitChange> parsed) {
    for (final change in parsed) {
      _changeOrder.putIfAbsent(change.path, () => _nextChangeOrder++);
    }
    final sorted = [...parsed];
    sorted.sort(
      (a, b) =>
          (_changeOrder[a.path] ?? 0).compareTo(_changeOrder[b.path] ?? 0),
    );
    return sorted;
  }

  Future<void> _stageAllChanges() => _bulkStage(unstage: false);

  Future<void> _unstageAllChanges() => _bulkStage(unstage: true);

  Future<void> _bulkStage({required bool unstage}) async {
    final root = _root;
    if (root == null || _stagingAll || _changes.isEmpty) return;

    setState(() => _stagingAll = true);
    try {
      var result = unstage
          ? await _git(['restore', '--staged', '.'], directory: root)
          : await _git(['add', '-A'], directory: root);
      if (unstage && result.exitCode != 0) {
        result = await _git([
          'reset',
          '-q',
          'HEAD',
          '--',
          '.',
        ], directory: root);
      }

      if (!mounted) return;
      if (result.exitCode != 0) {
        final message = result.stderr.trim().isNotEmpty
            ? result.stderr.trim()
            : result.stdout.trim();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              message.isEmpty ? 'Não foi possível alterar o stage.' : message,
            ),
          ),
        );
      } else {
        await _reloadStatus();
      }
    } finally {
      if (mounted) setState(() => _stagingAll = false);
    }
  }

  Future<String?> _commit(String message) async {
    final root = _root;
    if (root == null) return 'Repositório indisponível.';
    final result = await _git(['commit', '-m', message], directory: root);
    if (result.exitCode == 0) return null;
    final text = result.stderr.trim().isNotEmpty
        ? result.stderr.trim()
        : result.stdout.trim();
    return text.isEmpty ? 'Não foi possível criar o commit.' : text;
  }

  Future<void> _openCommit() async {
    if (_stagingAll || _staging.isNotEmpty) return;
    final committed = await showDialog<bool>(
      context: context,
      barrierColor: context.appColors.scrim,
      builder: (_) => _GitCommitDialog(onCommit: _commit),
    );
    if (committed == true && mounted) _load();
  }

  Future<_BranchMetadata?> _readBranchMetadata(
    String root,
    _GitBranch branch,
  ) async {
    try {
      final showResult = await _git([
        'show',
        '-s',
        '--format=%H%x09%an%x09%ad%x09%s',
        '--date=iso-strict',
        branch.name,
      ], directory: root);
      if (showResult.exitCode != 0) return null;
      final fields = showResult.stdout.trim().split('\t');
      if (fields.length < 4) return null;

      var ahead = 0;
      var behind = 0;
      if (branch.upstream.isNotEmpty) {
        final countResult = await _git([
          'rev-list',
          '--left-right',
          '--count',
          '${branch.upstream}...${branch.name}',
        ], directory: root);
        if (countResult.exitCode == 0) {
          final values = countResult.stdout.trim().split(RegExp(r'\s+'));
          if (values.length >= 2) {
            behind = int.tryParse(values[0]) ?? 0;
            ahead = int.tryParse(values[1]) ?? 0;
          }
        }
      }

      return _BranchMetadata(
        hash: fields[0],
        author: fields[1],
        date: fields[2],
        subject: fields[3],
        ahead: ahead,
        behind: behind,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final header = Material(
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
            const SvgIcon('assets/icons/git-scm.svg', size: IconSize.base),
            const SizedBox(width: Space.gap),
            Text(
              'GitGUI',
              style: TextStyle(
                fontSize: Type.base,
                fontWeight: FontWeight.w600,
                color: context.appColors.text,
              ),
            ),
            const Spacer(),
            _GitIconButton(
              icon: Icons.close_rounded,
              tooltip: 'Fechar',
              onTap: widget.onClose,
            ),
          ],
        ),
      ),
    );

    if (_loading) {
      return Material(
        color: context.appColors.surface,
        elevation: 24,
        shadowColor: Colors.black,
        child: Column(
          children: [
            header,
            const Expanded(
              child: Center(
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (_message != null) {
      return Material(
        color: context.appColors.surface,
        elevation: 24,
        shadowColor: Colors.black,
        child: Column(
          children: [
            header,
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(Space.pad),
                  child: Text(
                    _message!,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: Type.base,
                      height: 1.5,
                      color: context.appColors.muted,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Material(
      color: context.appColors.surface,
      elevation: 24,
      shadowColor: Colors.black,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          Material(
            color: context.appColors.bg,
            child: TabBar(
              controller: _tabController,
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
              tabs: const [
                Tab(text: 'Branches'),
                Tab(text: 'Stage'),
                Tab(text: 'Remotos'),
              ],
            ),
          ),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [_branchesView(), _stageView(), _remotesView()],
            ),
          ),
        ],
      ),
    );
  }

  String? get _currentBranchName {
    for (final branch in _branches) {
      if (branch.isCurrent) return branch.name;
    }
    return null;
  }

  Future<void> _openDownloadDialog() async {
    final changed = await showDialog<bool>(
      context: context,
      barrierColor: context.appColors.scrim,
      builder: (_) => _DownloadBranchDialog(
        remotes: _remotes,
        localBranches: {for (final branch in _branches) branch.name},
        currentBranch: _currentBranchName,
        onConfirm: (remote, branch, recreate, checkout) => _downloadBranch(
          remote: remote,
          branch: branch,
          recreate: recreate,
          checkout: checkout,
        ),
      ),
    );
    if (changed == true && mounted) await _load();
  }

  Future<String?> _downloadBranch({
    required String remote,
    required String branch,
    required bool recreate,
    required bool checkout,
  }) async {
    final root = _root;
    if (root == null) return 'Repositório indisponível.';

    final remoteRef = 'refs/remotes/$remote/$branch';
    final fetch = await _git(
      ['fetch', remote, '+refs/heads/$branch:$remoteRef'],
      directory: root,
      timeout: const Duration(minutes: 2),
    );
    if (fetch.exitCode != 0) {
      return _gitError(fetch, 'Não foi possível baixar a branch remota.');
    }

    final verify = await _git([
      'rev-parse',
      '--verify',
      '--quiet',
      remoteRef,
    ], directory: root);
    if (verify.exitCode != 0) {
      return 'A branch "$branch" não existe no remoto "$remote".';
    }

    final localRef = await _git([
      'show-ref',
      '--verify',
      '--quiet',
      'refs/heads/$branch',
    ], directory: root);
    final localExists = localRef.exitCode == 0;

    var wasCurrent = false;
    String? previousCommit;
    if (recreate && localExists) {
      final head = await _git([
        'rev-parse',
        '--abbrev-ref',
        'HEAD',
      ], directory: root);
      final current = head.exitCode == 0 ? head.stdout.trim() : '';
      wasCurrent = current == branch;
      final rev = await _git([
        'rev-parse',
        'refs/heads/$branch',
      ], directory: root);
      if (rev.exitCode == 0) previousCommit = rev.stdout.trim();
      if (wasCurrent) {
        final detached = await _git([
          'checkout',
          '--detach',
          remoteRef,
        ], directory: root);
        if (detached.exitCode != 0) {
          return _gitError(
            detached,
            'Não foi possível preparar a recriação da branch atual.',
          );
        }
      }
      final deleted = await _git(['branch', '-D', branch], directory: root);
      if (deleted.exitCode != 0) {
        if (wasCurrent) {
          await _git(['checkout', branch], directory: root);
        }
        return _gitError(
          deleted,
          'Não foi possível excluir a branch local "$branch".',
        );
      }
    }

    if (recreate || !localExists) {
      final created = await _git([
        'branch',
        '--track',
        branch,
        remoteRef,
      ], directory: root);
      if (created.exitCode != 0) {
        if (previousCommit != null && previousCommit.isNotEmpty) {
          await _git(['branch', branch, previousCommit], directory: root);
          if (wasCurrent) {
            await _git(['checkout', branch], directory: root);
          }
        }
        return _gitError(
          created,
          'Não foi possível criar a branch local "$branch".',
        );
      }
    }

    if (checkout || wasCurrent) {
      final result = await _git(['checkout', branch], directory: root);
      if (result.exitCode != 0) {
        return _gitError(
          result,
          'Não foi possível fazer checkout da branch "$branch".',
        );
      }
    }
    return null;
  }

  Widget _branchesView() {
    final content = _branches.isEmpty
        ? Center(
            child: Text(
              'Nenhuma branch',
              style: TextStyle(
                fontSize: Type.base,
                color: context.appColors.muted,
              ),
            ),
          )
        : ListView.separated(
            padding: const EdgeInsets.symmetric(vertical: Space.gap),
            itemCount: _branches.length,
            separatorBuilder: (_, _) =>
                Divider(height: 1, thickness: 1, color: context.appColors.line),
            itemBuilder: (context, index) {
              final branch = _branches[index];
              return _GitBranchRow(
                branch: branch,
                onTap: () => _showBranch(branch),
              );
            },
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: content),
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
                  child: _GitDialogButton(
                    label: 'BAIXAR',
                    onTap: _openDownloadDialog,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _remotesView() {
    final list = _remoteEntries.isEmpty
        ? Center(
            child: Text(
              'Nenhum remoto',
              style: TextStyle(
                fontSize: Type.base,
                color: context.appColors.muted,
              ),
            ),
          )
        : ListView.separated(
            padding: const EdgeInsets.symmetric(vertical: Space.gap),
            itemCount: _remoteEntries.length,
            separatorBuilder: (_, _) =>
                Divider(height: 1, thickness: 1, color: context.appColors.line),
            itemBuilder: (context, index) {
              final remote = _remoteEntries[index];
              return _GitRemoteEntryRow(
                remote: remote,
                onTap: () => _openRemoteDialog(remote),
              );
            },
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _remotesHeader(),
        Expanded(child: list),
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
                  child: _GitDialogButton(
                    label: 'ADICIONAR',
                    onTap: () => _openRemoteDialog(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _remotesHeader() {
    final style = TextStyle(
      fontSize: Type.base,
      fontWeight: FontWeight.w600,
      color: context.appColors.muted,
    );
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: Space.gap,
        vertical: Space.gap,
      ),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.appColors.line)),
      ),
      child: Row(
        children: [
          const SizedBox(width: IconSize.base),
          const SizedBox(width: Space.gap),
          SizedBox(
            width: _gitRemoteNameColumn,
            child: Text(
              'Nome',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
          const SizedBox(width: Space.gap),
          Expanded(
            child: Text(
              'URL',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
        ],
      ),
    );
  }

  Widget _stageView() {
    final hasStaged = _changes.any((change) => change.isStaged);
    final hasUnstaged = _changes.any((change) => !change.isStaged);
    final busy = _stagingAll || _staging.isNotEmpty;

    final Widget body = _changes.isEmpty
        ? Center(
            child: Text(
              'Nenhuma alteração',
              style: TextStyle(
                fontSize: Type.base,
                color: context.appColors.muted,
              ),
            ),
          )
        : ListView.separated(
            padding: const EdgeInsets.symmetric(vertical: Space.gap),
            itemCount: _changes.length,
            separatorBuilder: (_, _) =>
                Divider(height: 1, thickness: 1, color: context.appColors.line),
            itemBuilder: (context, index) {
              final change = _changes[index];
              final busyRow = _staging.contains(change.path);
              return _GitChangeRow(
                change: change,
                staged: change.isStaged,
                busy: busyRow,
                onTap: busyRow ? null : () => _toggleStage(change),
              );
            },
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: body),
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
                  child: _GitDialogButton(
                    label: 'COMMIT',
                    onTap: hasStaged && !busy ? _openCommit : null,
                  ),
                ),
                const SizedBox(width: Space.gap),
                Expanded(
                  child: _GitDialogButton(
                    label: 'STAGE',
                    onTap: hasUnstaged && !busy ? _stageAllChanges : null,
                  ),
                ),
                const SizedBox(width: Space.gap),
                Expanded(
                  child: _GitDialogButton(
                    label: 'UNSTAGE',
                    onTap: hasStaged && !busy ? _unstageAllChanges : null,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _GitBranch {
  const _GitBranch({
    required this.name,
    required this.isCurrent,
    required this.upstream,
  });

  final String name;
  final bool isCurrent;
  final String upstream;
}

class _GitRemote {
  const _GitRemote({required this.name, required this.fetchUrl, this.pushUrl});

  final String name;
  final String fetchUrl;
  final String? pushUrl;
}

class _GitChange {
  const _GitChange({required this.code, required this.path});

  final String code;
  final String path;

  /// True when the index column has a change (the file is in the stage).
  bool get isStaged {
    if (code.length < 2) return false;
    final index = code[0];
    return index != ' ' && index != '?' && index != '!';
  }
}

class _GitResult {
  const _GitResult(this.exitCode, this.stdout, this.stderr);

  final int exitCode;
  final String stdout;
  final String stderr;
}

/// Single-quotes [value] for a POSIX shell, escaping embedded quotes.
String _shellQuote(String value) => "'${value.replaceAll("'", "'\\''")}'";

/// Decodes the C-style quoting Git uses for paths in `status --porcelain`.
@visibleForTesting
String unquoteGitPath(String raw) {
  if (raw.length < 2 || !raw.startsWith('"') || !raw.endsWith('"')) {
    return raw;
  }

  final bytes = <int>[];
  final inner = raw.substring(1, raw.length - 1);
  var i = 0;
  while (i < inner.length) {
    final unit = inner.codeUnitAt(i);
    if (unit != 0x5c) {
      bytes.addAll(utf8.encode(inner[i]));
      i++;
      continue;
    }

    i++;
    if (i >= inner.length) break;
    final escape = inner[i];
    i++;
    switch (escape) {
      case 'a':
        bytes.add(0x07);
        break;
      case 'b':
        bytes.add(0x08);
        break;
      case 'f':
        bytes.add(0x0c);
        break;
      case 'n':
        bytes.add(0x0a);
        break;
      case 'r':
        bytes.add(0x0d);
        break;
      case 't':
        bytes.add(0x09);
        break;
      case 'v':
        bytes.add(0x0b);
        break;
      case '\\':
        bytes.add(0x5c);
        break;
      case '"':
        bytes.add(0x22);
        break;
      default:
        final code = escape.codeUnitAt(0);
        if (code >= 0x30 && code <= 0x37) {
          var value = code - 0x30;
          var count = 1;
          while (count < 3 && i < inner.length) {
            final next = inner.codeUnitAt(i);
            if (next < 0x30 || next > 0x37) break;
            value = value * 8 + (next - 0x30);
            i++;
            count++;
          }
          bytes.add(value & 0xff);
        } else {
          bytes.addAll(utf8.encode(escape));
        }
    }
  }
  return utf8.decode(bytes, allowMalformed: true);
}

class _BranchMetadata {
  const _BranchMetadata({
    required this.hash,
    required this.author,
    required this.date,
    required this.subject,
    required this.ahead,
    required this.behind,
  });

  final String hash;
  final String author;
  final String date;
  final String subject;
  final int ahead;
  final int behind;
}

class _GitBranchRow extends StatelessWidget {
  const _GitBranchRow({required this.branch, required this.onTap});

  final _GitBranch branch;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      mouseCursor: SystemMouseCursors.click,
      hoverColor: context.appColors.hover,
      child: SizedBox(
        height: IconSize.base + Space.gap * 2,
        child: Padding(
          padding: const EdgeInsets.only(left: Space.gap),
          child: Row(
            children: [
              Icon(
                Icons.account_tree_outlined,
                size: IconSize.base,
                color: branch.isCurrent
                    ? context.appColors.accent
                    : context.appColors.muted,
              ),
              const SizedBox(width: Space.gap),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        branch.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: Type.base,
                          height: 1.2,
                          fontFamily: Palette.mono,
                          fontWeight: branch.isCurrent
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: branch.isCurrent
                              ? context.appColors.text
                              : context.appColors.text.withValues(alpha: 0.85),
                        ),
                      ),
                    ),
                    if (branch.upstream.isNotEmpty) ...[
                      const SizedBox(width: Space.gap),
                      Flexible(
                        child: Text(
                          branch.upstream,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: Type.base,
                            fontFamily: Palette.mono,
                            color: context.appColors.muted,
                          ),
                        ),
                      ),
                    ],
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

class _GitChangeRow extends StatelessWidget {
  const _GitChangeRow({
    required this.change,
    required this.staged,
    required this.busy,
    required this.onTap,
  });

  final _GitChange change;
  final bool staged;
  final bool busy;
  final VoidCallback? onTap;

  Color _color(BuildContext context) {
    final code = change.code.trim();
    final light = Theme.of(context).brightness == Brightness.light;
    if (code == '??') return context.appColors.muted;
    if (code.contains('D')) return context.appColors.danger;
    if (code.contains('A')) {
      return light ? const Color(0xFF1A7F37) : const Color(0xFF98C379);
    }
    if (code.contains('R')) {
      return light ? const Color(0xFF8250DF) : const Color(0xFFC678DD);
    }
    if (code.contains('M')) {
      return light ? const Color(0xFF9A6700) : const Color(0xFFE5C07B);
    }
    return context.appColors.accent;
  }

  @override
  Widget build(BuildContext context) {
    final color = _color(context);
    return Tooltip(
      message: staged ? 'Remover do stage' : 'Adicionar ao stage',
      waitDuration: const Duration(milliseconds: 500),
      child: InkWell(
        onTap: onTap,
        mouseCursor: SystemMouseCursors.click,
        hoverColor: context.appColors.hover,
        child: Opacity(
          opacity: staged ? 1 : 0.5,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.gap,
              vertical: Space.gap,
            ),
            child: Row(
              children: [
                Container(
                  width: 34,
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(Corner.radius),
                  ),
                  child: Text(
                    change.code.trim().isEmpty ? '?' : change.code,
                    style: TextStyle(
                      fontSize: Type.base,
                      fontFamily: Palette.mono,
                      fontWeight: FontWeight.w600,
                      color: color,
                    ),
                  ),
                ),
                const SizedBox(width: Space.gap),
                Expanded(
                  child: Text(
                    change.path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: Type.base,
                      fontFamily: Palette.mono,
                      color: context.appColors.text,
                    ),
                  ),
                ),
                if (busy) ...[
                  const SizedBox(width: Space.gap),
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BranchDrawer extends StatefulWidget {
  const _BranchDrawer({
    required this.branch,
    required this.metadata,
    required this.remotes,
    required this.initialRemote,
    required this.onCheckout,
    required this.onCreateBranch,
    required this.onPush,
    required this.onPull,
    required this.onDelete,
  });

  final _GitBranch branch;
  final _BranchMetadata? metadata;
  final List<String> remotes;
  final String initialRemote;
  final Future<String?> Function() onCheckout;
  final Future<String?> Function(String name, bool checkout) onCreateBranch;
  final Future<String?> Function(
    String remote,
    String branch,
    List<String> args,
  )
  onPush;
  final Future<String?> Function(
    String remote,
    String branch,
    List<String> args,
  )
  onPull;
  final Future<String?> Function(bool force) onDelete;

  @override
  State<_BranchDrawer> createState() => _BranchDrawerState();
}

class _BranchDrawerState extends State<_BranchDrawer> {
  bool _checkingOut = false;
  bool _deleting = false;
  String? _error;

  bool get _busy => _checkingOut || _deleting;

  Future<void> _newBranch() async {
    if (_busy) return;
    final created = await showDialog<bool>(
      context: context,
      barrierColor: context.appColors.scrim,
      builder: (_) => _NewBranchDialog(
        base: widget.branch.name,
        onCreate: widget.onCreateBranch,
      ),
    );
    if (created == true && mounted) Navigator.of(context).pop(true);
  }

  Future<void> _push() async {
    if (_busy) return;
    final done = await showDialog<bool>(
      context: context,
      barrierColor: context.appColors.scrim,
      builder: (_) => _SyncBranchDialog(
        title: 'Empurrar',
        confirmLabel: 'EMPURRAR',
        localBranch: widget.branch.name,
        initialRemote: widget.initialRemote,
        remotes: widget.remotes,
        arguments: _pushArguments,
        onConfirm: widget.onPush,
      ),
    );
    if (done == true && mounted) Navigator.of(context).pop(true);
  }

  Future<void> _pull() async {
    if (_busy) return;
    final done = await showDialog<bool>(
      context: context,
      barrierColor: context.appColors.scrim,
      builder: (_) => _SyncBranchDialog(
        title: 'Puxar',
        confirmLabel: 'PUXAR',
        localBranch: widget.branch.name,
        initialRemote: widget.initialRemote,
        remotes: widget.remotes,
        arguments: _pullArguments,
        note: widget.branch.isCurrent
            ? null
            : 'A branch remota será mesclada na branch atual.',
        onConfirm: widget.onPull,
      ),
    );
    if (done == true && mounted) Navigator.of(context).pop(true);
  }

  Future<void> _checkout() async {
    if (widget.branch.isCurrent || _busy) return;

    setState(() {
      _checkingOut = true;
      _error = null;
    });

    try {
      final error = await widget.onCheckout();
      if (!mounted) return;
      if (error != null) {
        setState(() {
          _checkingOut = false;
          _error = error;
        });
        return;
      }
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _checkingOut = false;
        _error = 'Não foi possível fazer checkout da branch.';
      });
    }
  }

  Future<void> _delete() async {
    if (widget.branch.isCurrent || _busy) return;

    final force = await showDialog<bool>(
      context: context,
      barrierColor: context.appColors.scrim,
      builder: (_) => _ConfirmDeleteBranchDialog(branch: widget.branch.name),
    );
    if (force == null || !mounted) return;

    setState(() {
      _deleting = true;
      _error = null;
    });

    try {
      final error = await widget.onDelete(force);
      if (!mounted) return;
      if (error != null) {
        setState(() {
          _deleting = false;
          _error = error;
        });
        return;
      }
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _deleting = false;
        _error = 'Não foi possível excluir a branch.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final metadata = widget.metadata;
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
                              Icons.account_tree_rounded,
                              size: IconSize.base,
                              color: context.appColors.muted,
                            ),
                            const SizedBox(width: Space.gap),
                            Text(
                              'Branch',
                              style: TextStyle(
                                fontSize: Type.base,
                                fontWeight: FontWeight.w600,
                                color: context.appColors.text,
                              ),
                            ),
                            const Spacer(),
                            _GitIconButton(
                              icon: Icons.close_rounded,
                              tooltip: 'Fechar',
                              onTap: () => Navigator.of(context).pop(),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Material(
                      color: context.appColors.panel,
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(
                          Space.pad,
                          Space.gap,
                          Space.pad,
                          Space.gap,
                        ),
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(color: context.appColors.line),
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: _GitIconDialogButton(
                                icon: Icons.add_rounded,
                                tooltip: 'Criar branch',
                                onTap: _busy ? null : _newBranch,
                              ),
                            ),
                            const SizedBox(width: Space.gap),
                            Expanded(
                              child: _GitIconDialogButton(
                                icon: Icons.check_circle_outline_rounded,
                                tooltip: 'Checkout',
                                busy: _checkingOut,
                                onTap: widget.branch.isCurrent || _busy
                                    ? null
                                    : _checkout,
                              ),
                            ),
                            const SizedBox(width: Space.gap),
                            Expanded(
                              child: _GitIconDialogButton(
                                icon: Icons.arrow_upward_rounded,
                                tooltip: 'Empurrar (push)',
                                onTap: _busy ? null : _push,
                              ),
                            ),
                            const SizedBox(width: Space.gap),
                            Expanded(
                              child: _GitIconDialogButton(
                                icon: Icons.arrow_downward_rounded,
                                tooltip: 'Puxar (pull)',
                                onTap: _busy ? null : _pull,
                              ),
                            ),
                            const SizedBox(width: Space.gap),
                            Expanded(
                              child: _GitIconDialogButton(
                                icon: Icons.delete_outline_rounded,
                                tooltip: 'Excluir branch',
                                busy: _deleting,
                                onTap: widget.branch.isCurrent || _busy
                                    ? null
                                    : _delete,
                              ),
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
                            _GitMetadataTable(
                              rows: [
                                ('Branch', widget.branch.name),
                                (
                                  'Atual',
                                  widget.branch.isCurrent ? 'Sim' : 'Não',
                                ),
                                (
                                  'Upstream',
                                  widget.branch.upstream.isEmpty
                                      ? '—'
                                      : widget.branch.upstream,
                                ),
                                if (metadata != null) ...[
                                  ('Commit', metadata.hash),
                                  ('Autor', metadata.author),
                                  ('Data', _formatGitDate(metadata.date)),
                                  ('Assunto', metadata.subject),
                                  if (widget.branch.upstream.isNotEmpty) ...[
                                    ('Ahead', '${metadata.ahead} à frente'),
                                    ('Behind', '${metadata.behind} atrás'),
                                  ],
                                ],
                              ],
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

class _NewBranchDialog extends StatefulWidget {
  const _NewBranchDialog({required this.base, required this.onCreate});

  final String base;
  final Future<String?> Function(String name, bool checkout) onCreate;

  @override
  State<_NewBranchDialog> createState() => _NewBranchDialogState();
}

class _NewBranchDialogState extends State<_NewBranchDialog> {
  final TextEditingController _name = TextEditingController();
  bool _checkout = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (_saving) return;
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Informe um nome.');
      return;
    }
    if (name.startsWith('-')) {
      setState(() => _error = 'O nome não pode começar com "-".');
      return;
    }
    if (name.contains(RegExp(r'\s'))) {
      setState(() => _error = 'O nome não pode conter espaços.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final message = await widget.onCreate(name, _checkout);
      if (!mounted) return;
      if (message != null) {
        setState(() {
          _saving = false;
          _error = message;
        });
        return;
      }
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Não foi possível criar a branch.';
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
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: context.appColors.bg,
              padding: const EdgeInsets.all(Space.pad),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Nova Branch',
                    style: TextStyle(
                      fontSize: Type.base,
                      fontWeight: FontWeight.w600,
                      color: context.appColors.text,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'A partir de ${widget.base}',
                    style: TextStyle(
                      fontSize: Type.base,
                      fontFamily: Palette.mono,
                      color: context.appColors.muted,
                    ),
                  ),
                ],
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
                    'Nome',
                    style: TextStyle(
                      fontSize: Type.base,
                      fontWeight: FontWeight.w600,
                      color: context.appColors.muted,
                    ),
                  ),
                  const SizedBox(height: Space.gap),
                  TextField(
                    controller: _name,
                    autofocus: true,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _create(),
                    style: TextStyle(
                      fontSize: Type.base,
                      fontFamily: Palette.mono,
                      color: context.appColors.text,
                    ),
                    decoration: _input('nome-da-branch'),
                  ),
                  const SizedBox(height: Space.pad),
                  _GitCheckboxRow(
                    label: 'Executar checkout',
                    value: _checkout,
                    onChanged: _saving
                        ? null
                        : (value) => setState(() => _checkout = value),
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
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            Container(
              color: context.appColors.panel,
              padding: const EdgeInsets.all(Space.pad),
              child: Row(
                children: [
                  Expanded(
                    child: _GitDialogButton(
                      label: 'CANCELAR',
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: Space.gap),
                  Expanded(
                    child: _GitDialogButton(
                      label: _saving ? 'CRIANDO' : 'CRIAR',
                      onTap: _saving ? null : _create,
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

class _ConfirmDeleteBranchDialog extends StatefulWidget {
  const _ConfirmDeleteBranchDialog({required this.branch});

  final String branch;

  @override
  State<_ConfirmDeleteBranchDialog> createState() =>
      _ConfirmDeleteBranchDialogState();
}

class _ConfirmDeleteBranchDialogState
    extends State<_ConfirmDeleteBranchDialog> {
  bool _force = false;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.all(Space.gap),
      backgroundColor: context.appColors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 16,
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
                'Excluir Branch',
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
                    'Remover a branch "${widget.branch}"? Ela só será removida '
                    'se já estiver mesclada.',
                    style: TextStyle(
                      fontSize: Type.base,
                      height: 1.5,
                      color: context.appColors.text,
                    ),
                  ),
                  const SizedBox(height: Space.pad),
                  _GitCheckboxRow(
                    label: 'Forçar exclusão',
                    value: _force,
                    onChanged: (value) => setState(() => _force = value),
                  ),
                  if (_force) ...[
                    const SizedBox(height: Space.gap),
                    Text(
                      'A branch será apagada mesmo com commits não mesclados.',
                      style: TextStyle(
                        fontSize: Type.base - 2,
                        height: 1.4,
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
                    child: _GitDialogButton(
                      label: 'CANCELAR',
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: Space.gap),
                  Expanded(
                    child: _GitDialogButton(
                      label: 'EXCLUIR',
                      onTap: () => Navigator.of(context).pop(_force),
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

class _SyncBranchDialog extends StatefulWidget {
  const _SyncBranchDialog({
    required this.title,
    required this.confirmLabel,
    required this.localBranch,
    required this.initialRemote,
    required this.remotes,
    required this.onConfirm,
    this.arguments = const [],
    this.note,
  });

  final String title;
  final String confirmLabel;
  final String localBranch;
  final String initialRemote;
  final List<String> remotes;
  final List<_SyncArgument> arguments;
  final Future<String?> Function(
    String remote,
    String branch,
    List<String> args,
  )
  onConfirm;
  final String? note;

  @override
  State<_SyncBranchDialog> createState() => _SyncBranchDialogState();
}

class _SyncArgument {
  const _SyncArgument(this.label, this.argument, {this.group});

  final String label;
  final String argument;

  /// Arguments sharing the same non-null group are mutually exclusive.
  final String? group;
}

const List<_SyncArgument> _pushArguments = [
  _SyncArgument('Definir upstream', '--set-upstream'),
  _SyncArgument('Forçar com lease', '--force-with-lease'),
];

const List<_SyncArgument> _pullArguments = [
  _SyncArgument('Rebase', '--rebase', group: 'strategy'),
  _SyncArgument('Sem rebase (merge)', '--no-rebase', group: 'strategy'),
  _SyncArgument('Somente fast-forward', '--ff-only', group: 'strategy'),
];

class _SyncBranchDialogState extends State<_SyncBranchDialog> {
  late String _remote = _initialRemote();
  late final TextEditingController _branch = TextEditingController(
    text: widget.localBranch,
  );
  final Set<String> _selectedArguments = {};
  bool _saving = false;
  String? _error;

  String _initialRemote() {
    if (widget.remotes.contains(widget.initialRemote)) {
      return widget.initialRemote;
    }
    return widget.remotes.isEmpty ? '' : widget.remotes.first;
  }

  void _toggleArgument(_SyncArgument argument) {
    setState(() {
      if (_selectedArguments.remove(argument.argument)) return;
      final group = argument.group;
      if (group != null) {
        for (final current in widget.arguments) {
          if (current.group == group) {
            _selectedArguments.remove(current.argument);
          }
        }
      }
      _selectedArguments.add(argument.argument);
    });
  }

  @override
  void dispose() {
    _branch.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_saving) return;
    if (_remote.isEmpty) {
      setState(() => _error = 'Selecione um remoto.');
      return;
    }
    final branch = _branch.text.trim();
    if (branch.isEmpty) {
      setState(() => _error = 'Informe o nome da branch remota.');
      return;
    }
    if (branch.startsWith('-')) {
      setState(() => _error = 'O nome não pode começar com "-".');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final args = [
        for (final argument in widget.arguments)
          if (_selectedArguments.contains(argument.argument)) argument.argument,
      ];
      final error = await widget.onConfirm(_remote, branch, args);
      if (!mounted) return;
      if (error != null) {
        setState(() {
          _saving = false;
          _error = error;
        });
        return;
      }
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Não foi possível concluir a operação.';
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

  Widget _remoteList() {
    if (widget.remotes.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(Space.pad),
        decoration: BoxDecoration(
          color: context.appColors.panel,
          borderRadius: BorderRadius.circular(Corner.radius),
          border: Border.all(color: context.appColors.line),
        ),
        child: Text(
          'Nenhum remoto configurado.',
          style: TextStyle(fontSize: Type.base, color: context.appColors.muted),
        ),
      );
    }

    return Container(
      constraints: const BoxConstraints(maxHeight: 220),
      decoration: BoxDecoration(
        color: context.appColors.panel,
        borderRadius: BorderRadius.circular(Corner.radius),
        border: Border.all(color: context.appColors.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        child: Column(
          children: [
            for (var i = 0; i < widget.remotes.length; i++) ...[
              _GitRemoteRow(
                name: widget.remotes[i],
                selected: _remote == widget.remotes[i],
                onTap: () => setState(() => _remote = widget.remotes[i]),
              ),
              if (i < widget.remotes.length - 1)
                Divider(height: 1, thickness: 1, color: context.appColors.line),
            ],
          ],
        ),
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
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 720),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: context.appColors.bg,
              padding: const EdgeInsets.all(Space.pad),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.title,
                    style: TextStyle(
                      fontSize: Type.base,
                      fontWeight: FontWeight.w600,
                      color: context.appColors.text,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Branch local: ${widget.localBranch}',
                    style: TextStyle(
                      fontSize: Type.base,
                      fontFamily: Palette.mono,
                      color: context.appColors.muted,
                    ),
                  ),
                ],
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
                      'Remoto',
                      style: TextStyle(
                        fontSize: Type.base,
                        fontWeight: FontWeight.w600,
                        color: context.appColors.muted,
                      ),
                    ),
                    const SizedBox(height: Space.gap),
                    _remoteList(),
                    const SizedBox(height: Space.pad),
                    Text(
                      'Branch',
                      style: TextStyle(
                        fontSize: Type.base,
                        fontWeight: FontWeight.w600,
                        color: context.appColors.muted,
                      ),
                    ),
                    const SizedBox(height: Space.gap),
                    TextField(
                      controller: _branch,
                      autofocus: true,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _confirm(),
                      style: TextStyle(
                        fontSize: Type.base,
                        fontFamily: Palette.mono,
                        color: context.appColors.text,
                      ),
                      decoration: _input('nome-da-branch-remota'),
                    ),
                    if (widget.arguments.isNotEmpty) ...[
                      const SizedBox(height: Space.pad),
                      Text(
                        'Argumentos',
                        style: TextStyle(
                          fontSize: Type.base,
                          fontWeight: FontWeight.w600,
                          color: context.appColors.muted,
                        ),
                      ),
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
                            for (
                              var i = 0;
                              i < widget.arguments.length;
                              i++
                            ) ...[
                              _GitArgumentRow(
                                label: widget.arguments[i].label,
                                argument: widget.arguments[i].argument,
                                selected: _selectedArguments.contains(
                                  widget.arguments[i].argument,
                                ),
                                onTap: () =>
                                    _toggleArgument(widget.arguments[i]),
                              ),
                              if (i < widget.arguments.length - 1)
                                Divider(
                                  height: 1,
                                  thickness: 1,
                                  color: context.appColors.line,
                                ),
                            ],
                          ],
                        ),
                      ),
                    ],
                    if (widget.note != null) ...[
                      const SizedBox(height: Space.gap),
                      Text(
                        widget.note!,
                        style: TextStyle(
                          fontSize: Type.base,
                          height: 1.4,
                          color: context.appColors.muted,
                        ),
                      ),
                    ],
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
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            Container(
              color: context.appColors.panel,
              padding: const EdgeInsets.all(Space.pad),
              child: Row(
                children: [
                  Expanded(
                    child: _GitDialogButton(
                      label: 'CANCELAR',
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: Space.gap),
                  Expanded(
                    child: _GitDialogButton(
                      label: _saving ? 'AGUARDE' : widget.confirmLabel,
                      onTap: _saving ? null : _confirm,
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

class _GitRemoteRow extends StatelessWidget {
  const _GitRemoteRow({
    required this.name,
    required this.selected,
    required this.onTap,
  });

  final String name;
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
            _GitRadioDot(selected: selected),
            const SizedBox(width: Space.pad),
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: Type.base,
                  fontFamily: Palette.mono,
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

class _GitRadioDot extends StatelessWidget {
  const _GitRadioDot({required this.selected});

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

class _GitArgumentRow extends StatelessWidget {
  const _GitArgumentRow({
    required this.label,
    required this.argument,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String argument;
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
            SizedBox(
              width: 20,
              height: 20,
              child: Checkbox(
                value: selected,
                onChanged: (_) => onTap(),
                activeColor: context.appColors.accent,
                checkColor: context.appColors.bg,
                side: BorderSide(
                  color: selected
                      ? context.appColors.accent
                      : context.appColors.line,
                  width: 2,
                ),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
            ),
            const SizedBox(width: Space.pad),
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
            const SizedBox(width: Space.gap),
            Text(
              argument,
              style: TextStyle(
                fontSize: Type.base,
                fontFamily: Palette.mono,
                color: context.appColors.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GitCommitDialog extends StatefulWidget {
  const _GitCommitDialog({required this.onCommit});

  final Future<String?> Function(String message) onCommit;

  @override
  State<_GitCommitDialog> createState() => _GitCommitDialogState();
}

class _GitCommitDialogState extends State<_GitCommitDialog> {
  final TextEditingController _message = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _commit() async {
    if (_saving) return;
    final message = _message.text.trim();
    if (message.isEmpty) {
      setState(() => _error = 'Informe a mensagem do commit.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final error = await widget.onCommit(message);
      if (!mounted) return;
      if (error != null) {
        setState(() {
          _saving = false;
          _error = error;
        });
        return;
      }
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Não foi possível criar o commit.';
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
                'Commit',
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
                    'Mensagem',
                    style: TextStyle(
                      fontSize: Type.base,
                      fontWeight: FontWeight.w600,
                      color: context.appColors.muted,
                    ),
                  ),
                  const SizedBox(height: Space.gap),
                  TextField(
                    controller: _message,
                    autofocus: true,
                    minLines: 4,
                    maxLines: 8,
                    style: TextStyle(
                      fontSize: Type.base,
                      fontFamily: Palette.mono,
                      color: context.appColors.text,
                    ),
                    decoration: _input('Descreva o commit'),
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
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            Container(
              color: context.appColors.panel,
              padding: const EdgeInsets.all(Space.pad),
              child: Row(
                children: [
                  Expanded(
                    child: _GitDialogButton(
                      label: 'CANCELAR',
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: Space.gap),
                  Expanded(
                    child: _GitDialogButton(
                      label: _saving ? 'CONFIRMANDO' : 'CONFIRMAR',
                      onTap: _saving ? null : _commit,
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

class _GitMetadataTable extends StatelessWidget {
  const _GitMetadataTable({required this.rows});

  final List<(String, String)> rows;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.appColors.panel,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corner.radius),
        side: BorderSide(color: context.appColors.line),
      ),
      child: Table(
        columnWidths: const {0: FixedColumnWidth(140), 1: FlexColumnWidth()},
        border: TableBorder(
          horizontalInside: BorderSide(color: context.appColors.line),
          verticalInside: BorderSide(color: context.appColors.line),
        ),
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        children: [
          for (final row in rows)
            TableRow(
              children: [
                _GitMetadataCell(row.$1, muted: true),
                _GitMetadataCell(row.$2),
              ],
            ),
        ],
      ),
    );
  }
}

class _GitMetadataCell extends StatelessWidget {
  const _GitMetadataCell(this.value, {this.muted = false});

  final String value;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Text(
        value,
        style: TextStyle(
          fontSize: Type.base,
          height: 1.35,
          fontFamily: Palette.mono,
          color: muted ? context.appColors.muted : context.appColors.text,
        ),
      ),
    );
  }
}

String _formatGitDate(String raw) {
  final parsed = DateTime.tryParse(raw);
  if (parsed == null) return raw;
  final date = parsed.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${date.year}-${two(date.month)}-${two(date.day)} '
      '${two(date.hour)}:${two(date.minute)}';
}

class _GitIconButton extends StatelessWidget {
  const _GitIconButton({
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

class _GitIconDialogButton extends StatelessWidget {
  const _GitIconDialogButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.busy = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Tooltip(
      message: tooltip,
      child: OutlinedButton(
        onPressed: onTap,
        style:
            OutlinedButton.styleFrom(
              foregroundColor: context.appColors.text,
              disabledForegroundColor: context.appColors.muted.withValues(
                alpha: 0.35,
              ),
              side: BorderSide(color: context.appColors.line),
              minimumSize: const Size(0, 48),
              padding: EdgeInsets.zero,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(Corner.radius),
              ),
            ).copyWith(
              mouseCursor: WidgetStatePropertyAll(
                enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
              ),
            ),
        child: busy
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(icon, size: IconSize.base, semanticLabel: tooltip),
      ),
    );
  }
}

class _GitDialogButton extends StatelessWidget {
  const _GitDialogButton({required this.label, required this.onTap});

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
      child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }
}

const double _gitRemoteNameColumn = 140;

class _GitRemoteEntryRow extends StatelessWidget {
  const _GitRemoteEntryRow({required this.remote, required this.onTap});

  final _GitRemote remote;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final pushUrl = remote.pushUrl;
    final showPush =
        pushUrl != null && pushUrl.isNotEmpty && pushUrl != remote.fetchUrl;
    final tooltip = showPush
        ? '${remote.name}\nfetch: ${remote.fetchUrl}\npush: $pushUrl'
        : '${remote.name}\n${remote.fetchUrl}';
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: InkWell(
        onTap: onTap,
        mouseCursor: SystemMouseCursors.click,
        hoverColor: context.appColors.hover,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(
            horizontal: Space.gap,
            vertical: 4,
          ),
          child: Row(
            children: [
              Icon(
                Icons.cloud_outlined,
                size: IconSize.base,
                color: context.appColors.muted,
              ),
              const SizedBox(width: Space.gap),
              SizedBox(
                width: _gitRemoteNameColumn,
                child: Text(
                  remote.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: Type.base,
                    height: 1.2,
                    fontFamily: Palette.mono,
                    fontWeight: FontWeight.w600,
                    color: context.appColors.text,
                  ),
                ),
              ),
              const SizedBox(width: Space.gap),
              Expanded(
                child: Text(
                  remote.fetchUrl,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: Type.base,
                    height: 1.2,
                    fontFamily: Palette.mono,
                    color: context.appColors.muted,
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

class _RemoteDialog extends StatefulWidget {
  const _RemoteDialog({this.remote, required this.onSave, this.onDelete});

  final _GitRemote? remote;
  final Future<String?> Function(String name, String url, String pushUrl)
  onSave;
  final Future<String?> Function()? onDelete;

  @override
  State<_RemoteDialog> createState() => _RemoteDialogState();
}

class _RemoteDialogState extends State<_RemoteDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.remote?.name ?? '',
  );
  late final TextEditingController _url = TextEditingController(
    text: widget.remote?.fetchUrl ?? '',
  );
  late final TextEditingController _pushUrl = TextEditingController(
    text:
        widget.remote?.pushUrl != null &&
            widget.remote!.pushUrl != widget.remote!.fetchUrl
        ? widget.remote!.pushUrl!
        : '',
  );
  bool _saving = false;
  bool _deleting = false;
  String? _error;

  bool get _busy => _saving || _deleting;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _pushUrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Informe um nome.');
      return;
    }
    if (name.startsWith('-')) {
      setState(() => _error = 'O nome não pode começar com "-".');
      return;
    }
    if (RegExp(r'\s').hasMatch(name)) {
      setState(() => _error = 'O nome não pode conter espaços.');
      return;
    }
    final url = _url.text.trim();
    if (url.isEmpty) {
      setState(() => _error = 'Informe a URL do remoto.');
      return;
    }
    if (url.startsWith('-')) {
      setState(() => _error = 'A URL não pode começar com "-".');
      return;
    }
    final pushUrl = _pushUrl.text.trim();
    if (pushUrl.startsWith('-')) {
      setState(() => _error = 'A URL de push não pode começar com "-".');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final message = await widget.onSave(name, url, pushUrl);
      if (!mounted) return;
      if (message != null) {
        setState(() {
          _saving = false;
          _error = message;
        });
        return;
      }
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Não foi possível salvar o remoto.';
      });
    }
  }

  Future<void> _delete() async {
    final remote = widget.remote;
    final onDelete = widget.onDelete;
    if (remote == null || onDelete == null || _busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: context.appColors.scrim,
      builder: (_) => _ConfirmDeleteRemoteDialog(remoteName: remote.name),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _deleting = true;
      _error = null;
    });
    try {
      final message = await onDelete();
      if (!mounted) return;
      if (message != null) {
        setState(() {
          _deleting = false;
          _error = message;
        });
        return;
      }
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _deleting = false;
        _error = 'Não foi possível excluir o remoto.';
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

  Widget _fieldLabel(String text) {
    return Text(
      text,
      style: TextStyle(
        fontSize: Type.base,
        fontWeight: FontWeight.w600,
        color: context.appColors.muted,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.remote != null;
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
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 720),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: context.appColors.bg,
              padding: const EdgeInsets.all(Space.pad),
              child: Text(
                editing ? 'Editar Remoto' : 'Novo Remoto',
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
                    _fieldLabel('Nome'),
                    const SizedBox(height: Space.gap),
                    TextField(
                      controller: _name,
                      autofocus: true,
                      textInputAction: TextInputAction.next,
                      style: textStyle,
                      decoration: _input('ex.: origin'),
                    ),
                    const SizedBox(height: Space.pad),
                    _fieldLabel('URL (fetch)'),
                    const SizedBox(height: Space.gap),
                    TextField(
                      controller: _url,
                      textInputAction: TextInputAction.next,
                      style: textStyle,
                      decoration: _input(
                        'ex.: git@github.com:usuario/repo.git',
                      ),
                    ),
                    const SizedBox(height: Space.pad),
                    _fieldLabel('URL de push (opcional)'),
                    const SizedBox(height: Space.gap),
                    TextField(
                      controller: _pushUrl,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _save(),
                      style: textStyle,
                      decoration: _input(
                        'Deixe vazio para usar a URL de fetch',
                      ),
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
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            Container(
              color: context.appColors.panel,
              padding: const EdgeInsets.all(Space.pad),
              child: Row(
                children: [
                  if (editing) ...[
                    Expanded(
                      child: _GitDialogButton(
                        label: _deleting ? 'EXCLUINDO' : 'EXCLUIR',
                        onTap: _busy ? null : _delete,
                      ),
                    ),
                    const SizedBox(width: Space.gap),
                  ],
                  Expanded(
                    child: _GitDialogButton(
                      label: 'CANCELAR',
                      onTap: _busy ? null : () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: Space.gap),
                  Expanded(
                    child: _GitDialogButton(
                      label: _saving
                          ? 'SALVANDO'
                          : (editing ? 'SALVAR' : 'ADICIONAR'),
                      onTap: _busy ? null : _save,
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

class _ConfirmDeleteRemoteDialog extends StatelessWidget {
  const _ConfirmDeleteRemoteDialog({required this.remoteName});

  final String remoteName;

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
                'Excluir Remote',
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
                'Remover o remoto "$remoteName" deste repositório?',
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
                    child: _GitDialogButton(
                      label: 'CANCELAR',
                      onTap: () => Navigator.of(context).pop(false),
                    ),
                  ),
                  const SizedBox(width: Space.gap),
                  Expanded(
                    child: _GitDialogButton(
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

class _DownloadBranchDialog extends StatefulWidget {
  const _DownloadBranchDialog({
    required this.remotes,
    required this.localBranches,
    required this.currentBranch,
    required this.onConfirm,
  });

  final List<String> remotes;
  final Set<String> localBranches;
  final String? currentBranch;
  final Future<String?> Function(
    String remote,
    String branch,
    bool recreate,
    bool checkout,
  )
  onConfirm;

  @override
  State<_DownloadBranchDialog> createState() => _DownloadBranchDialogState();
}

class _DownloadBranchDialogState extends State<_DownloadBranchDialog> {
  late String _remote = widget.remotes.isEmpty ? '' : widget.remotes.first;
  final TextEditingController _branch = TextEditingController();
  bool _recreate = false;
  bool _checkout = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _branch.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    if (widget.remotes.isEmpty) {
      setState(() => _error = 'Nenhum remoto configurado neste repositório.');
      return;
    }
    if (_remote.isEmpty) {
      setState(() => _error = 'Selecione um remoto.');
      return;
    }
    final branch = _branch.text.trim();
    if (branch.isEmpty) {
      setState(() => _error = 'Informe o nome da branch.');
      return;
    }
    if (branch.startsWith('-')) {
      setState(() => _error = 'O nome não pode começar com "-".');
      return;
    }
    if (RegExp(r'\s').hasMatch(branch)) {
      setState(() => _error = 'O nome não pode conter espaços.');
      return;
    }
    if (_recreate && widget.localBranches.contains(branch)) {
      final confirmed = await showDialog<bool>(
        context: context,
        barrierColor: context.appColors.scrim,
        builder: (_) => _ConfirmRecreateBranchDialog(
          branchName: branch,
          isCurrent: widget.currentBranch == branch,
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final message = await widget.onConfirm(
        _remote,
        branch,
        _recreate,
        _checkout,
      );
      if (!mounted) return;
      if (message != null) {
        setState(() {
          _saving = false;
          _error = message;
        });
        return;
      }
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Não foi possível baixar a branch.';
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

  Widget _fieldLabel(String text) {
    return Text(
      text,
      style: TextStyle(
        fontSize: Type.base,
        fontWeight: FontWeight.w600,
        color: context.appColors.muted,
      ),
    );
  }

  Widget _remoteList() {
    if (widget.remotes.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(Space.pad),
        decoration: BoxDecoration(
          color: context.appColors.panel,
          borderRadius: BorderRadius.circular(Corner.radius),
          border: Border.all(color: context.appColors.line),
        ),
        child: Text(
          'Nenhum remoto configurado neste repositório.',
          style: TextStyle(
            fontSize: Type.base,
            height: 1.4,
            color: context.appColors.muted,
          ),
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: context.appColors.panel,
        borderRadius: BorderRadius.circular(Corner.radius),
        border: Border.all(color: context.appColors.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < widget.remotes.length; i++) ...[
            _GitRemoteRow(
              name: widget.remotes[i],
              selected: _remote == widget.remotes[i],
              onTap: _saving
                  ? () {}
                  : () => setState(() => _remote = widget.remotes[i]),
            ),
            if (i < widget.remotes.length - 1)
              Divider(height: 1, thickness: 1, color: context.appColors.line),
          ],
        ],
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
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 720),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: context.appColors.bg,
              padding: const EdgeInsets.all(Space.pad),
              child: Text(
                'Baixar Branch',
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
                    _fieldLabel('Remoto'),
                    const SizedBox(height: Space.gap),
                    _remoteList(),
                    const SizedBox(height: Space.pad),
                    _fieldLabel('Branch'),
                    const SizedBox(height: Space.gap),
                    TextField(
                      controller: _branch,
                      autofocus: true,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _submit(),
                      style: TextStyle(
                        fontSize: Type.base,
                        fontFamily: Palette.mono,
                        color: context.appColors.text,
                      ),
                      decoration: _input('nome-da-branch'),
                    ),
                    const SizedBox(height: Space.pad),
                    _GitCheckboxRow(
                      label: 'Recriar branch',
                      value: _recreate,
                      onChanged: _saving
                          ? null
                          : (value) => setState(() => _recreate = value),
                    ),
                    if (_recreate) ...[
                      const SizedBox(height: Space.gap),
                      Text(
                        'A branch local será apagada e recriada a partir da '
                        'branch remota.',
                        style: TextStyle(
                          fontSize: Type.base - 2,
                          height: 1.4,
                          color: context.appColors.danger,
                        ),
                      ),
                    ],
                    const SizedBox(height: Space.gap),
                    _GitCheckboxRow(
                      label: 'Executar checkout',
                      value: _checkout,
                      onChanged: _saving
                          ? null
                          : (value) => setState(() => _checkout = value),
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
            Divider(height: 1, thickness: 1, color: context.appColors.line),
            Container(
              color: context.appColors.panel,
              padding: const EdgeInsets.all(Space.pad),
              child: Row(
                children: [
                  Expanded(
                    child: _GitDialogButton(
                      label: 'CANCELAR',
                      onTap: _saving ? null : () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: Space.gap),
                  Expanded(
                    child: _GitDialogButton(
                      label: _saving ? 'BAIXANDO' : 'BAIXAR',
                      onTap: _saving ? null : _submit,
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

class _GitCheckboxRow extends StatelessWidget {
  const _GitCheckboxRow({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    return InkWell(
      onTap: enabled ? () => onChanged!(!value) : null,
      mouseCursor: enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      borderRadius: BorderRadius.circular(Corner.radius),
      hoverColor: context.appColors.hover,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: Checkbox(
                value: value,
                onChanged: enabled ? (v) => onChanged!(v ?? false) : null,
                mouseCursor: SystemMouseCursors.click,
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
                label,
                style: TextStyle(
                  fontSize: Type.base,
                  color: enabled
                      ? context.appColors.text
                      : context.appColors.muted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConfirmRecreateBranchDialog extends StatelessWidget {
  const _ConfirmRecreateBranchDialog({
    required this.branchName,
    required this.isCurrent,
  });

  final String branchName;
  final bool isCurrent;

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
                'Recriar Branch',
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
                'A branch local "$branchName" será apagada e recriada a partir '
                'da branch remota'
                '${isCurrent ? ' (você voltará para ela após a recriação)' : ''}. '
                'Commits locais que não foram enviados podem ser perdidos.',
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
                    child: _GitDialogButton(
                      label: 'CANCELAR',
                      onTap: () => Navigator.of(context).pop(false),
                    ),
                  ),
                  const SizedBox(width: Space.gap),
                  Expanded(
                    child: _GitDialogButton(
                      label: 'RECRIAR',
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
