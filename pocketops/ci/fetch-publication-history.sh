#!/usr/bin/env bash
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${GITHUB_REPOSITORY:-}" == koajsj/PocketOps ]]
history=()
if [[ "$(git rev-parse --is-shallow-repository)" == true ]]; then
  history+=(--unshallow)
fi
git fetch "${history[@]}" --no-tags origin \
  refs/heads/flutter-release:refs/remotes/origin/flutter-release
