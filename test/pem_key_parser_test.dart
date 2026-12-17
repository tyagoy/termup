import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:termup/pem_key_parser.dart';

bool _hasOpenssl() {
  try {
    final result = Process.runSync('openssl', ['version']);
    return result.exitCode == 0;
  } catch (_) {
    return false;
  }
}

void _openssl(List<String> args) {
  final result = Process.runSync('openssl', args);
  if (result.exitCode != 0) {
    throw StateError('openssl ${args.join(' ')} falhou: ${result.stderr}');
  }
}

void main() {
  final available = _hasOpenssl();

  test(
    'parses PKCS#8, legacy PEM, encrypted PKCS#8 and encrypted legacy PEM',
    () {
      final root = Directory.systemTemp.createTempSync('termup_pem_');
      addTearDown(() => root.deleteSync(recursive: true));
      String path(String name) => p.join(root.path, name);

      final rsa = path('rsa_pkcs8.pem');
      final ec = path('ec_pkcs8.pem');
      final ed = path('ed_pkcs8.pem');
      _openssl([
        'genpkey',
        '-algorithm',
        'RSA',
        '-pkeyopt',
        'rsa_keygen_bits:2048',
        '-out',
        rsa,
      ]);
      _openssl([
        'genpkey',
        '-algorithm',
        'EC',
        '-pkeyopt',
        'ec_paramgen_curve:P-256',
        '-out',
        ec,
      ]);
      _openssl(['genpkey', '-algorithm', 'ED25519', '-out', ed]);

      final rsaEnc = path('rsa_enc.pem');
      _openssl([
        'pkcs8',
        '-topk8',
        '-in',
        rsa,
        '-out',
        rsaEnc,
        '-passout',
        'pass:segredo',
      ]);
      final rsaTrad = path('rsa_trad.pem');
      _openssl(['rsa', '-in', rsa, '-traditional', '-out', rsaTrad]);
      final rsaTradEnc = path('rsa_trad_enc.pem');
      _openssl([
        'rsa',
        '-in',
        rsa,
        '-traditional',
        '-aes256',
        '-passout',
        'pass:segredo',
        '-out',
        rsaTradEnc,
      ]);
      final ecSec1 = path('ec_sec1.pem');
      _openssl(['ec', '-in', ec, '-out', ecSec1]);
      final ecSec1Enc = path('ec_sec1_enc.pem');
      _openssl([
        'ec',
        '-in',
        ec,
        '-aes256',
        '-passout',
        'pass:segredo',
        '-out',
        ecSec1Enc,
      ]);

      void check(
        String file, {
        required bool encrypted,
        String? passphrase,
        required String expectedName,
      }) {
        final text = File(file).readAsStringSync();
        final blocks = extractPrivateKeyPemBlocks(text);
        expect(blocks, hasLength(1), reason: file);
        expect(pemKeyIsEncrypted(blocks.single), encrypted, reason: file);
        final pairs = parsePrivateKeyPem(blocks.single, passphrase);
        expect(pairs, hasLength(1), reason: file);
        expect(pairs.single.name, expectedName, reason: file);
        expect(pairs.single.toPublicKey().encode(), isNotEmpty);
      }

      check(rsa, encrypted: false, expectedName: 'ssh-rsa');
      check(
        rsaEnc,
        encrypted: true,
        passphrase: 'segredo',
        expectedName: 'ssh-rsa',
      );
      check(rsaTrad, encrypted: false, expectedName: 'ssh-rsa');
      check(
        rsaTradEnc,
        encrypted: true,
        passphrase: 'segredo',
        expectedName: 'ssh-rsa',
      );
      check(ec, encrypted: false, expectedName: 'ecdsa-sha2-nistp256');
      check(ecSec1, encrypted: false, expectedName: 'ecdsa-sha2-nistp256');
      check(
        ecSec1Enc,
        encrypted: true,
        passphrase: 'segredo',
        expectedName: 'ecdsa-sha2-nistp256',
      );
      check(ed, encrypted: false, expectedName: 'ssh-ed25519');

      for (final file in [rsaEnc, rsaTradEnc, ecSec1Enc]) {
        final block = extractPrivateKeyPemBlocks(
          File(file).readAsStringSync(),
        ).single;
        expect(
          () => parsePrivateKeyPem(block),
          throwsA(isA<SSHKeyDecryptError>()),
        );
        expect(
          () => parsePrivateKeyPem(block, 'errada'),
          throwsA(isA<SSHKeyDecryptError>()),
        );
      }
    },
    skip: available ? false : 'openssl não disponível',
  );

  test('extracts private key blocks from noisy files', () {
    const pem = '''
# comentário
-----BEGIN CERTIFICATE-----
MIIBfake
-----END CERTIFICATE-----
-----BEGIN RSA PRIVATE KEY-----
AAAA
-----END RSA PRIVATE KEY-----
texto solto
''';
    final blocks = extractPrivateKeyPemBlocks(pem);
    expect(blocks, hasLength(1));
    expect(blocks.single, contains('BEGIN RSA PRIVATE KEY'));
  });

  test('throws a clear error for unsupported key material', () {
    const bogus =
        '-----BEGIN PRIVATE KEY-----\nAAAA\n-----END PRIVATE KEY-----';
    expect(() => parsePrivateKeyPem(bogus), throwsA(isA<SSHKeyDecodeError>()));
    expect(extractPrivateKeyPemBlocks('nada aqui'), isEmpty);
    expect(Uint8List(0), isEmpty);
  });
}
