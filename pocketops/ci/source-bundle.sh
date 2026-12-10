#!/usr/bin/env bash
# Assemble a deterministic archive from committed source on GitHub-hosted CI.
set -euo pipefail
: "${RUNNER_TEMP:?}"
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_OS:-}" == Linux ]]
mode=$1
audit=$2
destination=$3
case "$mode" in
  snapshot) root=pocketops-source-snapshot ;;
  release)
    [[ "$GITHUB_REF_TYPE" == tag ]]
    root=pocketops-corresponding-source
    ;;
  *) exit 2 ;;
esac

bundle=$(mktemp -d "$RUNNER_TEMP/pocketops-source.XXXXXXXX")
trap 'rm -rf -- "$bundle"' EXIT

revision=$(git rev-parse HEAD)
git archive --format=tar --prefix="$root/" "$revision" | tar -xf - -C "$bundle"
source_tree="$bundle/$root"
(
  cd "$source_tree"
  sha256sum --strict --check docs/pocketops/dartssh2-source.sha256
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
  find . -type f ! -path ./SOURCE_MANIFEST.sha256 -print0 |
    LC_ALL=C sort -z | xargs -0 sha256sum -- > SOURCE_MANIFEST.sha256
  sha256sum --strict --check SOURCE_MANIFEST.sha256
)
epoch=$(git show -s --format=%ct "$revision")
tar --sort=name --mtime="@$epoch" --owner=0 --group=0 --numeric-owner \
  -C "$bundle" -cf - "$root" | gzip -n > "$destination"
sha256sum "$destination"
