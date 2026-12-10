import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../platform/credential_vault.dart';
import '../profiles/profile_store.dart';

part 'command_approval.dart';
part 'bash_completion.dart';
part 'read_only_sftp.dart';
part 'management_probe.dart';

const _dialTimeout = Duration(seconds: 12);
const _channelTimeout = Duration(seconds: 12);
const _hostAlgorithms = SSHAlgorithms(
  // This transport does not negotiate strict KEX. Use AES-GCM or
  // AES-CTR with the standard SHA-2 MACs.
  cipher: [
    SSHCipherType.aes256ctr,
    SSHCipherType.aes192ctr,
    SSHCipherType.aes128ctr,
    SSHCipherType.aes256gcm,
    SSHCipherType.aes128gcm,
  ],
  mac: [SSHMacType.hmacSha256, SSHMacType.hmacSha512],
  hostkey: [
    SSHHostkeyType.ed25519,
    SSHHostkeyType.ecdsa256,
    SSHHostkeyType.ecdsa384,
    SSHHostkeyType.ecdsa521,
    SSHHostkeyType.rsaSha512,
    SSHHostkeyType.rsaSha256,
  ],
  pubkey: [
    SSHPubkeyType.ed25519,
    SSHPubkeyType.ecdsa256,
    SSHPubkeyType.ecdsa384,
    SSHPubkeyType.ecdsa521,
    SSHPubkeyType.rsaSha512,
    SSHPubkeyType.rsaSha256,
  ],
);

enum ConnectionState {
  idle,
  dialing,
  checking,
  authenticating,
  connected,
  trustRequired,
  failed,
}

enum ConnectionError {
  timeout,
  network,
  protocol,
  authentication,
  missingCredential,
  unlockCancelled,
  deviceLock,
  credentialUnavailable,
  channelCleanup,
  localStorage,
}

class TrustChallenge {
  const TrustChallenge._(
    this.endpoint,
    this.algorithm,
    this.fingerprint,
    this.previous,
  );
  final Endpoint endpoint;
  final String algorithm;
  final String fingerprint;
  final HostTrust? previous;
}

class SshWorkspace extends ChangeNotifier {
  SshWorkspace(this._store, this._vault);
  final ProfileStore _store;
  final CredentialVault _vault;
  ConnectionState state = ConnectionState.idle;
  ConnectionError? error;
  TrustChallenge? challenge;
  VerifiedConnection? connection;
  _Attempt? _attempt;
  bool _savingTrust = false;
  bool _disposed = false;
  int? get activeHopNumber => _attempt == null ? null : _attempt!.hopIndex + 1;

  Future<void> connect(List<Profile> route) async {
    if (_attempt != null || _savingTrust) return;
    if (route.isEmpty ||
        route.length > 5 ||
        route.any((profile) => !_store.contains(profile)) ||
        route.map((profile) => profile.endpoint).toSet().length !=
            route.length) {
      throw const FormatException();
    }
    final attempt = _Attempt(List.unmodifiable(route));
    _attempt = attempt;
    challenge = null;
    error = null;
    try {
      for (final (index, profile) in attempt.route.indexed) {
        attempt.hopIndex = index;
        _state(ConnectionState.dialing);
        final publicKey = profile.kind != CredentialKind.password
            ? await attempt.wait(_vault.publicKey(profile))
            : null;
        if (!await attempt.wait(_vault.hasCredential(profile)) ||
            (profile.kind != CredentialKind.password && publicKey == null) ||
            (profile.kind == CredentialKind.ed25519 &&
                publicKey?.algorithm != 'ssh-ed25519')) {
          throw const _ConnectFailure(ConnectionError.missingCredential);
        }
        final SSHSocket socket;
        if (attempt.clients.isEmpty) {
          socket = await attempt.wait(
            SSHSocket.connect(
              profile.endpoint.host,
              profile.endpoint.port,
              timeout: _dialTimeout,
            ).then((socket) {
              if (!attempt.isActive) {
                socket.destroy();
                throw const _Cancelled();
              }
              return socket;
            }),
          );
        } else {
          // Only the immediately previous authenticated hop opens direct-tcpip.
          socket = await attempt.wait(
            attempt.clients.last
                .forwardLocal(profile.endpoint.host, profile.endpoint.port)
                .then((socket) {
                  if (!attempt.isActive) {
                    socket.destroy();
                    throw const _Cancelled();
                  }
                  return socket;
                })
                .timeout(_dialTimeout),
          );
        }
        if (!attempt.isActive) {
          socket.destroy();
          throw const _Cancelled();
        }
        await _authenticateHop(attempt, profile, publicKey, socket);
        attempt.ensureActive();
      }
      // Update timestamps in one transaction without changing any pin revision.
      try {
        await attempt.wait(_store.markVerified(attempt.trustRevisions));
      } on StateError {
        // An earlier cancelled attempt may still be finishing its atomic
        // trust timestamp write when this attempt reaches the same store.
        throw const _ConnectFailure(ConnectionError.localStorage);
      }
      attempt.ensureActive();
      if (!attempt.trustCurrent(_store)) {
        throw const _ConnectFailure(ConnectionError.localStorage);
      }
      if (!attempt.transportsOpen) {
        throw const _ConnectFailure(ConnectionError.network);
      }
      connection = VerifiedConnection._(
        attempt,
        _store,
        () => _fail(attempt, ConnectionError.channelCleanup),
      );
      _state(ConnectionState.connected);
    } on _Cancelled {
      return;
    } on TrustChallenge catch (check) {
      if (_attempt != attempt) return;
      _end(attempt);
      challenge = check;
      _state(ConnectionState.trustRequired);
    } on _ConnectFailure catch (failure) {
      _fail(attempt, failure.error);
    } on TimeoutException {
      _fail(attempt, ConnectionError.timeout);
    } on PlatformException catch (failure) {
      _fail(attempt, _platformError(failure));
    } on SocketException {
      _fail(attempt, ConnectionError.network);
    } on SSHError {
      _fail(attempt, ConnectionError.protocol);
    } on FormatException {
      _fail(attempt, ConnectionError.localStorage);
    } finally {
      if (_attempt == attempt && connection == null) {
        _end(attempt);
        _state(ConnectionState.failed);
      }
    }
  }

  Future<void> _authenticateHop(
    _Attempt attempt,
    Profile profile,
    PublicKeyIdentity? publicKey,
    SSHSocket socket,
  ) async {
    final trust = _store.trustFor(profile.endpoint);
    TrustChallenge? rejected;
    var authorized = false;
    var unlocking = false;
    var passwordRequested = false;
    ConnectionError? credentialError;

    Future<Uint8List?> unlock() async {
      // Re-check the full completed trust prefix and this hop immediately before
      // and after the platform unlock. No first-use or changed-key branch calls it.
      if (!authorized || unlocking || !attempt.canUseRoute(_store)) return null;
      // Distinct RSA algorithms can each request a signature after PK_OK.
      // Permit sequential unlocks within the client's bounded auth attempts.
      unlocking = true;
      try {
        final bytes = await _vault.openVerified(profile, attempt.generation);
        if (!attempt.canUseRoute(_store)) {
          bytes?.fillRange(0, bytes.length, 0);
          return null;
        }
        if (bytes == null) credentialError = ConnectionError.unlockCancelled;
        return bytes;
      } on PlatformException catch (failure) {
        credentialError = _platformError(failure);
        return null;
      } finally {
        unlocking = false;
      }
    }

    final SSHClient client;
    try {
      client = SSHClient(
        socket,
        username: profile.username,
        algorithms: _hostAlgorithms,
        deferAuthentication: true,
        handshakeTimeout: _dialTimeout,
        authTimeout: const Duration(seconds: 45),
        maxAuthAttempts: 4,
        onCheckHostKey: (type, wireFingerprint) {
          if (!attempt.isActive) return SSHHostkeyVerdict.reject;
          final algorithm = switch (type) {
            SSHHostkeyType.rsaSha256 || SSHHostkeyType.rsaSha512 => 'ssh-rsa',
            _ => type.name,
          };
          final fingerprint = utf8.decode(wireFingerprint);
          if (trust?.key.fingerprint == fingerprint &&
              trust?.key.algorithm == algorithm &&
              _store.trustFor(profile.endpoint)?.revision == trust?.revision) {
            return SSHHostkeyVerdict.accept;
          }
          rejected = TrustChallenge._(
            profile.endpoint,
            algorithm,
            fingerprint,
            trust,
          );
          return trust == null
              ? SSHHostkeyVerdict.reject
              : SSHHostkeyVerdict.mismatch;
        },
        onPasswordRequest: publicKey != null
            ? null
            : () async {
                // A rejected password must not trigger another device prompt
                // or another submission of the same stored credential.
                if (passwordRequested) return null;
                passwordRequested = true;
                final bytes = await unlock();
                if (bytes == null) return null;
                try {
                  if (!attempt.isActive) return null;
                  return utf8.decode(bytes);
                } on FormatException {
                  credentialError = ConnectionError.credentialUnavailable;
                  return null;
                } finally {
                  bytes.fillRange(0, bytes.length, 0);
                }
              },
        signers: publicKey == null
            ? null
            : [
                for (final algorithm
                    in publicKey.algorithm == 'ssh-rsa'
                        ? ['rsa-sha2-512', 'rsa-sha2-256']
                        : [publicKey.algorithm])
                  _VaultSigner(publicKey, algorithm, unlock, () {
                    credentialError ??= ConnectionError.credentialUnavailable;
                  }),
              ],
      );
    } catch (_) {
      socket.destroy();
      rethrow;
    }
    attempt.clients.add(client);
    // Once listeners can cancel, the attempt already owns the transport.
    _state(ConnectionState.checking);
    try {
      await attempt.wait(client.hostVerified.timeout(_dialTimeout));
    } on SSHError {
      if (rejected case final observed?) throw observed;
      rethrow;
    }
    attempt.ensureActive();
    if (trust == null ||
        _store.trustFor(profile.endpoint)?.revision != trust.revision) {
      throw const _ConnectFailure(ConnectionError.protocol);
    }
    attempt.trustRevisions[profile.endpoint] = trust.revision;
    if (!attempt.trustCurrent(_store))
      throw const _ConnectFailure(ConnectionError.protocol);
    authorized = true;
    try {
      _state(ConnectionState.authenticating);
      attempt.ensureActive();
      if (!attempt.transportsOpen) {
        throw const _ConnectFailure(ConnectionError.network);
      }
      if (!attempt.trustCurrent(_store)) {
        throw const _ConnectFailure(ConnectionError.protocol);
      }
      client.authenticate();
      await attempt.wait(
        client.authenticated.timeout(const Duration(seconds: 45)),
      );
    } on SSHError {
      throw _ConnectFailure(credentialError ?? ConnectionError.authentication);
    } finally {
      authorized = false;
    }
    attempt.ensureActive();
    if (client.isClosed) throw const _ConnectFailure(ConnectionError.network);
    unawaited(
      client.done.then(
        (_) => _fail(attempt, ConnectionError.network),
        onError: (Object _) => _fail(attempt, ConnectionError.network),
      ),
    );
  }

  Future<void> confirmTrust(
    TrustChallenge observed,
    String independentKey,
  ) async {
    if (!identical(challenge, observed) || _attempt != null || _savingTrust) {
      throw const FormatException();
    }
    final key = PublicKeyIdentity.parse(independentKey);
    if (key.algorithm != observed.algorithm ||
        key.fingerprint != observed.fingerprint) {
      throw const FormatException();
    }
    _savingTrust = true;
    try {
      await _store.confirmTrust(
        endpoint: observed.endpoint,
        key: key,
        expectedRevision: observed.previous?.revision,
      );
      if (!_disposed) {
        challenge = null;
        _state(ConnectionState.idle);
      }
    } finally {
      _savingTrust = false;
    }
  }

  void dismissChallenge() {
    if (challenge == null) return;
    challenge = null;
    _state(ConnectionState.idle);
  }

  void disconnect() {
    final attempt = _attempt;
    if (attempt != null) _end(attempt);
    challenge = null;
    error = null;
    _state(ConnectionState.idle);
  }

  void _fail(_Attempt attempt, ConnectionError failure) {
    if (_attempt != attempt) return;
    _end(attempt);
    error = failure;
    _state(ConnectionState.failed);
  }

  void _end(_Attempt attempt) {
    _attempt = null;
    connection?._invalidate();
    connection = null;
    attempt.close();
    _vault.cancel(attempt.generation).ignore();
  }

  void _state(ConnectionState next) {
    state = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    final attempt = _attempt;
    if (attempt != null) _end(attempt);
    super.dispose();
  }
}

ConnectionError _platformError(PlatformException failure) =>
    switch (failure.code) {
      'device_lock' => ConnectionError.deviceLock,
      'cancelled' => ConnectionError.unlockCancelled,
      'missing_credential' => ConnectionError.missingCredential,
      'credential_unavailable' ||
      'device_locked' => ConnectionError.credentialUnavailable,
      _ => ConnectionError.localStorage,
    };

class _ConnectFailure implements Exception {
  const _ConnectFailure(this.error);
  final ConnectionError error;
}

class _Cancelled implements Exception {
  const _Cancelled();
}

class _Attempt {
  _Attempt(this.route);
  final List<Profile> route;
  int hopIndex = 0;
  final String generation = newId();
  final clients = <SSHClient>[];
  final trustRevisions = <Endpoint, String>{};
  final _closed = Completer<void>();
  final _waiting = <VoidCallback>{};
  bool get isActive => !_closed.isCompleted;
  bool get transportsOpen => clients.every((client) => !client.isClosed);

  bool canUseRoute(ProfileStore store) =>
      isActive && transportsOpen && trustCurrent(store);

  void ensureActive() {
    if (!isActive) throw const _Cancelled();
  }

  bool trustCurrent(ProfileStore store) =>
      route.every(store.contains) &&
      trustRevisions.entries.every(
        (e) => store.trustFor(e.key)?.revision == e.value,
      );

  Future<T> wait<T>(Future<T> pending) {
    if (!isActive) {
      pending.ignore();
      return Future.error(const _Cancelled());
    }
    final result = Completer<T>();
    void cancel() => result.completeError(const _Cancelled());
    _waiting.add(cancel);
    pending.then(
      (value) {
        if (_waiting.remove(cancel)) result.complete(value);
      },
      onError: (Object failure, StackTrace stack) {
        if (_waiting.remove(cancel)) result.completeError(failure, stack);
      },
    );
    return result.future;
  }

  void close() {
    if (!isActive) return;
    _closed.complete();
    for (final cancel in _waiting) {
      cancel();
    }
    _waiting.clear();
    for (final client in clients.reversed) {
      client.close();
    }
    clients.clear();
  }
}

class _VaultSigner implements SSHSigner {
  _VaultSigner(PublicKeyIdentity key, this.type, this._unlock, this._invalid)
    : publicKey = base64.decode(key.blob).asUnmodifiableView();
  final Future<Uint8List?> Function() _unlock;
  final VoidCallback _invalid;
  @override
  final String type;
  @override
  final Uint8List publicKey;

  @override
  Future<Uint8List> sign(Uint8List data) async {
    final bytes = await _unlock();
    if (bytes == null) throw const _Cancelled();
    try {
      final stored = utf8.decode(bytes);
      // Legacy entries contain the raw PEM. New entries bundle the PEM and
      // optional passphrase inside the same Keystore-encrypted credential.
      final record = stored.startsWith('{')
          ? jsonDecode(stored) as Map<String, dynamic>
          : null;
      final pem = record == null ? stored : record['privateKey'] as String;
      final passphrase = record == null
          ? null
          : record['passphrase'] as String?;
      if (!pem.startsWith('-----BEGIN OPENSSH PRIVATE KEY-----')) {
        throw const FormatException();
      }
      final encoded = SSHPem.decode(pem);
      final keyData = OpenSSHKeyPairs.decode(encoded.content);
      final options = keyData.kdfOptions;
      if (keyData.publicKeys.length != 1 ||
          (keyData.isEncrypted &&
              (options is! OpenSSHBcryptKdfOptions ||
                  options.rounds < 1 ||
                  options.rounds > 64))) {
        throw const FormatException();
      }
      final encrypted = keyData.isEncrypted;
      if (encrypted != (passphrase != null && passphrase.isNotEmpty)) {
        throw const FormatException();
      }
      final pair = SSHKeyPair.fromPem(
        pem,
        encrypted ? passphrase : null,
      ).single;
      if (pair is OpenSSHRsaKeyPair && pair.n.bitLength < 2048)
        throw const FormatException();
      final signer = pair.signerFor(type);
      if (signer == null || !listEquals(signer.publicKey, publicKey))
        throw const FormatException();
      return await signer.sign(data);
    } on FormatException {
      _invalid();
      throw const _ConnectFailure(ConnectionError.credentialUnavailable);
    } on SSHError {
      _invalid();
      throw const _ConnectFailure(ConnectionError.credentialUnavailable);
    } on UnsupportedError {
      _invalid();
      throw const _ConnectFailure(ConnectionError.credentialUnavailable);
    } on ArgumentError {
      _invalid();
      throw const _ConnectFailure(ConnectionError.credentialUnavailable);
    } on StateError {
      _invalid();
      throw const _ConnectFailure(ConnectionError.credentialUnavailable);
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }
}

class ChannelLease<T> {
  ChannelLease._(this.value, this._close);
  final T value;
  final VoidCallback _close;
  bool _active = true;
  bool get isActive => _active;

  void close() {
    if (!_active) return;
    _active = false;
    _close();
  }
}

enum _ChannelKind { shell, files, command, completion }

class VerifiedConnection {
  VerifiedConnection._(this._attempt, this._store, this._transportUnsafe)
    : _client = _attempt.clients.last;

  final _Attempt _attempt;
  final ProfileStore _store;
  final SSHClient _client;
  final VoidCallback _transportUnsafe;
  final _channels = <_ChannelKind, int>{};
  final _leases = <VoidCallback>{};
  CommandIntent? _pending;
  int _approvalRevision = 0;

  bool get isActive => _attempt.canUseRoute(_store);
  Future<void> get closed => _attempt._closed.future;
  String get targetLabel => _attempt.route.last.targetLabel;
  int get terminalCount => _channels[_ChannelKind.shell] ?? 0;
  bool get fileChannelInUse => (_channels[_ChannelKind.files] ?? 0) > 0;
  List<String> get routeLabels =>
      List.unmodifiable(_attempt.route.map((profile) => profile.targetLabel));

  Future<ChannelLease<SSHSession>> openShell({
    int columns = 80,
    int rows = 24,
  }) => _open(
    _ChannelKind.shell,
    3,
    () => _client.shell(
      pty: SSHPtyConfig(type: 'xterm-256color', width: columns, height: rows),
    ),
    (session) {
      session.close();
      return session.done;
    },
  );

  Future<ChannelLease<ReadOnlySftpChannel>> openFiles() =>
      _open(_ChannelKind.files, 1, () async {
        final sftp = await _client.sftp();
        sftp.handshake.ignore();
        return ReadOnlySftpChannel._(sftp);
      }, (files) => files._client.close());

  Future<ChannelLease<T>> _open<T>(
    _ChannelKind kind,
    int limit,
    Future<T> Function() create,
    Future<void> Function(T) dispose,
  ) async {
    if (!isActive || (_channels[kind] ?? 0) >= limit) throw const _Cancelled();
    _channels[kind] = (_channels[kind] ?? 0) + 1;

    final T value;
    try {
      value = await _attempt
          .wait(
            create().then((value) {
              if (!isActive) {
                dispose(value).ignore();
                throw const _Cancelled();
              }
              return value;
            }),
          )
          .timeout(_channelTimeout);
      if (!isActive) {
        dispose(value).ignore();
        throw const _Cancelled();
      }
    } on TimeoutException {
      // No cancellable handle exists for a pending channel OPEN/request.
      if (isActive) _transportUnsafe();
      _release(kind);
      rethrow;
    } on SSHChannelRequestError catch (failure) {
      // Other request paths may initiate close without awaiting the peer.
      if (!failure.channelClosed && isActive) _transportUnsafe();
      _release(kind);
      rethrow;
    } catch (_) {
      _release(kind);
      rethrow;
    }

    late final ChannelLease<T> lease;
    lease = ChannelLease._(value, () {
      _leases.remove(lease.close);
      unawaited(
        Future.sync(() => dispose(value))
            .timeout(_channelTimeout)
            .then(
              (_) {
                _release(kind);
              },
              onError: (Object _) {
                _release(kind);
                if (isActive) _transportUnsafe();
              },
            ),
      );
    });
    _leases.add(lease.close);
    return lease;
  }

  void _release(_ChannelKind kind) {
    _channels[kind] = _channels[kind]! - 1;
  }

  void _invalidate() {
    revokeApproval();
    for (final close in _leases.toList()) {
      close();
    }
  }

  CommandIntent createIntent(String command, {required CommandSource source}) =>
      _prepareCommand(this, command, source);

  Future<BashCompletion> completeBash(
    String prefix, {
    required bool path,
    required Future<void> cancel,
  }) => _completeBash(this, prefix, path, cancel);

  void revokeApproval() {
    _pending = null;
    _approvalRevision++;
  }

  Future<CommandResult> executeApproved(
    CommandIntent intent, {
    required bool impactConfirmed,
  }) => _executeCommand(this, intent, impactConfirmed);
}
