#!/usr/bin/env bash
set -euo pipefail
: "${POCKETOPS_OUTPUT:?}"
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted &&
   "${GITHUB_REPOSITORY:-}" == koajsj/PocketOps && "${GITHUB_REF:-}" == refs/heads/main ]]

# Gradle 9.8 exposes repository status or transport errors without headers.
# Retry only the same locked command, and let deterministic errors win.
retry_dependencies() (
  local log attempt status delay reason
  log=$(mktemp "$RUNNER_TEMP/pocketops-gradle.XXXXXX")
  trap 'rm -f -- "$log"' EXIT
  for attempt in 1 2 3; do
    status=0
    "$@" 2>&1 | tee "$log" || status=$?
    if (( status == 0 )); then
      return 0
    fi
    if grep -Eiq 'checksum (mismatch|failed)|dependency verification failed|lock state|dependency lock|Could not find |Received status code (4([0-1][0-9]|2[0-8]|[3-9][0-9])) from server:' "$log"; then
      printf 'Dependency verification, missing artifact or non-transient repository response.\n' >&2
      return "$status"
    elif grep -Eq 'Received status code 429 from server:' "$log"; then
      reason='dependency repository rate limit (HTTP 429)'
    elif grep -Eq 'Received status code (500|502|503|504) from server:' "$log"; then
      reason='dependency repository HTTP 5xx'
    elif grep -Eq "Could not (GET|HEAD) 'https://" "$log" &&
         grep -Eiq 'UnknownHostException|Temporary failure in name resolution|Connection reset|Read timed out|Connect timed out' "$log"; then
      reason='dependency repository transport failure'
    else
      printf 'Gradle resolution failed without a retryable dependency error.\n' >&2
      return "$status"
    fi
    if (( attempt == 3 )); then
      printf 'Retry budget exhausted after %s attempts (%s).\n' "$attempt" "$reason" >&2
      return "$status"
    fi
    delay=$(( 15 * (1 << (attempt - 1)) + RANDOM % 8 ))
    printf 'Attempt %s failed (%s). Retrying the locked command in %s seconds.\n' "$attempt" "$reason" "$delay" >&2
    sleep "$delay"
  done
)

mkdir -p "$POCKETOPS_OUTPUT"
case "$1" in
  resolve)
    (
      cd pocketops
      git ls-files --error-unmatch pubspec.lock >/dev/null
      flutter pub get --enforce-lockfile
    )
    ;;
  release)
    verification=()
    if [[ "${POCKETOPS_PUBLISH_BETA:-}" == true ]]; then verification+=(--required); fi
    python3 pocketops/ci/gradle-verify.py prepare "$POCKETOPS_OUTPUT" "${verification[@]}"
    (cd pocketops && flutter pub deps --json) > "$POCKETOPS_OUTPUT/pub-dependencies.json"
    cp pocketops/android/app/gradle.lockfile "$POCKETOPS_OUTPUT/gradle.lockfile"
    (
      cd pocketops
      # assembleRelease also records the resolved runtime evidence in this invocation.
      retry_dependencies flutter build apk --release --no-pub \
        --target-platform android-arm64,android-x64
    )
    python3 pocketops/ci/gradle-verify.py record "$POCKETOPS_OUTPUT" "${verification[@]}"
    python3 pocketops/ci/inventory.py "$POCKETOPS_OUTPUT"
    apk=pocketops/build/app/outputs/flutter-apk/app-release.apk
    test -s "$apk"
    cp "$apk" "$POCKETOPS_OUTPUT/app-release-unsigned.apk"
    python3 pocketops/ci/record-apk-inputs.py "$POCKETOPS_OUTPUT/app-release-unsigned.apk" "$POCKETOPS_OUTPUT"
    ;;
  *) exit 2 ;;
esac

git diff --exit-code -- pocketops/pubspec.lock pocketops/android/app/gradle.lockfile
