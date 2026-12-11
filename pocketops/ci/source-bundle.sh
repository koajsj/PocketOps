#!/usr/bin/env bash
# Git snapshots and hosted corresponding source use the exact committed tree.
set -euo pipefail
: "${RUNNER_TEMP:?A GitHub-hosted runner is required}"
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted &&
   "${RUNNER_OS:-}" == Linux && "${GITHUB_REPOSITORY:-}" == koajsj/PocketOps &&
   "${GITHUB_REF:-}" == refs/heads/main ]]
mode=$1
audit=$2
destination=$3
case "$mode" in
  evidence)
    exec python3 pocketops/ci/collect-source-evidence.py "$audit" "$destination"
    ;;
  snapshot) root=pocketops-source-snapshot ;;
  release)
    : "${REVIEWED_COMMIT:?Exact commit approval is required}"
    [[ "$GITHUB_EVENT_NAME" == workflow_dispatch ]]
    [[ "${POCKETOPS_RELEASE_TAG:-}" =~ ^flutter-v[0-9]+\.[0-9]+\.[0-9]+-beta\.[1-9][0-9]*$ ]]
    [[ "$REVIEWED_COMMIT" == "$(git rev-parse HEAD)" ]]
    report=$4
    apk="$audit/$(basename "$report" .json).apk"
    [[ "$(jq -er '.commit' "$audit/build-metadata.json")" == "$REVIEWED_COMMIT" ]]
    [[ "$(jq -er '.signature' "$report")" == RELEASE-KEY-SIGNED ]]
    [[ "$(jq -er '.apkSha256' "$report")" == "$(sha256sum "$apk" | cut -d ' ' -f1)" ]]
    python3 pocketops/ci/gradle-verify.py verify "$audit" --required
    python3 pocketops/ci/review-security-evidence.py "$apk" "$report"
    python3 pocketops/ci/expat-evidence.py "$apk" "$report" "$audit" "$audit/expat-evidence.json" --enforce
    audit=$(realpath "$audit")
    report=$(realpath "$report")
    release_evidence=$(dirname "$report")
    root=pocketops-corresponding-source
    ;;
  *) exit 2 ;;
esac

bundle=$(mktemp -d "$RUNNER_TEMP/pocketops-source.XXXXXXXX")
trap 'rm -rf -- "$bundle"' EXIT

revision=$(git rev-parse HEAD)
python3 pocketops/ci/source-check.py
git archive --format=tar --prefix="$root/" "$revision" | tar -xf - -C "$bundle"
source_tree="$bundle/$root"
if [[ "$mode" == release ]]; then
  install -m 755 pocketops/android/gradlew "$source_tree/pocketops/android/gradlew"
  install -m 644 pocketops/android/gradle/wrapper/gradle-wrapper.jar \
    "$source_tree/pocketops/android/gradle/wrapper/gradle-wrapper.jar"
fi
(
  cd "$source_tree"
  cmp LICENSE pocketops/assets/legal/AGPL-3.0.txt
  test -s THIRD-PARTY-NOTICES.txt
  if [[ "$mode" == release ]]; then
    cmp pocketops/pubspec.lock "$audit/pubspec.lock"
    cmp pocketops/android/app/gradle.lockfile "$audit/gradle.lockfile"
    mkdir build-evidence
    python3 pocketops/ci/gradle-verify.py prepare "$audit" --required
    cp "$audit"/{build-metadata.json,pub-dependencies.json,gradle-verification.json,expat-evidence.json} build-evidence/
    cp "$report" build-evidence/apk-report.json
    cp "$release_evidence"/{apk-closure.json,sbom-apk.cdx.json} build-evidence/
    printf '%s\n' "$POCKETOPS_RELEASE_TAG" > build-evidence/release-tag.txt
    cp docs/pocketops/release/security-review.json build-evidence/
    PYTHONDONTWRITEBYTECODE=1 python3 pocketops/ci/review-release.py "$audit"
  fi
  printf '%s\n' "$revision" > SOURCE_REVISION
)
epoch=$(git show -s --format=%ct "$revision")
python3 pocketops/ci/archive-source.py "$source_tree" "$epoch" "$destination"
