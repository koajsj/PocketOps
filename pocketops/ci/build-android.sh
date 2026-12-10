#!/usr/bin/env bash
set -euo pipefail
: "${POCKETOPS_OUTPUT:?}"
mkdir -p "$POCKETOPS_OUTPUT"
mode=$1
if [[ "$mode" == audit ]]; then
  (
    cd pocketops
    git ls-files --error-unmatch pubspec.lock >/dev/null
    flutter pub get --enforce-lockfile
    flutter pub deps --json > "$POCKETOPS_OUTPUT/pub-dependencies.json"
  )
  gradle=(./gradlew --daemon --console=plain -Ptarget-platform=android-arm64,android-x64)
  cp pocketops/android/app/gradle.lockfile "$POCKETOPS_OUTPUT/gradle.lockfile"
  for variant in debug release; do
    (cd pocketops/android && "${gradle[@]}" \
      :app:dependencies --configuration "${variant}RuntimeClasspath") > "$POCKETOPS_OUTPUT/$variant-runtime-classpath.txt"
  done
  (cd pocketops/android && "${gradle[@]}" :app:buildEnvironment :app:pocketopsRuntimeEvidence) \
    > "$POCKETOPS_OUTPUT/gradle-build-environment.txt"
  python3 pocketops/ci/inventory.py "$POCKETOPS_OUTPUT"
fi
cd pocketops

options=(--no-pub --target-platform android-arm64,android-x64)
if [[ "$GITHUB_REF_TYPE" == tag ]]; then
  [[ "$GITHUB_REF_NAME" =~ ^flutter-v([0-9]+\.[0-9]+\.[0-9]+-beta\.[1-9][0-9]*)$ ]]
  options+=(--build-name "${BASH_REMATCH[1]}")
fi
case "$1" in
  audit|debug)
    flutter build apk --debug "${options[@]}"
    cp build/app/outputs/flutter-apk/app-debug.apk "$POCKETOPS_OUTPUT/pocketops-debug-signed.apk"
    if [[ "$mode" == audit ]]; then
      git diff --exit-code -- pubspec.lock android/app/gradle.lockfile
    fi
    ;;
  release|preview)
    if [[ "$1" == preview ]]; then
      [[ "$GITHUB_EVENT_NAME" == workflow_dispatch && "$GITHUB_REF" == refs/heads/main ]]
    else
      [[ "$GITHUB_REF_TYPE" == tag ]]
    fi
    flutter build apk --release "${options[@]}"
    cp build/app/outputs/flutter-apk/app-release.apk "$POCKETOPS_OUTPUT/pocketops-release-unsigned.apk"
    ;;
  *) exit 2 ;;
esac
