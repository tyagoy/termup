import 'dart:convert';
import 'dart:typed_data';

import 'package:asn1lib/asn1lib.dart';
import 'package:dartssh2/dartssh2.dart';
import 'package:pinenacl/ed25519.dart' as ed25519;
import 'package:pointycastle/export.dart';

const _oidRsaEncryption = '1.2.840.113549.1.1.1';
const _oidEcPublicKey = '1.2.840.10045.2.1';
const _oidEd25519 = '1.3.101.112';
const _oidCurveP256 = '1.2.840.10045.3.1.7';
const _oidCurveP384 = '1.3.132.0.34';
const _oidCurveP521 = '1.3.132.0.35';
const _oidPbes2 = '1.2.840.113549.1.5.13';
const _oidPbkdf2 = '1.2.840.113549.1.5.12';
const _oidHmacSha1 = '1.2.840.113549.2.7';
const _oidHmacSha224 = '1.2.840.113549.2.8';
const _oidHmacSha256 = '1.2.840.113549.2.9';
const _oidHmacSha384 = '1.2.840.113549.2.10';
const _oidHmacSha512 = '1.2.840.113549.2.11';
const _oidAes128Cbc = '2.16.840.1.101.3.4.1.2';
const _oidAes192Cbc = '2.16.840.1.101.3.4.1.22';
const _oidAes256Cbc = '2.16.840.1.101.3.4.1.42';
const _oidDesEde3Cbc = '1.2.840.113549.3.7';

/// Returns every private-key PEM block contained in [text], ignoring
/// certificates and unrelated text around the blocks.
List<String> extractPrivateKeyPemBlocks(String text) {
  final lines = text.split(RegExp(r'\r?\n'));
  final blocks = <String>[];
  StringBuffer? current;
  for (final line in lines) {
    final trimmed = line.trim();
    if (trimmed.startsWith('-----BEGIN ') && trimmed.endsWith('-----')) {
      final type = trimmed.substring(
        '-----BEGIN '.length,
        trimmed.length - '-----'.length,
      );
      if (type.contains('PRIVATE KEY')) {
        current = StringBuffer()..writeln(trimmed);
      } else {
        current = null;
      }
      continue;
    }
    if (trimmed.startsWith('-----END ') && trimmed.endsWith('-----')) {
      if (current != null) {
        current.writeln(trimmed);
        blocks.add(current.toString());
        current = null;
      }
      continue;
    }
    if (current != null) current.writeln(line);
  }
  return blocks;
}

/// Whether a private-key PEM block needs a passphrase.
bool pemKeyIsEncrypted(String block) {
  final pem = SSHPem.decode(block);
  switch (pem.type) {
    case 'OPENSSH PRIVATE KEY':
      return SSHKeyPair.isEncryptedPem(block);
    case 'ENCRYPTED PRIVATE KEY':
      return true;
    case 'PRIVATE KEY':
      return false;
    case 'RSA PRIVATE KEY':
    case 'EC PRIVATE KEY':
      final dek = pem.headers['DEK-Info'];
      final proc = pem.headers['Proc-Type'];
      return (dek != null && dek.trim().isNotEmpty) ||
          (proc != null && proc.toUpperCase().contains('ENCRYPTED'));
    default:
      return false;
  }
}

/// Parses a single private-key PEM block.
///
/// Supports OpenSSH keys, legacy PKCS#1/SEC1 PEM (encrypted or not), PKCS#8
/// `PRIVATE KEY` (RSA, EC P-256/P-384/P-521 and Ed25519) and PBES2-encrypted
/// `ENCRYPTED PRIVATE KEY` (AES-CBC/3DES with PBKDF2).
///
/// Throws [SSHKeyDecryptError] when a passphrase is required or wrong.
List<SSHKeyPair> parsePrivateKeyPem(String block, [String? passphrase]) {
  final pem = SSHPem.decode(block);
  switch (pem.type) {
    case 'OPENSSH PRIVATE KEY':
      return SSHKeyPair.fromPem(block, passphrase);
    case 'PRIVATE KEY':
      return _parsePkcs8PrivateKey(pem.content);
    case 'ENCRYPTED PRIVATE KEY':
      if (passphrase == null) {
        throw SSHKeyDecryptError('Private key is encrypted');
      }
      final decrypted = _decryptPkcs8(pem.content, passphrase);
      return _parsePkcs8PrivateKey(decrypted);
    case 'RSA PRIVATE KEY':
    case 'EC PRIVATE KEY':
      if (pemKeyIsEncrypted(block)) {
        if (passphrase == null) {
          throw SSHKeyDecryptError('Private key is encrypted');
        }
        final decrypted = _decryptLegacyPem(pem, passphrase);
        final clearPem = SSHPem(pem.type, const {}, decrypted).encode(64);
        return SSHKeyPair.fromPem(clearPem);
      }
      return SSHKeyPair.fromPem(block);
    default:
      throw UnsupportedError('Tipo de chave PEM não suportado: ${pem.type}');
  }
}

List<SSHKeyPair> _parsePkcs8PrivateKey(Uint8List der) {
  try {
    final sequence = _asn1Sequence(der);
    if (sequence.elements.length < 3) {
      throw const FormatException('PKCS#8 incompleta');
    }
    final algorithm = sequence.elements[1];
    if (algorithm is! ASN1Sequence || algorithm.elements.isEmpty) {
      throw const FormatException('Algoritmo PKCS#8 inválido');
    }
    final algOid = _asn1Oid(algorithm.elements.first);
    final privateOctets = sequence.elements[2];
    if (privateOctets is! ASN1OctetString) {
      throw const FormatException('Chave privada PKCS#8 inválida');
    }
    final inner = privateOctets.octets;

    switch (algOid) {
      case _oidRsaEncryption:
        final rsaPem = SSHPem('RSA PRIVATE KEY', const {}, inner).encode(64);
        return SSHKeyPair.fromPem(rsaPem);
      case _oidEcPublicKey:
        String? curveOid;
        if (algorithm.elements.length > 1) {
          final params = algorithm.elements[1];
          if (params is ASN1ObjectIdentifier) {
            curveOid = _asn1Oid(params);
          }
        }
        return _parseEcPrivateKey(inner, curveOid);
      case _oidEd25519:
        return _parseEd25519PrivateKey(inner);
      default:
        throw UnsupportedError(
          'Algoritmo de chave PKCS#8 não suportado: $algOid',
        );
    }
  } on SSHKeyDecodeError {
    rethrow;
  } on UnsupportedError {
    rethrow;
  } catch (error) {
    throw SSHKeyDecodeError('Chave PKCS#8 inválida', error);
  }
}

List<SSHKeyPair> _parseEcPrivateKey(
  Uint8List sec1Der,
  String? parameterCurveOid,
) {
  final sequence = _asn1Sequence(sec1Der);
  if (sequence.elements.length < 2) {
    throw const FormatException('Chave EC inválida');
  }
  final privateOctets = sequence.elements[1];
  if (privateOctets is! ASN1OctetString) {
    throw const FormatException('Chave privada EC inválida');
  }
  String? curveOid = parameterCurveOid;
  for (var i = 2; i < sequence.elements.length; i++) {
    final element = sequence.elements[i];
    if (element.tag == 0xA0) {
      final parsed = ASN1Parser(element.valueBytes()).nextObject();
      if (parsed is ASN1ObjectIdentifier) {
        curveOid = _asn1Oid(parsed);
      }
    }
  }
  final curveId = switch (curveOid) {
    _oidCurveP256 => 'nistp256',
    _oidCurveP384 => 'nistp384',
    _oidCurveP521 => 'nistp521',
    _ => null,
  };
  if (curveId == null) {
    throw UnsupportedError(
      'Curva EC não suportada: ${curveOid ?? 'desconhecida'}',
    );
  }
  final d = _bigIntFromBytes(privateOctets.octets);
  final curve = switch (curveId) {
    'nistp256' => ECCurve_secp256r1(),
    'nistp384' => ECCurve_secp384r1(),
    _ => ECCurve_secp521r1(),
  };
  final point = curve.G * d;
  if (point == null) {
    throw SSHKeyDecodeError('Ponto público EC inválido');
  }
  return [OpenSSHEcdsaKeyPair(curveId, point.getEncoded(false), d, '')];
}

List<SSHKeyPair> _parseEd25519PrivateKey(Uint8List inner) {
  Uint8List seed;
  if (inner.length == 32) {
    seed = inner;
  } else {
    final object = ASN1Parser(inner).nextObject();
    if (object is! ASN1OctetString || object.octets.length != 32) {
      throw const FormatException('Chave Ed25519 PKCS#8 inválida');
    }
    seed = object.octets;
  }
  final signing = ed25519.SigningKey.fromSeed(seed);
  final secret = Uint8List.fromList(signing.asTypedList);
  final publicKey = Uint8List.fromList(signing.verifyKey.asTypedList);
  return [OpenSSHEd25519KeyPair(publicKey, secret, '')];
}

Uint8List _decryptPkcs8(Uint8List der, String passphrase) {
  try {
    final sequence = _asn1Sequence(der);
    if (sequence.elements.length < 2) {
      throw const FormatException('PKCS#8 criptografada inválida');
    }
    final algorithm = sequence.elements[0];
    final encrypted = sequence.elements[1];
    if (algorithm is! ASN1Sequence ||
        algorithm.elements.length < 2 ||
        encrypted is! ASN1OctetString) {
      throw const FormatException('PKCS#8 criptografada inválida');
    }
    final schemeOid = _asn1Oid(algorithm.elements.first);
    if (schemeOid != _oidPbes2) {
      throw UnsupportedError(
        'Esquema de criptografia PKCS#8 não suportado: $schemeOid',
      );
    }
    final params = algorithm.elements[1];
    if (params is! ASN1Sequence || params.elements.length < 2) {
      throw const FormatException('Parâmetros PBES2 inválidos');
    }
    final kdf = params.elements[0];
    final enc = params.elements[1];
    if (kdf is! ASN1Sequence ||
        kdf.elements.length < 2 ||
        _asn1Oid(kdf.elements.first) != _oidPbkdf2 ||
        enc is! ASN1Sequence ||
        enc.elements.length < 2) {
      throw const FormatException('Parâmetros PBES2 inválidos');
    }
    final pbkdf2 = kdf.elements[1];
    if (pbkdf2 is! ASN1Sequence || pbkdf2.elements.length < 2) {
      throw const FormatException('Parâmetros PBKDF2 inválidos');
    }
    final saltElement = pbkdf2.elements[0];
    final iterationsElement = pbkdf2.elements[1];
    if (saltElement is! ASN1OctetString || iterationsElement is! ASN1Integer) {
      throw const FormatException('Parâmetros PBKDF2 inválidos');
    }
    final salt = saltElement.octets;
    final iterations = iterationsElement.intValue;
    int? keyLength;
    Digest digest = SHA1Digest();
    var blockSize = 64;
    for (var i = 2; i < pbkdf2.elements.length; i++) {
      final element = pbkdf2.elements[i];
      if (element is ASN1Integer) {
        keyLength = element.intValue;
      } else if (element is ASN1Sequence && element.elements.isNotEmpty) {
        final prfOid = _asn1Oid(element.elements.first);
        final selected = _prf(prfOid);
        if (selected == null) {
          throw UnsupportedError('PRF PBKDF2 não suportado: $prfOid');
        }
        digest = selected.$1;
        blockSize = selected.$2;
      }
    }

    final encOid = _asn1Oid(enc.elements.first);
    final cipherSpec = _pbes2Cipher(encOid);
    if (cipherSpec == null) {
      throw UnsupportedError('Cifra PKCS#8 não suportada: $encOid');
    }
    final ivElement = enc.elements[1];
    if (ivElement is! ASN1OctetString) {
      throw const FormatException('IV PBES2 inválido');
    }
    final iv = ivElement.octets;
    final desiredKeyLength = keyLength ?? cipherSpec.keyLength;
    final derivator = PBKDF2KeyDerivator(HMac(digest, blockSize))
      ..init(Pbkdf2Parameters(salt, iterations, desiredKeyLength));
    final key = derivator.process(Uint8List.fromList(utf8.encode(passphrase)));
    final cipher =
        PaddedBlockCipherImpl(PKCS7Padding(), CBCBlockCipher(cipherSpec.engine))
          ..init(
            false,
            PaddedBlockCipherParameters(
              ParametersWithIV(KeyParameter(key), iv),
              null,
            ),
          );
    final Uint8List plain;
    try {
      plain = cipher.process(encrypted.octets);
    } catch (error) {
      throw SSHKeyDecryptError('Invalid passphrase', error);
    }
    return plain;
  } on SSHKeyDecryptError {
    rethrow;
  } on UnsupportedError {
    rethrow;
  } catch (error) {
    throw SSHKeyDecodeError('PKCS#8 criptografada inválida', error);
  }
}

(Digest, int)? _prf(String oid) {
  switch (oid) {
    case _oidHmacSha1:
      return (SHA1Digest(), 64);
    case _oidHmacSha224:
      return (SHA224Digest(), 64);
    case _oidHmacSha256:
      return (SHA256Digest(), 64);
    case _oidHmacSha384:
      return (SHA384Digest(), 128);
    case _oidHmacSha512:
      return (SHA512Digest(), 128);
    default:
      return null;
  }
}

class _CipherSpec {
  const _CipherSpec(this.engine, this.keyLength);

  final BlockCipher engine;
  final int keyLength;
}

_CipherSpec? _pbes2Cipher(String oid) {
  switch (oid) {
    case _oidAes128Cbc:
      return _CipherSpec(AESEngine(), 16);
    case _oidAes192Cbc:
      return _CipherSpec(AESEngine(), 24);
    case _oidAes256Cbc:
      return _CipherSpec(AESEngine(), 32);
    case _oidDesEde3Cbc:
      return _CipherSpec(DESedeEngine(), 24);
    default:
      return null;
  }
}

Uint8List _decryptLegacyPem(SSHPem pem, String passphrase) {
  try {
    final dekInfo = pem.headers['DEK-Info'];
    if (dekInfo == null) {
      throw const FormatException('DEK-Info ausente');
    }
    final parts = dekInfo.split(',');
    if (parts.length != 2) {
      throw const FormatException('DEK-Info inválido');
    }
    final algorithm = parts[0].trim().toUpperCase();
    final iv = _hexDecode(parts[1].trim());
    final spec = _legacyCipher(algorithm);
    if (spec == null) {
      throw UnsupportedError('Cifra PEM não suportada: $algorithm');
    }
    if (iv.length != spec.ivLength) {
      throw const FormatException('IV PEM inválido');
    }
    final passBytes = Uint8List.fromList(utf8.encode(passphrase));
    final key = _evpBytesToKey(passBytes, iv.sublist(0, 8), spec.keyLength);
    final cipher =
        PaddedBlockCipherImpl(PKCS7Padding(), CBCBlockCipher(spec.engine))
          ..init(
            false,
            PaddedBlockCipherParameters(
              ParametersWithIV(KeyParameter(key), iv),
              null,
            ),
          );
    try {
      return cipher.process(pem.content);
    } catch (error) {
      throw SSHKeyDecryptError('Invalid passphrase', error);
    }
  } on SSHKeyDecryptError {
    rethrow;
  } on UnsupportedError {
    rethrow;
  } catch (error) {
    throw SSHKeyDecodeError('PEM criptografado inválido', error);
  }
}

({BlockCipher engine, int keyLength, int ivLength})? _legacyCipher(
  String algorithm,
) {
  switch (algorithm) {
    case 'AES-128-CBC':
      return (engine: AESEngine(), keyLength: 16, ivLength: 16);
    case 'AES-192-CBC':
      return (engine: AESEngine(), keyLength: 24, ivLength: 16);
    case 'AES-256-CBC':
      return (engine: AESEngine(), keyLength: 32, ivLength: 16);
    case 'DES-EDE3-CBC':
    case 'DES3-CBC':
      return (engine: DESedeEngine(), keyLength: 24, ivLength: 8);
    default:
      return null;
  }
}

Uint8List _evpBytesToKey(Uint8List passphrase, Uint8List salt, int keyLength) {
  final result = BytesBuilder();
  var previous = Uint8List(0);
  while (result.length < keyLength) {
    final digest = MD5Digest();
    digest.update(previous, 0, previous.length);
    digest.update(passphrase, 0, passphrase.length);
    digest.update(salt, 0, salt.length);
    previous = Uint8List(digest.digestSize);
    digest.doFinal(previous, 0);
    result.add(previous);
  }
  return result.takeBytes().sublist(0, keyLength);
}

Uint8List _hexDecode(String value) {
  final clean = value.replaceAll(RegExp(r'\s'), '');
  if (clean.length.isOdd) throw const FormatException('Hex inválido');
  final bytes = Uint8List(clean.length ~/ 2);
  for (var i = 0; i < bytes.length; i++) {
    final byte = int.tryParse(clean.substring(i * 2, i * 2 + 2), radix: 16);
    if (byte == null) throw const FormatException('Hex inválido');
    bytes[i] = byte;
  }
  return bytes;
}

ASN1Sequence _asn1Sequence(Uint8List der) {
  final object = ASN1Parser(der).nextObject();
  if (object is! ASN1Sequence) {
    throw const FormatException('ASN.1: sequência esperada');
  }
  return object;
}

String _asn1Oid(ASN1Object object) {
  if (object is! ASN1ObjectIdentifier) {
    throw const FormatException('ASN.1: OID esperado');
  }
  final identifier = object.identifier;
  if (identifier != null && identifier.isNotEmpty) return identifier;
  return object.oi.join('.');
}

BigInt _bigIntFromBytes(Uint8List bytes) {
  var value = BigInt.zero;
  for (final byte in bytes) {
    value = (value << 8) | BigInt.from(byte);
  }
  return value;
}
