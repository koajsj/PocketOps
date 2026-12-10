#!/usr/bin/env bash
set -euo pipefail
: "${POCKETOPS_OUTPUT:?}"
mode=$1
options=(--no-pub --target-platform android-arm64,android-x64)
case "$mode" in
  audit|debug) [[ "$GITHUB_REF_TYPE" == branch ]] ;;
  preview) [[ "$GITHUB_EVENT_NAME" == workflow_dispatch && "$GITHUB_REF" == refs/heads/main ]] ;;
  release)
    if [[ "$GITHUB_REF_TYPE" == tag ]]; then
      [[ "$GITHUB_REF_NAME" =~ ^flutter-v([0-9]+\.[0-9]+\.[0-9]+-beta\.[1-9][0-9]*)$ ]]
      options+=(--build-name "${BASH_REMATCH[1]}")
    else
      [[ "$GITHUB_EVENT_NAME" == workflow_dispatch && "$GITHUB_REF" == refs/heads/main &&
         "${POCKETOPS_BETA_REHEARSAL:-}" == true ]]
      package_version=$(awk '/^version:/ {print $2}' pocketops/pubspec.yaml)
      options+=(--build-name "${package_version%+*}-beta.1")
    fi
    ;;
  *) exit 2 ;;
esac

mkdir -p "$POCKETOPS_OUTPUT"
if [[ "$mode" != debug ]]; then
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
  (cd pocketops/android && "${gradle[@]}" :buildEnvironment :app:buildEnvironment :app:pocketopsRuntimeEvidence) \
    > "$POCKETOPS_OUTPUT/gradle-build-environment.txt"
  python3 pocketops/ci/inventory.py "$POCKETOPS_OUTPUT"
fi
cd pocketops

case "$mode" in
  audit|debug)
    flutter build apk --debug "${options[@]}"
    cp build/app/outputs/flutter-apk/app-debug.apk "$POCKETOPS_OUTPUT/pocketops-debug-signed.apk"
    if [[ "$mode" == audit ]]; then
      cd ..
      python3 pocketops/ci/record-apk-inputs.py debug "$POCKETOPS_OUTPUT/pocketops-debug-signed.apk" "$POCKETOPS_OUTPUT"
    fi
    ;;
  release|preview)
    flutter build apk --release "${options[@]}"
    cp build/app/outputs/flutter-apk/app-release.apk "$POCKETOPS_OUTPUT/pocketops-release-unsigned.apk"
    cd ..
    python3 pocketops/ci/record-apk-inputs.py release "$POCKETOPS_OUTPUT/pocketops-release-unsigned.apk" "$POCKETOPS_OUTPUT"
    ;;
esac

git -C "$(git rev-parse --show-toplevel)" diff --exit-code -- pocketops/pubspec.lock pocketops/android/app/gradle.lockfile
