#!/usr/bin/env bash
# Seal the verified APK before uploading to the public repository.
set -euo pipefail
umask 077

: "${RUNNER_TEMP:?}"
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_OS:-}" == Linux ]]
key=${POCKETOPS_ARTIFACT_KEY:-}
unset POCKETOPS_ARTIFACT_KEY
if [[ ! "$key" =~ ^[a-f0-9]{64}$ ]]; then
  printf 'Configure a 32-byte hexadecimal artifact encryption key.\n' >&2
  exit 1
fi

[[ -d "$1" && ! -e "$2" ]]
scratch=$(mktemp -d "$RUNNER_TEMP/pocketops-artifact.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
tar -C "$1" -cf - . |
  gpg --homedir "$scratch" --batch --no-tty --pinentry-mode loopback --no-symkey-cache \
    --passphrase-fd 3 --symmetric --cipher-algo AES256 --compress-algo none --output "$2" 3<<<"$key"
