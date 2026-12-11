import 'dart:convert';

import 'package:flutter/services.dart';

import '../profiles/profile_store.dart';

Future<String?> pickPrivateKey() async {
  const local = MethodChannel('dev.pocketops.candidate/local');
  final bytes = await local.invokeMethod<Uint8List>('choosePrivateKey');
  return bytes == null ? null : utf8.decode(bytes);
}

class CredentialVault {
  static const _channel = MethodChannel('dev.pocketops.candidate/vault');

  Map<String, String> _identity(Profile profile) => {
    'id': profile.id,
    'binding': profile.binding,
  };

  Future<bool> save(
    Profile profile,
    Uint8List secret, {
    String? publicKey,
  }) async {
    final cleanupComplete = await _channel.invokeMethod<bool>('save', {
      ..._identity(profile),
      'secret': secret,
      'publicKey': publicKey,
    });
    return cleanupComplete!;
  }

  Future<bool> hasCredential(Profile profile) async =>
      await _channel.invokeMethod<bool>('hasCredential', _identity(profile)) ??
      false;

  Future<PublicKeyIdentity?> publicKey(Profile profile) async {
    final key = await _channel.invokeMethod<String>(
      'publicKey',
      _identity(profile),
    );
    return key == null ? null : PublicKeyIdentity.parse(key);
  }

  // Called exclusively by a verified hop. The attempt is checked again after
  // the platform returns, before any bytes reach authentication.
  Future<Uint8List?> openVerified(Profile profile, String attempt) async {
    final bytes = await _channel.invokeMethod<Uint8List>('openVerified', {
      ..._identity(profile),
      'attempt': attempt,
    });
    // Flutter wraps platform replies in read-only buffers. The caller must
    // own a writable copy so it can wipe the bytes on every exit path.
    return bytes == null ? null : Uint8List.fromList(bytes);
  }

  Future<void> cancel(String attempt) =>
      _channel.invokeMethod<void>('cancel', attempt);

  Future<void> delete(String profileId) =>
      _channel.invokeMethod<void>('delete', {'id': profileId});
}
