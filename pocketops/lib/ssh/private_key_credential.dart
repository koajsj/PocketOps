import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';

import '../profiles/profile_store.dart';

const maxCredentialBytes = 64 * 1024;

String normalizePrivateKey(String input) {
  if (input.length > maxCredentialBytes) throw const FormatException();
  final text = input.replaceAll('\r\n', '\n').trim();
  final newline = text.indexOf('\n');
  if (newline < 0) throw const FormatException();
  final type = switch (text.substring(0, newline)) {
    '-----BEGIN OPENSSH PRIVATE KEY-----' => 'OPENSSH PRIVATE KEY',
    '-----BEGIN RSA PRIVATE KEY-----' => 'RSA PRIVATE KEY',
    '-----BEGIN EC PRIVATE KEY-----' => 'EC PRIVATE KEY',
    _ => throw UnsupportedError('Unsupported private key format'),
  };
  if (!text.endsWith('\n-----END $type-----')) throw const FormatException();
  return text;
}

SSHKeyPair decodePrivateKeyCredential(
  String pem,
  String? passphrase,
  Uint8List? expectedPublicKey,
) {
  final envelope = SSHPem.decode(pem);
  final password = passphrase == null || passphrase.isEmpty ? null : passphrase;
  if (envelope.type == 'OPENSSH PRIVATE KEY') {
    return _decodeOpenSsh(envelope, password, expectedPublicKey);
  }
  final pair = switch (envelope.type) {
    'RSA PRIVATE KEY' ||
    'EC PRIVATE KEY' => _decodeUnencryptedPem(envelope, password),
    _ => throw UnsupportedError('Unsupported private key format'),
  };
  if (expectedPublicKey != null &&
      !listEquals(pair.toPublicKey().encode(), expectedPublicKey)) {
    throw const FormatException();
  }
  return pair;
}

SSHKeyPair _decodeOpenSsh(
  SSHPem envelope,
  String? passphrase,
  Uint8List? expectedPublicKey,
) {
  final pairs = OpenSSHKeyPairs.decode(envelope.content);
  final options = pairs.kdfOptions;
  if (pairs.publicKeys.length != 1 ||
      (expectedPublicKey != null &&
          !listEquals(pairs.publicKeys.single, expectedPublicKey)) ||
      (pairs.isEncrypted &&
          (options is! OpenSSHBcryptKdfOptions ||
              options.rounds < 1 ||
              options.rounds > 64)) ||
      pairs.isEncrypted != (passphrase != null)) {
    throw const FormatException();
  }
  final pair = pairs.getPrivateKeys(passphrase).single;
  if ((pair is OpenSSHRsaKeyPair &&
          !_validRsa(pair.n, pair.e, pair.d, pair.p, pair.q)) ||
      !listEquals(pair.toPublicKey().encode(), pairs.publicKeys.single)) {
    throw const FormatException();
  }
  return pair;
}

SSHKeyPair _decodeUnencryptedPem(SSHPem envelope, String? passphrase) {
  if (envelope.headers.isNotEmpty || passphrase != null) {
    throw const FormatException();
  }
  if (envelope.type == 'EC PRIVATE KEY') {
    if (envelope.content.length > 1024) throw const FormatException();
    return EcKeyPair.decode(envelope).getPrivateKeys();
  }
  if (envelope.content.length > 8192) throw const FormatException();
  final rsa = RsaKeyPair.decode(envelope).getPrivateKeys();
  if (rsa.version != BigInt.zero ||
      !_validRsa(rsa.n, rsa.e, rsa.d, rsa.p, rsa.q)) {
    throw const FormatException();
  }
  return rsa;
}

bool _validRsa(BigInt n, BigInt e, BigInt d, BigInt p, BigInt q) =>
    n.sign > 0 &&
    n.bitLength >= 2048 &&
    n.bitLength <= 8192 &&
    e >= BigInt.from(3) &&
    e.isOdd &&
    e.bitLength <= 32 &&
    d > BigInt.zero &&
    d < n &&
    p > BigInt.one &&
    q > BigInt.one &&
    p < n &&
    q < n &&
    p != q &&
    p * q == n;

/// Signs outside the UI isolate using the stored, authenticated vault record.
Future<Uint8List> signPrivateKeyCredential(
  ({Uint8List secret, Uint8List key, Uint8List data, String type}) input,
) async {
  try {
    final stored = utf8.decode(input.secret);
    // Version 1 also permits the original unbundled OpenSSH PEM.
    final record = stored.startsWith('{')
        ? jsonDecode(stored) as Map<String, dynamic>
        : null;
    final pem = record == null ? stored : record['privateKey'] as String;
    final passphrase = record == null ? null : record['passphrase'] as String?;
    final pair = decodePrivateKeyCredential(pem, passphrase, input.key);
    final signer = pair.signerFor(input.type);
    if (signer == null) throw const FormatException();
    return await signer.sign(input.data);
  } finally {
    input.secret.fillRange(0, input.secret.length, 0);
  }
}

/// Called in a worker isolate on newly entered material before vault rotation.
String? validateNewPrivateKey(
  ({String pem, String passphrase, String publicKey, bool ed25519Only}) input,
) {
  try {
    final supplied = input.publicKey.trim();
    final expected = supplied.isEmpty
        ? null
        : PublicKeyIdentity.parse(supplied);
    final pair = decodePrivateKeyCredential(
      input.pem,
      input.passphrase,
      expected == null ? null : base64.decode(expected.blob),
    );
    if (input.ed25519Only && pair.name != 'ssh-ed25519') return null;
    final blob = base64.encode(pair.toPublicKey().encode());
    final identity = PublicKeyIdentity.parse('${pair.name} $blob');
    if (!OpenSSHKeyPairs.verifyPrivateKey(pair)) return null;
    return '${identity.algorithm} ${identity.blob}';
  } on SSHError {
    return null;
  } on Exception {
    // The Ed25519 backend also uses a plain Exception for a rejected signature.
    return null;
  } on UnsupportedError {
    return null;
  } on ArgumentError {
    return null;
  } on StateError {
    return null;
  }
}
