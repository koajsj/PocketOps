import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

final _idPattern = RegExp(r'^[a-f0-9]{32}$');
final _dnsLabel = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
final _displayControl = RegExp(
  r'[\x00-\x1f\x7f-\x9f\u061c\u200e\u200f\u2028-\u202e\u2066-\u2069]',
);
final _random = Random.secure();
String newId() => List.generate(
  16,
  (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();

enum CredentialKind { password, ed25519, privateKey }

typedef Endpoint = ({String host, int port});

String endpointLabel(Endpoint endpoint) {
  final host = endpoint.host.contains(':')
      ? '[${endpoint.host}]'
      : endpoint.host;
  return '$host:${endpoint.port}';
}

String canonicalHost(String input) {
  var value = input.trim().toLowerCase();
  if (value.startsWith('[') && value.endsWith(']')) {
    value = value.substring(1, value.length - 1);
  }
  if (value.contains('%')) throw const FormatException();
  final ip = InternetAddress.tryParse(value);
  if (ip != null) {
    if (ip.type == InternetAddressType.IPv4) return ip.rawAddress.join('.');
    final bytes = ip.rawAddress;
    return List.generate(
      8,
      (i) => ((bytes[2 * i] << 8) | bytes[2 * i + 1]).toRadixString(16),
    ).join(':');
  }
  final absolute = value.endsWith('.');
  if (absolute) value = value.substring(0, value.length - 1);
  if (value.length > 253 ||
      !value.split('.').every(_dnsLabel.hasMatch) ||
      RegExp(r'^[0-9.]+$').hasMatch(value)) {
    throw const FormatException();
  }
  return absolute ? '$value.' : value;
}

String _label(String value, int max, {bool allowEmpty = false}) {
  final text = value.trim();
  if ((!allowEmpty && text.isEmpty) ||
      text.length > max ||
      _displayControl.hasMatch(text) ||
      utf8.decode(utf8.encode(text)) != text) {
    throw const FormatException();
  }
  return text;
}

class Profile {
  const Profile._(
    this.id,
    this.name,
    this.group,
    this.endpoint,
    this.username,
    this.kind,
  );
  final String id;
  final String name;
  final String group;
  final Endpoint endpoint;
  final String username;
  final CredentialKind kind;

  factory Profile.create({
    String? id,
    required String name,
    String group = '',
    required String host,
    required int port,
    required String username,
    required CredentialKind kind,
  }) {
    if (port < 1 || port > 65535 || (id != null && !_idPattern.hasMatch(id))) {
      throw const FormatException();
    }
    return Profile._(
      id ?? newId(),
      _label(name, 100),
      _label(group, 100, allowEmpty: true),
      (host: canonicalHost(host), port: port),
      _label(username, 128),
      kind,
    );
  }

  factory Profile.fromJson(Map<String, dynamic> row) => Profile.create(
    id: row['id'] as String,
    name: row['name'] as String,
    group: row['group'] as String,
    host: row['host'] as String,
    port: row['port'] as int,
    username: row['username'] as String,
    kind: CredentialKind.values.byName(row['kind'] as String),
  );

  String get targetLabel => '$username@${endpointLabel(endpoint)}';
  String get binding =>
      jsonEncode([id, endpoint.host, endpoint.port, username, kind.name]);
  Object toJson() => {
    'id': id,
    'name': name,
    'group': group,
    'host': endpoint.host,
    'port': endpoint.port,
    'username': username,
    'kind': kind.name,
  };
}

const _hostAlgorithms = {
  'ssh-ed25519',
  'ecdsa-sha2-nistp256',
  'ecdsa-sha2-nistp384',
  'ecdsa-sha2-nistp521',
  'ssh-rsa',
};

class PublicKeyIdentity {
  const PublicKeyIdentity._(this.algorithm, this.blob, this.fingerprint);
  final String algorithm;
  final String blob;
  final String fingerprint;

  // Input is an OpenSSH .pub line, without authorized_keys options.
  factory PublicKeyIdentity.parse(String line) {
    if (line.length > 10000 || line.trim().contains(RegExp(r'[\r\n]'))) {
      throw const FormatException();
    }
    final fields = line.trim().split(RegExp(r'[ \t]+'));
    if (fields.length < 2 || !_hostAlgorithms.contains(fields.first)) {
      throw const FormatException();
    }
    final bytes = base64.decode(fields[1]);
    if (bytes.length < 8 || bytes.length > 4096) throw const FormatException();
    final size = ByteData.sublistView(bytes).getUint32(0);
    if (size < 1 ||
        size > 64 ||
        size + 4 >= bytes.length ||
        utf8.decode(bytes.sublist(4, 4 + size)) != fields.first) {
      throw const FormatException();
    }
    if (fields.first == 'ssh-ed25519' &&
        (bytes.length != 4 + size + 4 + 32 ||
            ByteData.sublistView(bytes).getUint32(4 + size) != 32)) {
      throw const FormatException();
    }
    final fingerprint = base64
        .encode(sha256.convert(bytes).bytes)
        .replaceAll('=', '');
    return PublicKeyIdentity._(
      fields.first,
      base64.encode(bytes),
      'SHA256:$fingerprint',
    );
  }
}

class HostTrust {
  const HostTrust({
    required this.endpoint,
    required this.key,
    required this.revision,
    required this.firstVerified,
    required this.lastVerified,
  });
  final Endpoint endpoint;
  final PublicKeyIdentity key;
  final String revision;
  final DateTime firstVerified;
  final DateTime lastVerified;

  factory HostTrust.fromJson(Map<String, dynamic> row) {
    final key = PublicKeyIdentity.parse(
      '${row['algorithm']} ${row['publicKey']}',
    );
    final revision = row['revision'] as String;
    final port = row['port'] as int;
    if (port < 1 ||
        port > 65535 ||
        !_idPattern.hasMatch(revision) ||
        row['fingerprint'] != key.fingerprint ||
        row['status'] != 'verified' ||
        row['source'] != 'outOfBandPublicKey')
      throw const FormatException();
    return HostTrust(
      endpoint: (host: canonicalHost(row['host'] as String), port: port),
      key: key,
      revision: revision,
      firstVerified: DateTime.fromMillisecondsSinceEpoch(
        row['firstVerified'] as int,
        isUtc: true,
      ),
      lastVerified: DateTime.fromMillisecondsSinceEpoch(
        row['lastVerified'] as int,
        isUtc: true,
      ),
    );
  }

  Object toJson() => {
    'host': endpoint.host,
    'port': endpoint.port,
    'algorithm': key.algorithm,
    'publicKey': key.blob,
    'fingerprint': key.fingerprint,
    'revision': revision,
    'firstVerified': firstVerified.millisecondsSinceEpoch,
    'lastVerified': lastVerified.millisecondsSinceEpoch,
    'status': 'verified',
    'source': 'outOfBandPublicKey',
  };
}

class ProfileStore {
  static const _channel = MethodChannel('dev.pocketops.candidate/local');
  List<Profile> _profiles = const [];
  Map<Endpoint, HostTrust> _trust = const {};
  Map<String, List<String>> _routes = const {};
  Set<String> _pendingCredentialDeletes = const {};
  bool _updating = false;
  bool _requiresReload = false;
  bool get requiresReload => _requiresReload;
  List<Profile> get profiles => _profiles;
  Set<String> get pendingCredentialDeletes => _pendingCredentialDeletes;
  HostTrust? trustFor(Endpoint endpoint) => _trust[endpoint];
  bool contains(Profile profile) =>
      !_requiresReload && _profiles.contains(profile);

  List<Profile> jumpHostsFor(Profile? target) => target == null
      ? const []
      : [
          for (final id in _routes[target.id] ?? const <String>[])
            _profiles.firstWhere((profile) => profile.id == id),
        ];

  Future<void> load() async {
    if (_updating) throw PlatformException(code: 'storage_busy');
    _updating = true;
    _requiresReload = true;
    try {
      final input = await _channel.invokeMethod<String>('load');
      if (input == null) {
        _profiles = const [];
        _trust = const {};
        _routes = const {};
        _pendingCredentialDeletes = const {};
        _requiresReload = false;
        return;
      }
      final object = jsonDecode(input) as Map<String, dynamic>;
      if (object['version'] != 1) throw const FormatException();
      final profiles = (object['profiles'] as List)
          .cast<Map<String, dynamic>>()
          .map(Profile.fromJson)
          .toList();
      final pins = (object['trust'] as List)
          .cast<Map<String, dynamic>>()
          .map(HostTrust.fromJson)
          .toList();
      final pending = (object['pendingCredentialDeletes'] as List? ?? const [])
          .cast<String>()
          .toSet();
      final routes = (object['routes'] as Map<String, dynamic>? ?? const {})
          .map(
            (id, hops) => MapEntry(id, List<String>.unmodifiable(hops as List)),
          );
      final ids = profiles.map((profile) => profile.id).toSet();
      if (profiles.length > 200 ||
          ids.length != profiles.length ||
          profiles.map((profile) => profile.targetLabel).toSet().length !=
              profiles.length ||
          pins.length > 200 ||
          pins.map((pin) => pin.endpoint).toSet().length != pins.length ||
          pending.length > 200 ||
          pending.any((id) => !_idPattern.hasMatch(id) || ids.contains(id))) {
        throw const FormatException();
      }
      final byId = {for (final profile in profiles) profile.id: profile};
      for (final route in routes.entries) {
        final target = byId[route.key];
        if (target == null ||
            route.value.isEmpty ||
            route.value.length > 4 ||
            route.value.any((id) => !byId.containsKey(id)) ||
            {
                  target.endpoint,
                  for (final id in route.value) byId[id]!.endpoint,
                }.length !=
                route.value.length + 1) {
          throw const FormatException();
        }
      }
      _profiles = List.unmodifiable(profiles);
      _trust = Map.unmodifiable({for (final pin in pins) pin.endpoint: pin});
      _pendingCredentialDeletes = Set.unmodifiable(pending);
      _routes = Map.unmodifiable(routes);
      _requiresReload = false;
    } finally {
      _updating = false;
    }
  }

  Future<void> _save(
    List<Profile> profiles,
    Map<Endpoint, HostTrust> trust, {
    Set<String>? pendingCredentialDeletes,
    Map<String, List<String>>? routes,
  }) async {
    if (_requiresReload) throw PlatformException(code: 'storage_unconfirmed');
    if (_updating) throw PlatformException(code: 'storage_busy');
    final pending = pendingCredentialDeletes ?? _pendingCredentialDeletes;
    final selectedRoutes = routes ?? _routes;
    _updating = true;
    try {
      final input = jsonEncode({
        'version': 1,
        'profiles': profiles,
        'trust': trust.values.toList(),
        if (selectedRoutes.isNotEmpty) 'routes': selectedRoutes,
        if (pending.isNotEmpty) 'pendingCredentialDeletes': pending.toList(),
      });
      await _channel.invokeMethod<void>('save', input);
      _profiles = List.unmodifiable(profiles);
      _trust = Map.unmodifiable(trust);
      _pendingCredentialDeletes = Set.unmodifiable(pending);
      _routes = Map.unmodifiable(selectedRoutes);
    } on PlatformException catch (failure) {
      if (failure.code == 'storage_unconfirmed') _requiresReload = true;
      rethrow;
    } finally {
      _updating = false;
    }
  }

  Future<void> addProfiles(
    List<Profile> pending, {
    bool requireNewTrust = false,
  }) {
    if (pending.isEmpty || _profiles.length + pending.length > 200)
      throw const FormatException();
    final targets = {for (final profile in _profiles) profile.targetLabel};
    if (!pending.every((profile) => targets.add(profile.targetLabel)))
      throw const FormatException();
    final imported = requireNewTrust
        ? pending.map((profile) => profile.endpoint).toSet()
        : const <Endpoint>{};
    final trust = Map<Endpoint, HostTrust>.of(_trust)
      ..removeWhere((endpoint, _) => imported.contains(endpoint));
    return _save([..._profiles, ...pending], trust);
  }

  Future<Profile> updateProfile(Profile profile, Profile updated) async {
    if (!contains(profile) ||
        _profiles.any(
          (row) => row != profile && row.targetLabel == updated.targetLabel,
        )) {
      throw const FormatException();
    }
    final changedBinding = updated.binding != profile.binding;
    final routes = {..._routes};
    var pending = _pendingCredentialDeletes;
    if (changedBinding) {
      _requireUnusedHop(profile);
      final hops = jumpHostsFor(profile);
      if (hops.any((hop) => hop.endpoint == updated.endpoint)) {
        throw PlatformException(code: 'route_endpoint_conflict');
      }
      if (pending.length >= 200) {
        throw PlatformException(code: 'credential_cleanup_pending');
      }
      updated = Profile.create(
        name: updated.name,
        group: updated.group,
        host: updated.endpoint.host,
        port: updated.endpoint.port,
        username: updated.username,
        kind: updated.kind,
      );
      final route = routes.remove(profile.id);
      if (route != null) routes[updated.id] = route;
      pending = {...pending, profile.id};
    }
    await _save(
      _profiles.map((row) => identical(row, profile) ? updated : row).toList(),
      _trust,
      routes: routes,
      pendingCredentialDeletes: pending,
    );
    return updated;
  }

  Future<void> saveRoute(Profile target, List<Profile> hops) {
    if (!contains(target) ||
        hops.length > 4 ||
        !hops.every(contains) ||
        {target.endpoint, for (final hop in hops) hop.endpoint}.length !=
            hops.length + 1) {
      throw const FormatException();
    }
    final routes = {..._routes}..remove(target.id);
    if (hops.isNotEmpty) {
      routes[target.id] = List.unmodifiable(hops.map((hop) => hop.id));
    }
    return _save(_profiles, _trust, routes: routes);
  }

  void _requireUnusedHop(Profile profile) {
    if (_routes.values.any((hops) => hops.contains(profile.id))) {
      throw PlatformException(code: 'profile_used_as_jump');
    }
  }

  Future<void> deleteProfile(Profile profile) {
    if (!contains(profile)) throw const FormatException();
    _requireUnusedHop(profile);
    if (_pendingCredentialDeletes.length >= 200) {
      throw PlatformException(code: 'credential_cleanup_pending');
    }
    return _save(
      _profiles.where((row) => row.id != profile.id).toList(),
      _trust,
      routes: {..._routes}..remove(profile.id),
      pendingCredentialDeletes: {..._pendingCredentialDeletes, profile.id},
    );
  }

  Future<void> confirmCredentialDeletes(Set<String> removed) => _save(
    _profiles,
    _trust,
    pendingCredentialDeletes: _pendingCredentialDeletes.difference(removed),
  );

  Set<Endpoint> get unusedTrust {
    final used = {for (final profile in _profiles) profile.endpoint};
    return _trust.keys.toSet().difference(used);
  }

  Future<void> clearUnusedTrust() {
    final unused = unusedTrust;
    final retained = Map<Endpoint, HostTrust>.of(_trust)
      ..removeWhere((endpoint, _) => unused.contains(endpoint));
    return _save(_profiles, retained);
  }

  Future<void> confirmTrust({
    required Endpoint endpoint,
    required PublicKeyIdentity key,
    required String? expectedRevision,
  }) {
    final prior = _trust[endpoint];
    if (prior?.revision != expectedRevision) {
      throw const FormatException();
    }
    if (prior == null && _trust.length >= 200) {
      throw PlatformException(code: 'trust_capacity');
    }
    final now = DateTime.now().toUtc();
    return _save(_profiles, {
      ..._trust,
      endpoint: HostTrust(
        endpoint: endpoint,
        key: key,
        revision: newId(),
        firstVerified: now,
        lastVerified: now,
      ),
    });
  }

  Future<void> markVerified(Map<Endpoint, String> expected) async {
    final now = DateTime.now().toUtc();
    final updated = {..._trust};
    for (final entry in expected.entries) {
      final pin = updated[entry.key];
      if (pin == null || pin.revision != entry.value)
        throw const FormatException();
      updated[entry.key] = HostTrust(
        endpoint: pin.endpoint,
        key: pin.key,
        revision: pin.revision,
        firstVerified: pin.firstVerified,
        lastVerified: now,
      );
    }
    await _save(_profiles, updated);
  }

  Future<List<Profile>?> chooseImport() async {
    final reply = await _channel.invokeMethod<Uint8List>('chooseImport');
    if (reply == null) return null;
    final data = Uint8List.fromList(reply);
    try {
      final root = jsonDecode(utf8.decode(data));
      if (root is! Map<String, dynamic> ||
          root.length != 2 ||
          root['version'] is! int ||
          root['version'] != 1) {
        throw const FormatException();
      }
      final rows = root['hosts'];
      if (rows is! List || rows.isEmpty || rows.length > 200)
        throw const FormatException();
      const keys = {
        'name',
        'group',
        'hostname',
        'port',
        'username',
        'authMethod',
      };
      return rows.indexed.map((entry) {
        final (index, row) = entry;
        if (row is! Map<String, dynamic> ||
            row.length != keys.length ||
            !keys.every(row.containsKey) ||
            row['name'] is! String ||
            row['group'] is! String ||
            row['hostname'] is! String ||
            row['port'] is! int ||
            row['username'] is! String)
          throw ImportRowError(index + 1);
        final kind = switch (row['authMethod']) {
          'PASSWORD' => CredentialKind.password,
          'PRIVATE_KEY' => CredentialKind.privateKey,
          _ => throw ImportRowError(index + 1),
        };
        try {
          return Profile.create(
            name: row['name'],
            group: row['group'],
            host: row['hostname'],
            port: row['port'],
            username: row['username'],
            kind: kind,
          );
        } on FormatException {
          throw ImportRowError(index + 1);
        }
      }).toList();
    } finally {
      data.fillRange(0, data.length, 0);
    }
  }

  Future<bool> exportProfiles() async {
    final bytes = utf8.encode(
      const JsonEncoder.withIndent('  ').convert({
        'version': 1,
        'hosts': [
          for (final profile in _profiles)
            {
              'name': profile.name,
              'group': profile.group,
              'hostname': profile.endpoint.host,
              'port': profile.endpoint.port,
              'username': profile.username,
              'authMethod': profile.kind == CredentialKind.password
                  ? 'PASSWORD'
                  : 'PRIVATE_KEY',
            },
        ],
      }),
    );
    if (_profiles.isEmpty) throw const FormatException();
    if (bytes.length > 256 * 1024) {
      throw PlatformException(code: 'export_size');
    }
    return await _channel.invokeMethod<bool>(
          'exportProfiles',
          Uint8List.fromList(bytes),
        ) ??
        false;
  }
}

class ImportRowError implements Exception {
  const ImportRowError(this.row);
  final int row;
}
