#!/usr/bin/env bash
set -euo pipefail
: "${RUNNER_TEMP:?}"
umask 077
input=$1
output=$2
mode=$3
case "$mode" in
  release)
    [[ "$GITHUB_REF_TYPE" == tag ]]
    missing=()
    for name in ANDROID_KEYSTORE_BASE64 ANDROID_KEYSTORE_PASSWORD ANDROID_KEY_ALIAS ANDROID_KEY_PASSWORD; do
      if [[ -z "${!name:-}" ]]; then missing+=("$name"); fi
    done
    case ${#missing[@]} in
      0) signer=release ;;
      4) signer=debug ;;
      *) printf 'Release signing incomplete. Missing: %s\n' "${missing[*]}" >&2; exit 1 ;;
    esac ;;
  preview|rehearsal)
    [[ "$GITHUB_EVENT_NAME" == workflow_dispatch && "$GITHUB_REF" == refs/heads/main ]]
    if [[ "$mode" == rehearsal ]]; then
      [[ "${POCKETOPS_BETA_REHEARSAL:-}" == true ]]
      signer=debug
    else
      signer=preview
    fi ;;
  *) exit 2 ;;
esac
unsigned_apk="$input/pocketops-release-unsigned.apk"
[[ -s "$unsigned_apk" ]]
signing_dir=$(mktemp -d "$RUNNER_TEMP/pocketops-signing.XXXXXXXX")
trap 'rm -rf -- "$signing_dir"' EXIT
keystore="$signing_dir/signer.keystore"
if [[ "$signer" == release ]]; then
  printf '%s' "$ANDROID_KEYSTORE_BASE64" | base64 --decode > "$keystore"
  unset ANDROID_KEYSTORE_BASE64
else
  export ANDROID_KEYSTORE_PASSWORD
  ANDROID_KEYSTORE_PASSWORD=$(openssl rand -hex 24)
  export ANDROID_KEY_PASSWORD="$ANDROID_KEYSTORE_PASSWORD"
  ANDROID_KEY_ALIAS=pocketops-device-preview
  subject='CN=PocketOps Device Preview'
  if [[ "$signer" == debug ]]; then
    ANDROID_KEY_ALIAS=androiddebugkey
    subject='CN=Android Debug,O=Android,C=US'
  fi
  keytool -genkeypair -keystore "$keystore" -storetype PKCS12 -alias "$ANDROID_KEY_ALIAS" \
    -storepass:env ANDROID_KEYSTORE_PASSWORD -keypass:env ANDROID_KEY_PASSWORD \
    -dname "$subject" -keyalg RSA -keysize 2048 -validity 365
fi
mkdir -p "$output"
build_tools="$ANDROID_HOME/build-tools/36.1.0"
"$build_tools/zipalign" -P 16 -f 4 "$unsigned_apk" "$signing_dir/aligned.apk"
"$build_tools/apksigner" sign --ks "$keystore" --ks-key-alias "$ANDROID_KEY_ALIAS" \
  --ks-pass env:ANDROID_KEYSTORE_PASSWORD --key-pass env:ANDROID_KEY_PASSWORD \
  --out "$signing_dir/signed.apk" "$signing_dir/aligned.apk"
"$build_tools/apksigner" verify "$signing_dir/signed.apk"
mv -- "$signing_dir/signed.apk" "$output/pocketops-$signer-signed.apk"
