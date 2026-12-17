import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:termup/file_transfer.dart';
import 'package:termup/ssh_session.dart';

class _AcceptAllHostKeys extends SshInteraction {
  const _AcceptAllHostKeys();

  @override
  Future<bool> confirmHostKey(SshHostKeyPrompt prompt) async => true;
}

/// Opt-in end-to-end check against a real OpenSSH server:
///
/// ```sh
/// TERMUP_SSH_E2E=1 \
/// TERMUP_SSH_HOST=127.0.0.1 TERMUP_SSH_PORT=22222 \
/// TERMUP_SSH_USER=tiago TERMUP_SSH_KEY=~/.ssh/id_ed25519 \
///   flutter test test/ssh_smoke_test.dart
/// ```
void main() {
  final enabled = Platform.environment['TERMUP_SSH_E2E'] == '1';

  test(
    'real ssh: exec, sftp and shell channel',
    () async {
      final env = Platform.environment;
      final host = env['TERMUP_SSH_HOST'] ?? '127.0.0.1';
      final port = int.tryParse(env['TERMUP_SSH_PORT'] ?? '') ?? 22;
      final user = env['TERMUP_SSH_USER'] ?? Platform.environment['USER']!;
      final key = env['TERMUP_SSH_KEY'] ?? '~/.ssh/id_ed25519';
      final root = Directory.systemTemp.createTempSync('termup_ssh_e2e_');
      addTearDown(() => root.deleteSync(recursive: true));
      final session = SshSession(
        host: host,
        port: port,
        username: user,
        identityFile: key,
        interaction: const _AcceptAllHostKeys(),
        knownHostsPath: p.join(root.path, 'known_hosts'),
      );
      addTearDown(session.close);

      await session.connect();
      final result = await session.runCommand('printf TERMUP_SSH_OK');
      expect(result.exitCode, 0);
      expect(result.output, 'TERMUP_SSH_OK');

      final remoteDir = p.posix.join(
        '/tmp',
        'termup_ssh_smoke_${DateTime.now().microsecondsSinceEpoch}',
      );
      await session.createDirectory(remoteDir);
      final file = p.posix.join(remoteDir, 'probe.txt');
      await session.writeFileBytes(
        file,
        Uint8List.fromList(utf8.encode('smoke')),
      );
      expect(utf8.decode(await session.readFileBytes(file)), 'smoke');
      final names = await session.listDirectory(remoteDir);
      expect(names.any((name) => name.filename == 'probe.txt'), isTrue);
      await session.remove(file);

      final localSource = File(p.join(root.path, 'up.txt'))
        ..writeAsStringSync('local');
      final remoteUpload = p.posix.join(remoteDir, 'up.txt');
      await copyLocalToRemotePath(session, localSource.path, remoteUpload);
      expect(utf8.decode(await session.readFileBytes(remoteUpload)), 'local');
      final localCopy = p.join(root.path, 'back.txt');
      await copyRemoteToLocalPath(session, remoteUpload, localCopy);
      expect(File(localCopy).readAsStringSync(), 'local');
      final localMoved = p.join(root.path, 'moved.txt');
      await moveRemoteToLocalPath(session, remoteUpload, localMoved);
      expect(await session.exists(remoteUpload), isFalse);
      expect(File(localMoved).readAsStringSync(), 'local');
      final remoteMoved = p.posix.join(remoteDir, 'moved.txt');
      await moveLocalToRemotePath(session, localSource.path, remoteMoved);
      expect(localSource.existsSync(), isFalse);
      expect(await session.exists(remoteMoved), isTrue);
      await session.deleteRecursive(remoteDir);

      final shell = await session.openShell(rows: 24, columns: 80);
      final buffer = StringBuffer();
      final stdoutSub = shell.stdout.listen(
        (data) => buffer.write(utf8.decode(data, allowMalformed: true)),
      );
      final stderrSub = shell.stderr.listen(
        (data) => buffer.write(utf8.decode(data, allowMalformed: true)),
      );
      shell.write(Uint8List.fromList(utf8.encode('echo SHELL_OK\nexit\n')));
      await shell.done.timeout(const Duration(seconds: 10));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await stdoutSub.cancel();
      await stderrSub.cancel();
      expect(buffer.toString(), contains('SHELL_OK'));
    },
    skip: enabled
        ? false
        : 'set TERMUP_SSH_E2E=1 and TERMUP_SSH_* to run against a real sshd',
    timeout: const Timeout(Duration(seconds: 40)),
  );
}
