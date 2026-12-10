#!/usr/bin/env bash
set -euo pipefail
: "${RUNNER_TEMP:?}"
[[ "$GITHUB_REF_TYPE" == tag ]]
umask 077
input=$1
output=$2
key_count=0
for name in ANDROID_KEYSTORE_BASE64 ANDROID_KEYSTORE_PASSWORD ANDROID_KEY_ALIAS ANDROID_KEY_PASSWORD; do
  if [[ -n "${!name:-}" ]]; then
    ((key_count += 1))
  fi
done
if (( key_count == 0 )); then
  printf '%s\n' 'No release signing configured. Use verified DEBUG-SIGNED Beta artifact.'
  exit 0
fi
if (( key_count != 4 )); then
  printf 'Release signing incomplete. Missing:'
  for name in ANDROID_KEYSTORE_BASE64 ANDROID_KEYSTORE_PASSWORD ANDROID_KEY_ALIAS ANDROID_KEY_PASSWORD; do
    if [[ -z "${!name:-}" ]]; then printf ' %s' "$name"; fi
  done
  printf '\n'
  exit 1
fi
if [[ ! -s "$input/pocketops-release-unsigned.apk" ]]; then
  printf '%s\n' 'Release signing configured, but unsigned Release build failed.' >&2
  exit 1
fi
keystore=$(mktemp "$RUNNER_TEMP/pocketops-signing.XXXXXXXX")
trap 'rm -f -- "$keystore"' EXIT
printf '%s' "$ANDROID_KEYSTORE_BASE64" | base64 --decode > "$keystore"
unset ANDROID_KEYSTORE_BASE64
mkdir -p "$output"
build_tools="$ANDROID_HOME/build-tools/36.1.0"
aligned="$RUNNER_TEMP/pocketops-aligned.apk"
"$build_tools/zipalign" -P 16 -f 4 "$input/pocketops-release-unsigned.apk" "$aligned"
"$build_tools/apksigner" sign --ks "$keystore" --ks-key-alias "$ANDROID_KEY_ALIAS" \
  --ks-pass env:ANDROID_KEYSTORE_PASSWORD --key-pass env:ANDROID_KEY_PASSWORD \
  --out "$output/pocketops-release-signed.apk" "$aligned"
