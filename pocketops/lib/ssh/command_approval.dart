part of 'workspace.dart';

enum CommandSource { template, draft }

enum CommandRisk { readOnly, modifying, high, destructive }

enum CommandOutcome { notSubmitted, submittedUnknown, succeeded, failed }

enum _CaptureStop { none, outputLimit, timeout, cancelled }

class CommandIntent {
  CommandIntent._({
    required this.serverId,
    required this.profileId,
    required this.endpoint,
    required this.username,
    required this.routeIdentity,
    required this.trustRevisions,
    required this.generation,
    required this.command,
    required this.source,
    required this.risk,
    required this.createdAt,
    required this.expiresAt,
    required this.approvalId,
  }) : _age = Stopwatch()..start();

  final String serverId;
  final String profileId;
  final Endpoint endpoint;
  final String username;
  final List<String> routeIdentity;
  final List<String> trustRevisions;
  final String generation;
  final String command;
  final CommandSource source;
  final CommandRisk risk;
  bool get highRisk =>
      risk == CommandRisk.high || risk == CommandRisk.destructive;
  final DateTime createdAt;
  final DateTime expiresAt;
  final String approvalId;
  final Stopwatch _age;

  static const _lifetime = Duration(seconds: 30);

  bool get _isFresh => remainingSeconds > 0;

  String get targetLabel => '$username@${endpointLabel(endpoint)}';

  int get remainingSeconds {
    final monotonic = _lifetime - _age.elapsed;
    final wall = expiresAt.difference(DateTime.now().toUtc());
    final remaining = monotonic < wall ? monotonic : wall;
    if (remaining <= Duration.zero) return 0;
    return (remaining.inMicroseconds - 1) ~/ Duration.microsecondsPerSecond + 1;
  }
}

class CommandResult {
  const CommandResult(this.outcome, {this.output = '', this.exitCode});
  final CommandOutcome outcome;
  final String output;
  final int? exitCode;
}

// Only these exact single commands receive the low-impact presentation.
// Templates given by a caller are not proof of read-only semantics.
const _readOnly = {
  'pwd',
  'ls',
  'ls -l',
  'ls -la',
  'uptime',
  'uname -a',
  'df -h',
  'free -m',
};
final _simpleChange = RegExp(r'^(mkdir|touch) [A-Za-z0-9_./]+$');
final _destructive = RegExp(
  r'(^|[ ;&|])(?:rm|rmdir|shred|wipefs|mkfs(?:\.[a-z0-9]+)?|dd|dropdb|blkdiscard)(?:[ ]|$)',
);

CommandRisk _commandRisk(String command) {
  if (_readOnly.contains(command)) return CommandRisk.readOnly;
  if (_destructive.hasMatch(command)) return CommandRisk.destructive;
  if (_simpleChange.hasMatch(command)) return CommandRisk.modifying;
  return CommandRisk.high;
}

final _unsafeText = RegExp(
  r'[\x00-\x1f\x7f-\x9f\u061c\u200e\u200f\u2028-\u202e\u2066-\u2069]',
);

CommandIntent _prepareCommand(
  VerifiedConnection connection,
  String command,
  CommandSource source,
) {
  connection.revokeApproval();
  if (!connection.isActive ||
      command.trim().isEmpty ||
      command.length > 4096 ||
      _unsafeText.hasMatch(command) ||
      utf8.decode(utf8.encode(command)) != command) {
    throw const FormatException();
  }
  final attempt = connection._attempt;
  final profile = attempt.route.last;
  final now = DateTime.now().toUtc();
  return connection._pending = CommandIntent._(
    serverId: profile.id,
    profileId: profile.id,
    endpoint: profile.endpoint,
    username: profile.username,
    routeIdentity: List.unmodifiable(attempt.route.map((p) => p.binding)),
    trustRevisions: List.unmodifiable(
      attempt.route.map((p) => attempt.trustRevisions[p.endpoint]!),
    ),
    generation: attempt.generation,
    command: command,
    source: source,
    risk: _commandRisk(command),
    createdAt: now,
    expiresAt: now.add(CommandIntent._lifetime),
    approvalId: newId(),
  );
}

Future<CommandResult> _executeCommand(
  VerifiedConnection connection,
  CommandIntent intent,
) async {
  const notSubmitted = CommandResult(CommandOutcome.notSubmitted);
  final attempt = connection._attempt;
  final profile = attempt.route.last;
  if (!identical(connection._pending, intent) || !connection._approvalGranted) {
    return notSubmitted;
  }
  connection.revokeApproval();
  final approvalRevision = connection._approvalRevision;
  if (!connection.isActive ||
      !intent._isFresh ||
      profile.id != intent.profileId ||
      profile.id != intent.serverId ||
      profile.endpoint != intent.endpoint ||
      profile.username != intent.username ||
      intent.generation != attempt.generation ||
      !listEquals(
        intent.routeIdentity,
        attempt.route.map((p) => p.binding).toList(),
      ) ||
      !listEquals(
        intent.trustRevisions,
        attempt.route.map((p) => attempt.trustRevisions[p.endpoint]).toList(),
      ) ||
      (connection._channels[_ChannelKind.command] ?? 0) != 0)
    return notSubmitted;

  final capture = await _captureExec(
    connection,
    intent.command,
    approvedForDispatch: () =>
        intent._isFresh && connection._approvalRevision == approvalRevision,
  );
  return capture.result;
}

Future<({CommandResult result, _CaptureStop stop, String stderr})> _captureExec(
  VerifiedConnection connection,
  String command, {
  Future<void>? cancel,
  bool Function()? approvedForDispatch,
  bool separateStderr = false,
}) async {
  const notSubmitted = CommandResult(CommandOutcome.notSubmitted);
  const unknown = CommandResult(CommandOutcome.submittedUnknown);
  var cancelled = false;
  ChannelLease<SSHSession>? activeLease;
  cancel?.then((_) {
    cancelled = true;
    activeLease?.close();
  });
  var submissionStarted = false;
  final ChannelLease<SSHSession> lease;
  try {
    lease = await connection._open(
      _ChannelKind.command,
      1,
      () => connection._client.execute(
        command,
        canSendExec: () {
          if (cancelled ||
              !connection.isActive ||
              !(approvedForDispatch?.call() ?? true)) {
            return false;
          }
          submissionStarted = true;
          return true;
        },
      ),
      (session) {
        session.close();
        return session.done;
      },
    );
  } on SSHChannelOpenError {
    return (result: notSubmitted, stop: _CaptureStop.none, stderr: '');
  } on SSHChannelRequestError {
    return (
      result: notSubmitted,
      stop: cancelled ? _CaptureStop.cancelled : _CaptureStop.none,
      stderr: '',
    );
  } on Exception {
    return (
      result: submissionStarted ? unknown : notSubmitted,
      stop: _CaptureStop.none,
      stderr: '',
    );
  } on SSHError {
    return (
      result: submissionStarted ? unknown : notSubmitted,
      stop: _CaptureStop.none,
      stderr: '',
    );
  }

  activeLease = lease;
  if (cancelled) {
    lease.close();
    return (result: unknown, stop: _CaptureStop.cancelled, stderr: '');
  }
  final bytes = BytesBuilder(copy: false);
  final errors = BytesBuilder(copy: false);
  final session = lease.value;
  // The approval surface supplies no stdin. Send EOF without closing the
  // output side, so a command that reads stdin can finish.
  session.stdin.close().ignore();
  const limit = 32 * 1024;
  var truncated = false;
  Future<void> drain(Stream<Uint8List> stream, BytesBuilder target) async {
    await for (final chunk in stream) {
      if (!lease.isActive) break;
      final remaining = limit - bytes.length - errors.length;
      if (chunk.length > remaining) {
        if (remaining > 0)
          target.add(Uint8List.sublistView(chunk, 0, remaining));
        truncated = true;
        lease.close();
        break;
      }
      target.add(chunk);
    }
  }

  try {
    final done = Future.wait([
      drain(session.stdout, bytes),
      drain(session.stderr, separateStderr ? errors : bytes),
      session.done,
    ], eagerError: true);
    await (cancel == null
            ? done
            : Future.any<void>([done.then<void>((_) {}), cancel]))
        .timeout(const Duration(seconds: 20));
    if (cancelled)
      return (result: unknown, stop: _CaptureStop.cancelled, stderr: '');
    if (truncated)
      return (
        result: separateStderr
            ? CommandResult(
                CommandOutcome.submittedUnknown,
                output: utf8.decode(bytes.takeBytes(), allowMalformed: true),
              )
            : unknown,
        stop: _CaptureStop.outputLimit,
        stderr: '',
      );
    if (!connection.isActive)
      return (result: unknown, stop: _CaptureStop.none, stderr: '');
    final exit = session.exitCode;
    final outcome = switch (exit) {
      null =>
        session.exitSignal == null
            ? CommandOutcome.submittedUnknown
            : CommandOutcome.failed,
      0 => CommandOutcome.succeeded,
      _ => CommandOutcome.failed,
    };
    return (
      result: CommandResult(
        outcome,
        output: utf8.decode(bytes.takeBytes(), allowMalformed: true),
        exitCode: exit,
      ),
      stop: _CaptureStop.none,
      stderr: utf8.decode(errors.takeBytes(), allowMalformed: true),
    );
  } on TimeoutException {
    return (result: unknown, stop: _CaptureStop.timeout, stderr: '');
  } on Exception {
    return (result: unknown, stop: _CaptureStop.none, stderr: '');
  } on SSHError {
    return (result: unknown, stop: _CaptureStop.none, stderr: '');
  } finally {
    activeLease = null;
    lease.close();
  }
}
