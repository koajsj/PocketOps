#!/usr/bin/env bash
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${GITHUB_REPOSITORY:-}" == koajsj/PocketOps ]]
history=()
if [[ "$(git rev-parse --is-shallow-repository)" == true ]]; then
  history+=(--unshallow)
fi
git fetch "${history[@]}" --no-tags origin \
  refs/heads/main:refs/remotes/origin/main

if [[ "$GITHUB_REF_TYPE" == tag ]]; then
  [[ "$GITHUB_REF_NAME" =~ ^flutter-v[0-9]+\.[0-9]+\.[0-9]+-beta\.[1-9][0-9]*$ ]]
  git fetch --no-tags origin "refs/tags/$GITHUB_REF_NAME:refs/pocketops/reviewed-tag"
  [[ "$(git cat-file -t refs/pocketops/reviewed-tag)" == tag ]]
  [[ "$(git rev-parse refs/pocketops/reviewed-tag^{commit})" == "$(git rev-parse HEAD)" ]]
fi
