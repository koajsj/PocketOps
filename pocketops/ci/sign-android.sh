#!/usr/bin/env bash
set -euo pipefail
: "${RUNNER_TEMP:?}"
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted &&
   "${GITHUB_REPOSITORY:-}" == koajsj/PocketOps && "${GITHUB_REF:-}" == refs/heads/main ]]
umask 077

mode=$1
output=$2
unsigned_apk="$output/app-release-unsigned.apk"
[[ -s "$unsigned_apk" && ! -e "$output/app-release.apk" ]]
build_tools="$ANDROID_HOME/build-tools/36.1.0"
if [[ "$mode" == unsigned ]]; then
  "$build_tools/zipalign" -P 16 -f 4 "$unsigned_apk" "$output/app-release.apk"
  printf '%s\n' SIGNING_NOT_CONFIGURED > "$output/signing-status.txt"
  exit 0
fi
[[ "$mode" == sign ]]
required=(ANDROID_KEYSTORE_BASE64 ANDROID_KEYSTORE_PASSWORD ANDROID_KEY_ALIAS ANDROID_KEY_PASSWORD)
missing=()
for name in "${required[@]}"; do
  if [[ -z "${!name:-}" ]]; then missing+=("$name"); fi
done
if (( ${#missing[@]} != 0 )); then
  printf 'Release signing incomplete. Missing: %s\n' "${missing[*]}" >&2
  exit 1
fi

signing_dir=$(mktemp -d "$RUNNER_TEMP/pocketops-signing.XXXXXXXX")
trap 'rm -rf -- "$signing_dir"' EXIT
keystore="$signing_dir/signer.keystore"
keystore_base64=$ANDROID_KEYSTORE_BASE64
keystore_password=$ANDROID_KEYSTORE_PASSWORD
key_password=$ANDROID_KEY_PASSWORD
key_alias=$ANDROID_KEY_ALIAS
unset ANDROID_KEYSTORE_BASE64 ANDROID_KEYSTORE_PASSWORD ANDROID_KEY_PASSWORD ANDROID_KEY_ALIAS
printf '%s' "$keystore_base64" | base64 --decode > "$keystore"
unset keystore_base64

"$build_tools/zipalign" -P 16 -f 4 "$unsigned_apk" "$signing_dir/aligned.apk"
# apksigner can include keystore or alias details in error messages.
if ! ANDROID_KEYSTORE_PASSWORD="$keystore_password" ANDROID_KEY_PASSWORD="$key_password" \
  "$build_tools/apksigner" sign --ks "$keystore" --ks-key-alias "$key_alias" \
  --ks-pass env:ANDROID_KEYSTORE_PASSWORD --key-pass env:ANDROID_KEY_PASSWORD \
  --out "$signing_dir/signed.apk" "$signing_dir/aligned.apk" > "$signing_dir/sign.log" 2>&1; then
  printf '%s\n' 'Signing failed. Check the keystore format, alias and passwords.' >&2
  exit 1
fi
mv -- "$signing_dir/signed.apk" "$output/app-release.apk"
printf '%s\n' RELEASE-KEY-SIGNED > "$output/signing-status.txt"
