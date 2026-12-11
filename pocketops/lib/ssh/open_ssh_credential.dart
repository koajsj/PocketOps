import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';

SSHKeyPair decodeOpenSshCredential(
  String pem,
  String? passphrase,
  Uint8List expectedPublicKey,
) {
  if (!pem.startsWith('-----BEGIN OPENSSH PRIVATE KEY-----')) {
    throw const FormatException();
  }
  final pairs = OpenSSHKeyPairs.decode(SSHPem.decode(pem).content);
  final options = pairs.kdfOptions;
  if (pairs.publicKeys.length != 1 ||
      !listEquals(pairs.publicKeys.single, expectedPublicKey) ||
      (pairs.isEncrypted &&
          (options is! OpenSSHBcryptKdfOptions ||
              options.rounds < 1 ||
              options.rounds > 64)) ||
      pairs.isEncrypted != (passphrase != null && passphrase.isNotEmpty)) {
    throw const FormatException();
  }
  final pair = pairs
      .getPrivateKeys(pairs.isEncrypted ? passphrase : null)
      .single;
  if ((pair is OpenSSHRsaKeyPair && pair.n.bitLength < 2048) ||
      !listEquals(pair.toPublicKey().encode(), expectedPublicKey)) {
    throw const FormatException();
  }
  return pair;
}

/// Called in a worker isolate on newly entered material before vault rotation.
bool validateNewPrivateKey(
  ({String pem, String passphrase, String publicBlob}) input,
) {
  try {
    final pair = decodeOpenSshCredential(
      input.pem,
      input.passphrase,
      base64.decode(input.publicBlob),
    );
    return OpenSSHKeyPairs.verifyPrivateKey(pair);
  } on SSHError {
    return false;
  } on Exception {
    // The Ed25519 backend also uses a plain Exception for a rejected signature.
    return false;
  } on UnsupportedError {
    return false;
  } on ArgumentError {
    return false;
  } on StateError {
    return false;
  }
}
