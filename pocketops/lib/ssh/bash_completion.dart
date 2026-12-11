part of 'workspace.dart';

enum CompletionStatus {
  candidates,
  empty,
  unsupported,
  permissionDenied,
  timeout,
  expired,
  failed,
}

class BashCompletion {
  const BashCompletion(this.status, [this.candidates = const []]);
  final CompletionStatus status;
  final List<String> candidates;
}

// Command names and literal paths from a clean Bash. Never load user startup files or
// programmable definitions. Input is sent on stdin, never embedded here.
const _completionCommand = r'''/bin/sh -c '
case "${SHELL##*/}" in bash) ;; *) exit 125;; esac
runner=/usr/bin/timeout
[ -x "$runner" ] || runner=/bin/timeout
[ -x "$runner" ] && [ -x /usr/bin/env ] || exit 125
bash=/bin/bash
[ -x "$bash" ] || bash=/usr/bin/bash
[ -x "$bash" ] || exit 125
exec /usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C "$runner" -k 1 4 "$bash" --noprofile --norc -p -c "$1"
' pocketops-bash '
IFS= builtin read -r kind && IFS= builtin read -r query || exit 125
case "$kind" in
  command)
    [[ "$query" =~ ^[A-Za-z0-9_][A-Za-z0-9_.+-]{0,63}$ ]] || exit 125
    pattern="^[A-Za-z0-9_][A-Za-z0-9_.+-]{0,127}$"
    action=command
    ;;
  path)
    pattern="^(/|\./|\.\./)"
    [[ "$query" =~ $pattern && ! "$query" =~ [[:cntrl:]] && "${#query}" -le 128 ]] || exit 125
    action=file
    ;;
  *) exit 125;;
esac
builtin printf "pocketops-bash-2\n"
count=0
while IFS= builtin read -r item; do
  [[ "$item" =~ $pattern && "$item" == "$query"* && "${#item}" -le 220 ]] || continue
  if [[ "$kind" == path ]]; then
    [[ ! "$item" =~ [[:cntrl:]] ]] || continue
    [[ -e "$item" || -L "$item" ]] || continue
  fi
  builtin printf "%s\n" "$item"
  count=$((count + 1))
  [[ "$count" -lt 32 ]] || break
done < <(builtin compgen -A "$action" -- "$query")
' ''';
final _prefix = RegExp(r'^[a-zA-Z0-9_][a-zA-Z0-9_.+-]{0,63}$');
final _candidate = RegExp(r'^[a-zA-Z0-9_][a-zA-Z0-9_.+-]{0,127}$');
final _path = RegExp(
  r'^(?:/|\./|\.\./)[\p{L}\p{M}\p{N}\p{So}_.+/ -]*$',
  unicode: true,
);

bool isBashLiteralPath(String path, {bool allowSpaces = false}) =>
    _path.matchAsPrefix(path)?.end == path.length &&
    (allowSpaces || !path.contains(' '));

Future<BashCompletion> _completeBash(
  VerifiedConnection connection,
  String prefix,
  bool path,
  Future<void> cancel,
) async {
  const expired = BashCompletion(CompletionStatus.expired);
  if (!connection.isActive) return expired;
  if (path
      ? utf8.encode(prefix).length > 128 ||
            !isBashLiteralPath(prefix, allowSpaces: true)
      : !_prefix.hasMatch(prefix)) {
    return const BashCompletion(CompletionStatus.unsupported);
  }
  if ((connection._channels[_ChannelKind.completion] ?? 0) != 0) {
    return const BashCompletion(CompletionStatus.failed);
  }

  ChannelLease<SSHSession>? lease;
  var cancelled = false;
  cancel.then((_) {
    cancelled = true;
    lease?.close();
  });
  try {
    lease = await connection._open(
      _ChannelKind.completion,
      1,
      () => connection._client.execute(
        _completionCommand,
        canSendExec: () => !cancelled && connection.isActive,
      ),
      (session) {
        session.close();
        return session.done;
      },
    );
    if (cancelled || !lease.isActive || !connection.isActive) return expired;
    final session = lease.value;
    final output = BytesBuilder(copy: false);
    var received = 0;
    Future<void> drain(Stream<Uint8List> stream, {required bool keep}) async {
      await for (final chunk in stream) {
        received += chunk.length;
        if (received > 8192) throw const FormatException();
        if (keep) output.add(chunk);
      }
    }

    final response = Future.wait([
      drain(session.stdout, keep: true),
      drain(session.stderr, keep: false),
      session.done,
    ], eagerError: true);
    session.write(
      Uint8List.fromList(
        utf8.encode('${path ? 'path' : 'command'}\n$prefix\n'),
      ),
    );
    // Keep the session writable until the command acknowledges closure.
    await Future.any<void>([response.then<void>((_) {}), cancel])
        .timeout(const Duration(seconds: 6));
    if (cancelled || !connection.isActive) return expired;
    switch (session.exitCode) {
      case 124:
        return const BashCompletion(CompletionStatus.timeout);
      case 125 || 127:
        return const BashCompletion(CompletionStatus.unsupported);
      case 126:
        return const BashCompletion(CompletionStatus.permissionDenied);
      case 0:
        break;
      default:
        return const BashCompletion(CompletionStatus.failed);
    }
    final frames = utf8.decode(output.takeBytes()).split('\n');
    if (frames.first != 'pocketops-bash-2' ||
        frames.last.isNotEmpty ||
        frames.length > 34) {
      return const BashCompletion(CompletionStatus.failed);
    }
    final names =
        frames
            .skip(1)
            .take(frames.length - 2)
            .where(
              (value) =>
                  value.length <= 220 &&
                  (path
                      ? isBashLiteralPath(value, allowSpaces: true)
                      : _candidate.hasMatch(value)) &&
                  value.startsWith(prefix),
            )
            .toSet()
            .toList()
          ..sort((first, next) {
            if (first == next) return 0;
            if (first == prefix) return -1;
            if (next == prefix) return 1;
            return first.compareTo(next);
          });
    return names.isEmpty
        ? const BashCompletion(CompletionStatus.empty)
        : BashCompletion(CompletionStatus.candidates, List.unmodifiable(names));
  } on TimeoutException {
    return const BashCompletion(CompletionStatus.timeout);
  } on SSHChannelOpenError catch (failure) {
    return BashCompletion(
      failure.code == 1
          ? CompletionStatus.permissionDenied
          : CompletionStatus.failed,
    );
  } on Exception {
    return connection.isActive
        ? const BashCompletion(CompletionStatus.failed)
        : expired;
  } on SSHError {
    return !cancelled && connection.isActive
        ? const BashCompletion(CompletionStatus.failed)
        : expired;
  } finally {
    lease?.close();
  }
}
