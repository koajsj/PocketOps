#!/usr/bin/env bash
set -euo pipefail
: "${POCKETOPS_OUTPUT:?}"
mkdir -p "$POCKETOPS_OUTPUT"
cd pocketops

options=(--no-pub --target-platform android-arm64,android-x64)
if [[ "$GITHUB_REF_TYPE" == tag ]]; then
  [[ "$GITHUB_REF_NAME" =~ ^flutter-v([0-9]+\.[0-9]+\.[0-9]+-beta\.[1-9][0-9]*)$ ]]
  options+=(--build-name "${BASH_REMATCH[1]}")
fi
case "$1" in
  debug)
    flutter build apk --debug "${options[@]}"
    cp build/app/outputs/flutter-apk/app-debug.apk "$POCKETOPS_OUTPUT/pocketops-debug-signed.apk"
    ;;
  release)
    [[ "$GITHUB_REF_TYPE" == tag ]]
    flutter build apk --release "${options[@]}"
    cp build/app/outputs/flutter-apk/app-release.apk "$POCKETOPS_OUTPUT/pocketops-release-unsigned.apk"
    ;;
  *) exit 2 ;;
esac
