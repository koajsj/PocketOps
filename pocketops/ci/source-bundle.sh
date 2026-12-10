#!/usr/bin/env bash
# Assemble a deterministic archive from committed source. Only hosted tag CI
# assembles the corresponding source for Android artifacts.
set -euo pipefail
mode=$1
audit=$2
destination=$3
case "$mode" in
  snapshot) root=pocketops-source-snapshot ;;
  release)
    : "${RUNNER_TEMP:?}"
    [[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_OS:-}" == Linux && "$GITHUB_REF_TYPE" == tag ]]
    tag="refs/tags/$GITHUB_REF_NAME"
    [[ "$(git cat-file -t "$tag")" == tag ]]
    [[ "$(git rev-parse "$tag^{commit}")" == "$(git rev-parse HEAD)" ]]
    root=pocketops-corresponding-source
    ;;
  *) exit 2 ;;
esac

bundle=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/pocketops-source.XXXXXXXX")
trap 'rm -rf -- "$bundle"' EXIT

revision=$(git rev-parse HEAD)
python3 pocketops/ci/source-check.py
git archive --format=tar --prefix="$root/" "$revision" | tar -xf - -C "$bundle"
source_tree="$bundle/$root"
(
  cd "$source_tree"
  cmp LICENSE pocketops/assets/legal/AGPL-3.0.txt
  test -s THIRD-PARTY-NOTICES.txt
  if [[ "$mode" == release ]]; then
    cmp pocketops/pubspec.lock "$audit/pubspec.lock"
    cmp pocketops/android/app/gradle.lockfile "$audit/gradle.lockfile"
    python3 pocketops/ci/review-release.py "$audit"
    mkdir -p build-evidence
    cp "$audit/build-metadata.json" "$audit/pub-dependencies.json" build-evidence/
  fi
  printf '%s\n' "$revision" > SOURCE_REVISION
)
epoch=$(git show -s --format=%ct "$revision")
python3 pocketops/ci/archive-source.py "$source_tree" "$epoch" "$destination"
