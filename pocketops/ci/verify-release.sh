#!/usr/bin/env bash
# Inspect the APK and publish its local digest as read-only runner evidence.
set -euo pipefail

version=$(awk '/^version:/ {print $2}' pocketops/pubspec.yaml)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+\+[1-9][0-9]*$ ]]
python3 pocketops/ci/verify-apk.py "$POCKETOPS_OUTPUT/app-release.apk" \
  "${version%+*}" "${version##*+}" "$POCKETOPS_OUTPUT"
cd "$POCKETOPS_OUTPUT"
sha256sum app-release.apk > app-release.apk.sha256
{
  echo '### RELEASE_BUILD_VERIFIED'
  jq -r '"- 签名状态 `\(.signature)`", "- ABI \(.abis | join(", "))", "- ELF 与 ZIP 对齐 \(.alignmentCheckBytes) bytes", "- APK SHA-256 `\(.apkSha256)`"' app-release.json
} >> "$GITHUB_STEP_SUMMARY"
