import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:path/path.dart' as p;

import 'pem_key_parser.dart';
import 'script_store.dart' show defaultHomeDirectory, expandScriptPath;

class SshConnectionException implements Exception {
  const SshConnectionException(this.message);

  final String message;

  @override
  String toString() => message;
}

class SshHostKeyPrompt {
  const SshHostKeyPrompt({
    required this.host,
    required this.port,
    required this.keyType,
    required this.fingerprint,
  });

  final String host;
  final int port;
  final String keyType;
  final String fingerprint;
}

/// UI callbacks used while establishing an SSH connection.
class SshInteraction {
  const SshInteraction();

  Future<bool> confirmHostKey(SshHostKeyPrompt prompt) async => false;

  Future<String?> requestPassphrase({
    required String identityPath,
    required bool retry,
  }) async => null;

  Future<String?> requestPassword({required bool retry}) async => null;

  Future<List<String>?> requestUserInfo(SSHUserInfoRequest request) async =>
      null;
}

class SshCommandResult {
  const SshCommandResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
    required this.output,
  });

  final int exitCode;
  final String stdout;
  final String stderr;
  final String output;
}

/// One live SSH/SFTP connection owned by a workspace tab.
class SshSession {
  SshSession({
    required this.host,
    required this.port,
    required this.username,
    this.identityFile = '',
    this.interaction = const SshInteraction(),
    String? knownHostsPath,
  }) : knownHostsPath =
           knownHostsPath ??
           p.join(defaultHomeDirectory(), '.ssh', 'known_hosts');

  final String host;
  final int port;
  final String username;
  final String identityFile;
  final SshInteraction interaction;
  final String knownHostsPath;

  SSHClient? _client;
  SftpClient? _sftp;
  Future<SftpClient>? _sftpFuture;
  String? _hostKeyError;
  bool _closed = false;

  bool get isConnected => _client != null && !_client!.isClosed;
  bool get isClosed => _closed || _client == null || _client!.isClosed;

  Future<void> get done => _client?.done ?? Future<void>.value();

  Future<void> connect() async {
    if (_client != null) return;
    if (host.trim().isEmpty) {
      throw const SshConnectionException('Informe o host.');
    }
    if (username.trim().isEmpty) {
      throw const SshConnectionException('Informe o usuário.');
    }

    _hostKeyError = null;
    final identities = await _loadIdentities();

    final knownFile = File(knownHostsPath);
    var knownHostsText = '';
    try {
      if (await knownFile.exists()) {
        knownHostsText = await knownFile.readAsString();
      }
    } catch (_) {
      knownHostsText = '';
    }
    var knownHosts = SSHKnownHosts.parse(knownHostsText);

    final SSHSocket socket;
    try {
      socket = await SSHSocket.connect(
        host,
        port,
        timeout: const Duration(seconds: 15),
      );
    } on TimeoutException {
      throw SshConnectionException('Tempo esgotado ao conectar a $host:$port.');
    } on SocketException {
      throw SshConnectionException('Não foi possível conectar a $host:$port.');
    } catch (error) {
      throw SshConnectionException(_describeError(error));
    }

    var passwordAttempts = 0;
    final client = SSHClient(
      socket,
      username: username,
      algorithms: SSHAlgorithms(
        hostkey: knownHosts.hostKeyAlgorithms(host, port: port),
      ),
      identities: identities.isEmpty ? null : identities,
      onVerifyHostKeyBlob: (type, fingerprint, hostKey) async {
        final status = knownHosts.verify(host, hostKey, port: port);
        switch (status) {
          case SSHKnownHostStatus.known:
            return true;
          case SSHKnownHostStatus.unknown:
            final accepted = await interaction.confirmHostKey(
              SshHostKeyPrompt(
                host: host,
                port: port,
                keyType: type,
                fingerprint: utf8.decode(fingerprint, allowMalformed: true),
              ),
            );
            if (!accepted) {
              _hostKeyError = 'Conexão cancelada: host key não confirmada.';
              return false;
            }
            try {
              await knownFile.parent.create(recursive: true);
              final existing = await knownFile.exists()
                  ? await knownFile.readAsString()
                  : '';
              final prefix = existing.isEmpty || existing.endsWith('\n')
                  ? ''
                  : '\n';
              final line = SSHKnownHosts.line(host, hostKey, port: port);
              await knownFile.writeAsString(
                '$prefix$line\n',
                mode: FileMode.append,
              );
              knownHostsText = await knownFile.readAsString();
              knownHosts = SSHKnownHosts.parse(knownHostsText);
              return true;
            } catch (_) {
              _hostKeyError =
                  'Não foi possível salvar a chave do host em $knownHostsPath.';
              return false;
            }
          case SSHKnownHostStatus.changed:
            _hostKeyError =
                'A chave do host $host mudou desde a última conexão. '
                'A conexão foi bloqueada por segurança.';
            return false;
          case SSHKnownHostStatus.revoked:
            _hostKeyError =
                'A chave do host $host está revogada em known_hosts. '
                'A conexão foi bloqueada por segurança.';
            return false;
        }
      },
      onPasswordRequest: () async {
        final password = await interaction.requestPassword(
          retry: passwordAttempts++ > 0,
        );
        return password;
      },
      onUserInfoRequest: (request) => interaction.requestUserInfo(request),
      maxPasswordAttempts: 3,
      maxKeyboardInteractiveAttempts: 3,
      keepAliveInterval: const Duration(seconds: 30),
      handshakeTimeout: const Duration(seconds: 15),
      authTimeout: const Duration(seconds: 30),
    );
    _client = client;
    _closed = false;

    try {
      await client.authenticated;
    } on TimeoutException {
      await _closeClient(client);
      if (_hostKeyError != null) {
        throw SshConnectionException(_hostKeyError!);
      }
      throw const SshConnectionException(
        'Tempo esgotado durante a autenticação.',
      );
    } catch (error) {
      await _closeClient(client);
      if (_hostKeyError != null) {
        throw SshConnectionException(_hostKeyError!);
      }
      throw SshConnectionException(_describeError(error));
    }
  }

  Future<void> _closeClient(SSHClient client) async {
    try {
      await client.close();
    } catch (_) {}
    if (identical(_client, client)) {
      _client = null;
      _sftp = null;
      _sftpFuture = null;
    }
  }

  Future<List<SSHIdentity>> _loadIdentities() async {
    final configured = identityFile.trim();
    final paths = <String>[];
    if (configured.isNotEmpty) {
      paths.add(expandScriptPath(configured));
    } else {
      final home = defaultHomeDirectory();
      for (final name in const ['id_ed25519', 'id_ecdsa', 'id_rsa']) {
        final candidate = p.join(home, '.ssh', name);
        if (await File(candidate).exists()) paths.add(candidate);
      }
    }

    final identities = <SSHIdentity>[];
    for (final path in paths) {
      final file = File(path);
      if (!await file.exists()) {
        if (configured.isNotEmpty) {
          throw SshConnectionException(
            'Arquivo de chave de identidade não encontrado: $path',
          );
        }
        continue;
      }
      final String pem;
      try {
        pem = await file.readAsString();
      } catch (_) {
        throw SshConnectionException(
          'Não foi possível ler a chave de identidade: $path',
        );
      }
      try {
        final blocks = extractPrivateKeyPemBlocks(pem);
        if (blocks.isEmpty) {
          throw SshConnectionException(
            'Nenhuma chave privada PEM/OpenSSH encontrada em: $path',
          );
        }
        for (final block in blocks) {
          if (!pemKeyIsEncrypted(block)) {
            identities.addAll(parsePrivateKeyPem(block));
            continue;
          }
          var decoded = false;
          for (var attempt = 0; attempt < 3; attempt++) {
            final passphrase = await interaction.requestPassphrase(
              identityPath: path,
              retry: attempt > 0,
            );
            if (passphrase == null) {
              if (configured.isNotEmpty) {
                throw const SshConnectionException('Autenticação cancelada.');
              }
              break;
            }
            try {
              final keys = await Isolate.run(
                () => parsePrivateKeyPem(block, passphrase),
              );
              identities.addAll(keys);
              decoded = true;
              break;
            } on SSHKeyDecryptError {
              if (attempt == 2 && configured.isNotEmpty) {
                throw SshConnectionException(
                  'Senha incorreta para a chave $path.',
                );
              }
            }
          }
          if (!decoded && configured.isNotEmpty) {
            throw SshConnectionException(
              'Não foi possível desbloquear a chave $path.',
            );
          }
        }
      } on SshConnectionException {
        rethrow;
      } on SSHKeyDecodeError {
        throw SshConnectionException('Formato de chave inválido: $path');
      } on UnsupportedError catch (error) {
        throw SshConnectionException(
          'Formato de chave não suportado em $path: ${error.message ?? error}',
        );
      } catch (_) {
        throw SshConnectionException(
          'Não foi possível usar a chave de identidade: $path',
        );
      }
    }
    return identities;
  }

  String _describeError(Object error) {
    if (error is SshConnectionException) return error.message;
    if (error is SSHAuthFailError || error is SSHAuthError) {
      return 'Autenticação falhou. Verifique usuário, chave ou senha.';
    }
    if (error is SSHHostkeyError) {
      return _hostKeyError ?? 'Host key rejeitada.';
    }
    if (error is SSHSocketError) {
      final inner = error.error;
      if (inner is SocketException) {
        return 'Não foi possível conectar a $host:$port.';
      }
      if (inner is TimeoutException) {
        return 'Tempo esgotado ao conectar a $host:$port.';
      }
      return 'Falha de rede ao conectar a $host:$port.';
    }
    if (error is TimeoutException) {
      return 'Tempo esgotado ao conectar a $host:$port.';
    }
    if (error is SSHDisconnectError) {
      return 'O servidor encerrou a conexão: ${error.message}';
    }
    if (error is SSHHandshakeError) {
      return 'Falha no handshake SSH: ${error.message}';
    }
    if (error is SSHMessageError) {
      return 'Não foi possível conectar: ${error.message}';
    }
    return 'Não foi possível conectar a $host:$port.';
  }

  Future<SftpClient> _sftpClient() {
    final existing = _sftp;
    if (existing != null) return Future.value(existing);
    final pending = _sftpFuture;
    if (pending != null) return pending;
    final client = _client;
    if (client == null || client.isClosed) {
      return Future.error(
        const SshConnectionException('A conexão SSH está fechada.'),
      );
    }
    late final Future<SftpClient> future;
    future = client
        .sftp()
        .then((sftp) {
          _sftp = sftp;
          return sftp;
        })
        .whenComplete(() {
          if (identical(_sftpFuture, future)) _sftpFuture = null;
        });
    _sftpFuture = future;
    return future;
  }

  Future<SSHSession> openShell({
    required int rows,
    required int columns,
  }) async {
    final client = _client;
    if (client == null || client.isClosed) {
      throw const SshConnectionException('A conexão SSH está fechada.');
    }
    await client.authenticated;
    return client.shell(
      pty: SSHPtyConfig(
        type: 'xterm-256color',
        width: columns > 0 ? columns : 80,
        height: rows > 0 ? rows : 24,
      ),
    );
  }

  Future<SshCommandResult> runCommand(
    String command, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final client = _client;
    if (client == null || client.isClosed) {
      throw const SshConnectionException('A conexão SSH está fechada.');
    }
    final SSHRunResult result;
    try {
      result = await client.runWithResult(command).timeout(timeout);
    } on TimeoutException {
      throw SshConnectionException('Tempo esgotado ao executar comando.');
    }
    return SshCommandResult(
      exitCode: result.exitCode ?? -1,
      stdout: utf8.decode(result.stdout, allowMalformed: true),
      stderr: utf8.decode(result.stderr, allowMalformed: true),
      output: utf8.decode(result.output, allowMalformed: true),
    );
  }

  Future<List<SftpName>> listDirectory(String path) async {
    final sftp = await _sftpClient();
    return sftp.listdir(path);
  }

  Future<SftpFileAttrs> stat(String path, {bool followLink = true}) async {
    final sftp = await _sftpClient();
    return sftp.stat(path, followLink: followLink);
  }

  Future<bool> exists(String path, {bool followLink = false}) async {
    try {
      await stat(path, followLink: followLink);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<Uint8List> readFileBytes(
    String path, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final sftp = await _sftpClient();
    final file = await sftp.open(path, mode: SftpFileOpenMode.read);
    try {
      return await file.readBytes().timeout(timeout);
    } finally {
      await file.close();
    }
  }

  Future<void> writeFileBytes(
    String path,
    Uint8List bytes, {
    bool overwrite = true,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final sftp = await _sftpClient();
    final mode = overwrite
        ? SftpFileOpenMode.create |
              SftpFileOpenMode.truncate |
              SftpFileOpenMode.write
        : SftpFileOpenMode.create |
              SftpFileOpenMode.exclusive |
              SftpFileOpenMode.write;
    final file = await sftp.open(path, mode: mode);
    try {
      await file.writeBytes(bytes).timeout(timeout);
    } finally {
      await file.close();
    }
  }

  Future<FileSystemEntityType> remoteType(
    String path, {
    bool followLink = false,
  }) async {
    try {
      final attrs = await stat(path, followLink: followLink);
      if (attrs.isSymbolicLink) return FileSystemEntityType.link;
      if (attrs.isDirectory) return FileSystemEntityType.directory;
      if (attrs.isFile) return FileSystemEntityType.file;
      return FileSystemEntityType.notFound;
    } catch (_) {
      return FileSystemEntityType.notFound;
    }
  }

  Future<void> uploadFile(
    String localPath,
    String remotePath, {
    bool overwrite = true,
  }) async {
    final sftp = await _sftpClient();
    final mode = overwrite
        ? SftpFileOpenMode.create |
              SftpFileOpenMode.truncate |
              SftpFileOpenMode.write
        : SftpFileOpenMode.create |
              SftpFileOpenMode.exclusive |
              SftpFileOpenMode.write;
    final remote = await sftp.open(remotePath, mode: mode);
    try {
      final stream = File(localPath).openRead().map(
        (chunk) => chunk is Uint8List ? chunk : Uint8List.fromList(chunk),
      );
      final writer = remote.write(stream);
      await writer.done;
    } finally {
      await remote.close();
    }
  }

  Future<void> downloadFile(
    String remotePath,
    String localPath, {
    bool overwrite = true,
  }) async {
    await File(localPath).parent.create(recursive: true);
    if (!overwrite && await File(localPath).exists()) {
      throw FileSystemException('destino já existe', localPath);
    }
    final sftp = await _sftpClient();
    final remote = await sftp.open(remotePath, mode: SftpFileOpenMode.read);
    try {
      final sink = File(localPath).openWrite();
      await remote.downloadTo(sink, closeDestination: true);
    } finally {
      await remote.close();
    }
  }

  Future<String> readLink(String path) async {
    final sftp = await _sftpClient();
    return sftp.readlink(path);
  }

  Future<void> deleteRecursive(String path) async {
    final type = await remoteType(path, followLink: false);
    if (type == FileSystemEntityType.notFound) return;
    if (type == FileSystemEntityType.directory) {
      final names = await listDirectory(path);
      for (final item in names) {
        if (item.filename == '.' || item.filename == '..') continue;
        await deleteRecursive(p.posix.join(path, item.filename));
      }
      await rmdir(path);
      return;
    }
    await remove(path);
  }

  Future<void> createDirectory(String path) async {
    final sftp = await _sftpClient();
    await sftp.mkdir(path);
  }

  Future<void> createFile(String path) async {
    final sftp = await _sftpClient();
    final file = await sftp.open(
      path,
      mode:
          SftpFileOpenMode.create |
          SftpFileOpenMode.exclusive |
          SftpFileOpenMode.write,
    );
    await file.close();
  }

  Future<void> createLink(String target, String path) async {
    final result = await runCommand(
      'ln -s -- ${_quoteShellPath(target)} ${_quoteShellPath(path)}',
      timeout: const Duration(seconds: 10),
    );
    if (result.exitCode != 0) {
      throw const SshConnectionException('Não foi possível criar o link.');
    }
  }

  Future<void> rename(String from, String to) async {
    final sftp = await _sftpClient();
    await sftp.rename(from, to);
  }

  Future<void> remove(String path) async {
    final sftp = await _sftpClient();
    await sftp.remove(path);
  }

  Future<void> rmdir(String path) async {
    final sftp = await _sftpClient();
    await sftp.rmdir(path);
  }

  Future<void> chmod(String path, int mode) async {
    final sftp = await _sftpClient();
    await sftp.setStat(
      path,
      SftpFileAttrs(mode: SftpFileMode.value(mode & 0xFFF)),
    );
  }

  Future<String> resolveHomeDirectory() async {
    try {
      final result = await runCommand(
        'printf %s "\$HOME"',
        timeout: const Duration(seconds: 8),
      );
      final value = result.stdout.trim();
      if (result.exitCode == 0 && value.startsWith('/')) return value;
    } catch (_) {}
    try {
      final sftp = await _sftpClient();
      final path = await sftp.absolute('.');
      if (path.startsWith('/')) return path;
    } catch (_) {}
    return '/';
  }

  Future<void> close() async {
    _closed = true;
    final sftp = _sftp;
    _sftp = null;
    _sftpFuture = null;
    if (sftp != null) {
      try {
        await sftp.close();
      } catch (_) {}
    }
    final client = _client;
    _client = null;
    if (client != null) {
      try {
        await client.close();
      } catch (_) {}
    }
  }
}

String _quoteShellPath(String value) => "'${value.replaceAll("'", "'\\''")}'";
