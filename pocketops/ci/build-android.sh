#!/usr/bin/env bash
set -euo pipefail
: "${POCKETOPS_OUTPUT:?}"
mode=$1
options=(--no-pub --target-platform android-arm64,android-x64)
case "$mode" in
  resolve|evidence) ;;
  debug) [[ "$GITHUB_REF" == refs/heads/main ]] ;;
  release|preview)
    if [[ "$mode" == release && "$GITHUB_REF_TYPE" == tag ]]; then
      [[ "$GITHUB_REF_NAME" =~ ^flutter-v([0-9]+\.[0-9]+\.[0-9]+-beta\.[1-9][0-9]*)$ ]]
      version=${BASH_REMATCH[1]}
    else
      [[ "$GITHUB_REF" == refs/heads/main ]]
      if [[ "$mode" == preview ]]; then
        [[ "$GITHUB_EVENT_NAME" == workflow_dispatch ]]
      else
        [[ "${POCKETOPS_BETA_REHEARSAL:-}" == true ]]
      fi
      package_version=$(awk '/^version:/ {print $2}' pocketops/pubspec.yaml)
      version="${package_version%+*}-beta.1"
    fi
    options+=(--build-name "$version")
    ;;
  *) exit 2 ;;
esac

# Gradle 9.8 exposes repository status or transport errors without headers.
# Retry only the same locked command, and let deterministic errors win.
retry_dependencies() (
  local logs attempt status delay reason
  logs=$(mktemp -d "$RUNNER_TEMP/pocketops-dependency.XXXXXX")
  trap 'rm -rf -- "$logs"' EXIT
  for attempt in 1 2 3; do
    status=0
    "$@" > "$logs/stdout" 2> "$logs/stderr" || status=$?
    cat "$logs/stderr" >&2
    if (( status == 0 )); then
      cat "$logs/stdout"
      return 0
    fi
    cat "$logs/stdout" >&2
    if grep -Eiq 'checksum (mismatch|failed)|dependency verification failed|Could not find |Received status code (4([0-1][0-9]|2[0-8]|[3-9][0-9])) from server:' "$logs/stdout" "$logs/stderr"; then
      printf 'Dependency verification, missing artifact or non-transient repository response.\n' >&2
      return "$status"
    elif grep -Eq 'Received status code 429 from server:' "$logs/stdout" "$logs/stderr"; then
      reason='dependency repository rate limit (HTTP 429)'
    elif grep -Eq 'Received status code (500|502|503|504) from server:' "$logs/stdout" "$logs/stderr"; then
      reason='dependency repository HTTP 5xx'
    elif grep -Eq "Could not (GET|HEAD) 'https://" "$logs/stdout" "$logs/stderr" &&
         grep -Eiq 'UnknownHostException|Temporary failure in name resolution|Connection reset|Read timed out|Connect timed out' "$logs/stdout" "$logs/stderr"; then
      reason='dependency repository transport failure'
    else
      printf 'Build failed without a retryable dependency error.\n' >&2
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
case "$mode" in
  resolve)
    (
      cd pocketops
      git ls-files --error-unmatch pubspec.lock >/dev/null
      flutter pub get --enforce-lockfile
    )
    ;;
  evidence)
    (cd pocketops && flutter pub deps --json) > "$POCKETOPS_OUTPUT/pub-dependencies.json"
    gradle=(./gradlew --daemon --console=plain -Ptarget-platform=android-arm64,android-x64)
    cp pocketops/android/app/gradle.lockfile "$POCKETOPS_OUTPUT/gradle.lockfile"
    for variant in debug release; do
      (cd pocketops/android && retry_dependencies "${gradle[@]}" \
        :app:dependencies --configuration "${variant}RuntimeClasspath") > "$POCKETOPS_OUTPUT/$variant-runtime-classpath.txt"
    done
    (cd pocketops/android && retry_dependencies "${gradle[@]}" :buildEnvironment :app:buildEnvironment :app:pocketopsRuntimeEvidence) \
      > "$POCKETOPS_OUTPUT/gradle-build-environment.txt"
    python3 pocketops/ci/inventory.py "$POCKETOPS_OUTPUT"
    ;;
  debug)
    (cd pocketops && retry_dependencies flutter build apk --debug "${options[@]}")
    cp pocketops/build/app/outputs/flutter-apk/app-debug.apk "$POCKETOPS_OUTPUT/pocketops-debug-signed.apk"
    ;;
  release|preview)
    (cd pocketops && retry_dependencies flutter build apk --release "${options[@]}")
    cp pocketops/build/app/outputs/flutter-apk/app-release.apk "$POCKETOPS_OUTPUT/pocketops-release-unsigned.apk"
    python3 pocketops/ci/record-apk-inputs.py release "$POCKETOPS_OUTPUT/pocketops-release-unsigned.apk" "$POCKETOPS_OUTPUT"
    ;;
esac

git diff --exit-code -- pocketops/pubspec.lock pocketops/android/app/gradle.lockfile
