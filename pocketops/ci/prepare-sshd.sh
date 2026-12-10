#!/usr/bin/env bash
# CI fixtures start their own loopback-only sshd.
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_OS:-}" == Linux && "${GITHUB_REPOSITORY:-}" == koajsj/PocketOps ]]
for unit in ssh.socket ssh.service; do
  if systemctl is-active --quiet "$unit"; then sudo systemctl stop "$unit"; fi
done
sudo systemctl mask --runtime ssh.service ssh.socket
if [[ ! -x /usr/sbin/sshd ]]; then
  sudo apt-get update
  sudo apt-get install -y --no-install-recommends openssh-server
fi
sudo install -d -m 0755 /run/sshd
