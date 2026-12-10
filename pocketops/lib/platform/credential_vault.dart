import 'package:flutter/services.dart';

import '../profiles/profile_store.dart';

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
  Future<Uint8List?> openVerified(Profile profile, String attempt) =>
      _channel.invokeMethod<Uint8List>('openVerified', {
        ..._identity(profile),
        'attempt': attempt,
      });

  Future<void> cancel(String attempt) =>
      _channel.invokeMethod<void>('cancel', attempt);

  Future<void> delete(String profileId) =>
      _channel.invokeMethod<void>('delete', {'id': profileId});
}
