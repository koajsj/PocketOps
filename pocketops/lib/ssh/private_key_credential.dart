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
  if ((pair is OpenSSHRsaKeyPair && pair.n.bitLength < 2048) ||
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
  final bits = rsa.n.bitLength;
  if (rsa.version != BigInt.zero ||
      bits < 2048 ||
      bits > 8192 ||
      rsa.e < BigInt.from(3) ||
      rsa.e.isEven ||
      rsa.e.bitLength > 32 ||
      rsa.d <= BigInt.zero ||
      rsa.d >= rsa.n ||
      rsa.p <= BigInt.one ||
      rsa.q <= BigInt.one ||
      rsa.p >= rsa.n ||
      rsa.q >= rsa.n ||
      rsa.p == rsa.q ||
      rsa.p * rsa.q != rsa.n) {
    throw const FormatException();
  }
  return rsa;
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
