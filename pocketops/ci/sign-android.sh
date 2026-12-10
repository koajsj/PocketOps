#!/usr/bin/env bash
set -euo pipefail
: "${RUNNER_TEMP:?}"
umask 077
input=$1
output=$2
mode=${3:-release}
signing_dir=$(mktemp -d "$RUNNER_TEMP/pocketops-signing.XXXXXXXX")
trap 'rm -rf -- "$signing_dir"' EXIT
keystore="$signing_dir/signer.keystore"
case "$mode" in
  release)
    [[ "$GITHUB_REF_TYPE" == tag ]]
    missing=()
    for name in ANDROID_KEYSTORE_BASE64 ANDROID_KEYSTORE_PASSWORD ANDROID_KEY_ALIAS ANDROID_KEY_PASSWORD; do
      if [[ -z "${!name:-}" ]]; then missing+=("$name"); fi
    done
    if (( ${#missing[@]} == 4 )); then
      printf '%s\n' 'No release signing configured. Use verified DEBUG-SIGNED Beta artifact.'
      exit 0
    fi
    if (( ${#missing[@]} > 0 )); then
      printf 'Release signing incomplete. Missing: %s\n' "${missing[*]}" >&2
      exit 1
    fi
    printf '%s' "$ANDROID_KEYSTORE_BASE64" | base64 --decode > "$keystore"
    unset ANDROID_KEYSTORE_BASE64
    ;;
  preview)
    [[ "$GITHUB_EVENT_NAME" == workflow_dispatch && "$GITHUB_REF" == refs/heads/main ]]
    preview_password=$(openssl rand -hex 24)
    export ANDROID_KEYSTORE_PASSWORD="$preview_password" ANDROID_KEY_PASSWORD="$preview_password"
    ANDROID_KEY_ALIAS=pocketops-device-preview
    keytool -genkeypair -keystore "$keystore" -storetype PKCS12 -alias "$ANDROID_KEY_ALIAS" \
      -storepass:env ANDROID_KEYSTORE_PASSWORD -keypass:env ANDROID_KEY_PASSWORD \
      -dname 'CN=PocketOps Device Preview' -keyalg RSA -keysize 2048 -validity 365
    ;;
  *) exit 2 ;;
esac
unsigned_apk="$input/pocketops-release-unsigned.apk"
if [[ ! -s "$unsigned_apk" ]]; then
  printf '%s\n' 'The unsigned Release APK is missing.' >&2
  exit 1
fi
mkdir -p "$output"
build_tools="$ANDROID_HOME/build-tools/36.1.0"
aligned="$signing_dir/aligned.apk"
"$build_tools/zipalign" -P 16 -f 4 "$unsigned_apk" "$aligned"
"$build_tools/apksigner" sign --ks "$keystore" --ks-key-alias "$ANDROID_KEY_ALIAS" \
  --ks-pass env:ANDROID_KEYSTORE_PASSWORD --key-pass env:ANDROID_KEY_PASSWORD \
  --out "$output/pocketops-$mode-signed.apk" "$aligned"
