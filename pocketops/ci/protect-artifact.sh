#!/usr/bin/env bash
# Encrypt installable artifacts before uploading them to a public repository.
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

mode=$1
if [[ "$mode" == check ]]; then
  command -v gpg >/dev/null
  exit
fi

scratch=$(mktemp -d "$RUNNER_TEMP/pocketops-artifact.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
gpg_args=(--homedir "$scratch" --batch --no-tty --pinentry-mode loopback --no-symkey-cache --passphrase-fd 3)
case "$mode" in
  seal)
    [[ -d "$2" && ! -e "$3" ]]
    tar -C "$2" -cf - . |
      gpg "${gpg_args[@]}" --symmetric --cipher-algo AES256 --compress-algo none --output "$3" 3<<<"$key"
    ;;
  open)
    [[ -s "$2" && ! -e "$3" ]]
    # Finish authenticated decryption before passing any data to tar.
    gpg "${gpg_args[@]}" --decrypt --output "$scratch/assets.tar" "$2" 3<<<"$key"
    mkdir "$3"
    tar --extract --file "$scratch/assets.tar" --directory "$3" --no-same-owner --no-same-permissions
    ;;
  *) exit 2 ;;
esac
