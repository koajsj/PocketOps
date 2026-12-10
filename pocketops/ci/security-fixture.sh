#!/usr/bin/env bash
set -euo pipefail
: "${RUNNER_TEMP:?}"
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_OS:-}" == Linux ]]
# Synthetic SSH users must be able to traverse to their isolated homes.
fixture=$(mktemp -d /tmp/pocketops-ssh.XXXXXXXX)
namespace="pocketops-${GITHUB_RUN_ID:?}-${GITHUB_RUN_ATTEMPT:?}"
jump="pocketjump$$"
target="pockettarget$$"
cleanup() {
  local pid
  for pid in $(sudo ip netns pids "$namespace" 2>/dev/null); do
    sudo kill "$pid" 2>/dev/null || true
  done
  wait "${jump_server:-}" "${target_server:-}" 2>/dev/null || true
  sudo ip netns delete "$namespace" 2>/dev/null || true
  sudo userdel "$jump" 2>/dev/null || true
  sudo userdel "$target" 2>/dev/null || true
  sudo rm -rf -- "$fixture"
}
trap cleanup EXIT
sudo ip netns add "$namespace"
sudo ip -n "$namespace" link set lo up
chmod 0711 "$fixture"
sudo install -d -m 0755 /run/sshd
jump_password=$(openssl rand -hex 20)
target_password=$(openssl rand -hex 20)
for account in "$jump" "$target"; do
  sudo useradd --no-create-home --home-dir "$fixture/$account" --shell /bin/sh "$account"
  sudo install -d -m 0700 -o "$account" "$fixture/$account"
done
printf '%s:%s\n' "$jump" "$jump_password" "$target" "$target_password" | sudo chpasswd

create_server() {
  local label=$1 account=$2 port=$3
  ssh-keygen -q -t ed25519 -N '' -f "$fixture/$label-key"
  touch "$fixture/$label.log"
  chmod 0600 "$fixture/$label.log"
  cat > "$fixture/$label.conf" <<CONFIG
AddressFamily inet
ListenAddress 127.0.0.1
Port $port
HostKey $fixture/$label-key
PidFile $fixture/$label.pid
LogLevel DEBUG3
PasswordAuthentication yes
KbdInteractiveAuthentication no
PubkeyAuthentication no
UsePAM no
PermitRootLogin no
AllowUsers $account
MaxAuthTries 3
LoginGraceTime 12
PermitUserEnvironment no
AllowAgentForwarding no
X11Forwarding no
CONFIG
  if [[ "$label" == jump ]]; then
    printf 'AllowTcpForwarding local\nPermitOpen 127.0.0.1:22702\n' >> "$fixture/$label.conf"
  else
    printf 'DisableForwarding yes\nSubsystem sftp internal-sftp\n' >> "$fixture/$label.conf"
  fi
  sudo /usr/sbin/sshd -t -f "$fixture/$label.conf"
}
create_server jump "$jump" 22701
create_server target "$target" 22702
ssh-keygen -q -t ed25519 -N '' -f "$fixture/stale-key"
sudo ip netns exec "$namespace" /usr/sbin/sshd -D -E "$fixture/jump.log" -f "$fixture/jump.conf" &
jump_server=$!
sudo ip netns exec "$namespace" /usr/sbin/sshd -D -E "$fixture/target.log" -f "$fixture/target.conf" &
target_server=$!
for ((i = 0; i < 80; ++i)); do
  listening=$(sudo ip netns exec "$namespace" ss --tcp --listening --numeric --no-header)
  if [[ "$listening" == *'127.0.0.1:22701'* && "$listening" == *'127.0.0.1:22702'* ]]; then break; fi
  kill -0 "$jump_server" "$target_server"
  sleep 0.1
done
[[ "$listening" == *'127.0.0.1:22701'* && "$listening" == *'127.0.0.1:22702'* ]]
# The Dart SDK and all packages are already present before entering the namespace.
# Keep the synthetic credential out of the environment, argv and job output.
(umask 077; printf '%s\n' "$jump" "$target" "$jump_password" "$target_password" > "$fixture/input")
unset jump_password target_password
sudo ip netns exec "$namespace" sudo --user="#$(id -u)" \
  env PATH="$PATH" HOME="$HOME" PUB_CACHE="$PUB_CACHE" CI=true FLUTTER_SUPPRESS_ANALYTICS=true \
  POCKETOPS_SSH_FIXTURE="$fixture" \
  "$POCKETOPS_FLUTTER/bin/flutter" test --no-pub --concurrency=1 --reporter=expanded ci/ssh_security_test.dart
