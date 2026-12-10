import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketops_candidate/platform/credential_vault.dart';
import 'package:pocketops_candidate/profiles/profile_store.dart';
import 'package:pocketops_candidate/ssh/workspace.dart' as ssh;

class ObservedVault extends CredentialVault {
  ObservedVault(this.passwords, this.wrong);
  final Map<String, String> passwords;
  final Profile? wrong;
  final reads = <String>[];
  final generations = <String>{};

  @override
  Future<bool> hasCredential(Profile profile) async => true;

  @override
  Future<Uint8List?> openVerified(Profile profile, String attempt) async {
    reads.add(profile.id);
    generations.add(attempt);
    final password = passwords[profile.id]!;
    return Uint8List.fromList(
      utf8.encode(profile == wrong ? '${password}x' : password),
    );
  }

  @override
  Future<void> cancel(String attempt) async {}
}

class Fixture {
  Fixture(this.directory) : input = File('$directory/input').readAsLinesSync();
  final String directory;
  final List<String> input;
  final store = ProfileStore();
  late final jump = profile('jump', input[0], 22701);
  late final target = profile('target', input[1], 22702);
  List<Profile> get route => [jump, target];
  Map<String, String> get passwords => {jump.id: input[2], target.id: input[3]};

  static Profile profile(String name, String username, int port) {
    return Profile.create(
      name: name,
      host: '127.0.0.1',
      port: port,
      username: username,
      kind: CredentialKind.password,
    );
  }

  String key(String label) => File('$directory/$label-key.pub').readAsStringSync();

  Future<void> trust(Profile profile, String label) => store.confirmTrust(
    endpoint: profile.endpoint,
    key: PublicKeyIdentity.parse(key(label)),
    expectedRevision: store.trustFor(profile.endpoint)?.revision,
  );

  int requests(String hop) => File('$directory/$hop.log')
    .readAsLinesSync()
    .where((line) => line.contains('userauth-request for user '))
    .length;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final directory = Platform.environment['POCKETOPS_SSH_FIXTURE'];
  if (directory == null) {
    throw StateError('GitHub-hosted loopback fixture is required');
  }
  final binding = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const storage = MethodChannel('dev.pocketops.candidate/local');
  late Fixture fixture;

  setUp(() async {
    fixture = Fixture(directory);
    binding.setMockMethodCallHandler(storage, (call) async {
      if (call.method != 'save') throw StateError('Unexpected store method');
      return null;
    });
    await fixture.store.addProfiles(fixture.route);
  });

  tearDown(() => binding.setMockMethodCallHandler(storage, null));

  void scenario(
    String name, {
    String? jumpPin,
    String? targetPin,
    int? wrongHop,
    required ssh.ConnectionState state,
    ssh.ConnectionError? error,
    int? challengedHop,
    bool cancelChecking = false,
    bool cancelChallenge = false,
    required List<int> decryptions,
    required List<bool> serverAuth,
  }) {
    test(name, () async {
      if (jumpPin != null) await fixture.trust(fixture.jump, jumpPin);
      if (targetPin != null) await fixture.trust(fixture.target, targetPin);
      final vault = ObservedVault(fixture.passwords, wrongHop == null ? null : fixture.route[wrongHop]);
      final workspace = ssh.SshWorkspace(fixture.store, vault);
      addTearDown(workspace.dispose);

      var cancelled = false;
      workspace.addListener(() {
        if (cancelChecking && !cancelled && workspace.state == ssh.ConnectionState.checking) {
          cancelled = true;
          workspace.disconnect();
        }
      });
      final before = [fixture.requests('jump'), fixture.requests('target')];
      await workspace.connect(fixture.route);
      expect(workspace.state, state);
      expect(workspace.error, error);
      final challenge = workspace.challenge;
      if (challengedHop != null) {
        expect(challenge?.endpoint, fixture.route[challengedHop].endpoint);
        expect(challenge?.previous != null, (challengedHop == 0 ? jumpPin : targetPin) != null);
        if (cancelChallenge) {
          workspace.dismissChallenge();
          await expectLater(workspace.confirmTrust(challenge!, fixture.key('jump')), throwsFormatException);
          expect(workspace.state, ssh.ConnectionState.idle);
        }
      } else {
        expect(challenge, isNull);
      }
      if (cancelChecking) expect(cancelled, isTrue);

      final observedReads = fixture.route.map((p) => vault.reads.where((id) => id == p.id).length).toList();
      final observedAuth = [
        fixture.requests('jump') - before[0],
        fixture.requests('target') - before[1],
      ];
      expect(observedReads, decryptions);
      // OpenSSH logs the SSH "none" discovery request and one password request.
      expect(observedAuth, serverAuth.map((attempted) => attempted ? 2 : 0).toList());
      expect(vault.generations, hasLength(decryptions.any((count) => count > 0) ? 1 : 0));
      print('$name: vault=$observedReads sshdUserauth=$observedAuth state=${workspace.state.name}');
    });
  }

  scenario('unknown first hop', state: ssh.ConnectionState.trustRequired,
    challengedHop: 0, decryptions: [0, 0], serverAuth: [false, false]);
  scenario('changed first hop', jumpPin: 'stale', state: ssh.ConnectionState.trustRequired,
    challengedHop: 0, decryptions: [0, 0], serverAuth: [false, false]);
  scenario('unknown destination', jumpPin: 'jump', state: ssh.ConnectionState.trustRequired,
    challengedHop: 1, decryptions: [1, 0], serverAuth: [true, false]);
  scenario('changed destination', jumpPin: 'jump', targetPin: 'stale', state: ssh.ConnectionState.trustRequired,
    challengedHop: 1, decryptions: [1, 0], serverAuth: [true, false]);
  scenario('both hops trusted', jumpPin: 'jump', targetPin: 'target', state: ssh.ConnectionState.connected,
    decryptions: [1, 1], serverAuth: [true, true]);
  scenario('wrong first-hop password', jumpPin: 'jump', targetPin: 'target', wrongHop: 0,
    state: ssh.ConnectionState.failed, error: ssh.ConnectionError.authentication,
    decryptions: [1, 0], serverAuth: [true, false]);
  scenario('wrong destination password', jumpPin: 'jump', targetPin: 'target', wrongHop: 1,
    state: ssh.ConnectionState.failed, error: ssh.ConnectionError.authentication,
    decryptions: [1, 1], serverAuth: [true, true]);
  scenario('cancel during host-key checking', jumpPin: 'jump', targetPin: 'target',
    cancelChecking: true, state: ssh.ConnectionState.idle, decryptions: [0, 0], serverAuth: [false, false]);
  scenario('dismiss trust prompt', state: ssh.ConnectionState.trustRequired,
    challengedHop: 0, cancelChallenge: true, decryptions: [0, 0], serverAuth: [false, false]);

  test('approval is one-shot, bound to generation and trust, and never replayed', () async {
    await fixture.trust(fixture.jump, 'jump');
    await fixture.trust(fixture.target, 'target');
    final vault = ObservedVault(fixture.passwords, null);
    final workspace = ssh.SshWorkspace(fixture.store, vault);
    addTearDown(workspace.dispose);
    await workspace.connect(fixture.route);
    final old = workspace.connection!;
    final run = old.createIntent(r'printf x >> "$HOME/replay-count"', source: ssh.CommandSource.draft);
    final writeResult = await old.executeApproved(run, impactConfirmed: true);
    expect(writeResult.outcome, ssh.CommandOutcome.succeeded,
      reason: 'Synthetic command exited with ${writeResult.exitCode}: ${writeResult.output}');
    expect((await old.executeApproved(run, impactConfirmed: true)).outcome, ssh.CommandOutcome.notSubmitted);

    final stale = old.createIntent('pwd', source: ssh.CommandSource.draft);
    await fixture.trust(fixture.target, 'stale');
    expect(old.isActive, isFalse);
    expect((await old.executeApproved(stale, impactConfirmed: true)).outcome, ssh.CommandOutcome.notSubmitted);
    workspace.disconnect();
    await old.closed;
    await workspace.connect(fixture.route);
    expect(workspace.state, ssh.ConnectionState.trustRequired);
    await workspace.confirmTrust(workspace.challenge!, fixture.key('target'));
    await workspace.connect(fixture.route);
    final current = workspace.connection!;
    expect((await current.executeApproved(stale, impactConfirmed: true)).outcome, ssh.CommandOutcome.notSubmitted);
    expect(vault.generations, hasLength(3));
    final read = current.createIntent(r'wc -c < "$HOME/replay-count"', source: ssh.CommandSource.draft);
    final result = await current.executeApproved(read, impactConfirmed: true);
    expect(result.outcome, ssh.CommandOutcome.succeeded);
    expect(result.output.trim(), '1');
  });

  test('expired approval and command timeout do not close independent PTYs', () async {
    await fixture.trust(fixture.jump, 'jump');
    await fixture.trust(fixture.target, 'target');
    final workspace = ssh.SshWorkspace(fixture.store, ObservedVault(fixture.passwords, null));
    addTearDown(workspace.dispose);
    await workspace.connect(fixture.route);
    final connection = workspace.connection!;
    final shells = [await connection.openShell(), await connection.openShell(), await connection.openShell()];
    final expired = connection.createIntent('pwd', source: ssh.CommandSource.draft);
    await Future<void>.delayed(const Duration(seconds: 31));
    expect((await connection.executeApproved(expired, impactConfirmed: true)).outcome,
      ssh.CommandOutcome.notSubmitted);
    final slow = connection.createIntent('sleep 22', source: ssh.CommandSource.draft);
    expect((await connection.executeApproved(slow, impactConfirmed: true)).outcome,
      ssh.CommandOutcome.submittedUnknown);
    expect(connection.terminalCount, 3);
    expect(shells.every((lease) => lease.isActive), isTrue);
    workspace.disconnect();
    await connection.closed;
    expect(shells.every((lease) => !lease.isActive), isTrue);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('SFTP early close and exec EOF preserve the verified transport and PTY', () async {
    await fixture.trust(fixture.jump, 'jump');
    await fixture.trust(fixture.target, 'target');
    final workspace = ssh.SshWorkspace(
      fixture.store,
      ObservedVault(fixture.passwords, null),
    );
    addTearDown(workspace.dispose);
    await workspace.connect(fixture.route);
    final connection = workspace.connection!;
    final pty = await connection.openShell();
    final files = await connection.openFiles();
    try {
      final directory = await files.value.absolute('.');
      var listed = false;
      await for (final batch in files.value.readdir(directory)) {
        expect(batch, isNotEmpty);
        listed = true;
        break;
      }
      expect(listed, isTrue);
      expect((await files.value.stat(directory)).isDirectory, isTrue);
    } finally {
      files.close();
    }

    final command = connection.createIntent('cat', source: ssh.CommandSource.draft);
    final result = await connection.executeApproved(command, impactConfirmed: true);
    expect(result.outcome, ssh.CommandOutcome.succeeded);
    expect(result.output, isEmpty);
    expect(pty.isActive, isTrue);
    workspace.disconnect();
    await connection.closed;
  }, timeout: const Timeout(Duration(minutes: 1)));
}
