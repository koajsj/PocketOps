"""Publish the already accepted draft APK after a GitHub deployment review."""
import hashlib
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path
from urllib.error import URLError
from urllib.request import Request, urlopen

from apk_evidence import SHA256, file_sha256, read_json, require_hosted_main

REPO = "koajsj/PocketOps"
ENVIRONMENT = "pocketops-beta-release"
APK = "app-release.apk"
MANIFEST = "SHA256SUMS"
EVIDENCE = {
    "app-release.json", "app-release.signature.txt", "beta-release-notes.md",
    "legacy-exclusions.json", "pocketops-corresponding-source.tar.gz", "sbom.cdx.json",
    "sbom-validation.json", "SOURCE_MANIFEST.sha256", "THIRD-PARTY-NOTICES.txt",
}


def github(*args, body=None):
    return json.loads(subprocess.check_output(
        ["gh", "api", *args], text=True, input=None if body is None else json.dumps(body),
    ))


def require_approval(api, commit):
    run_path = f"{api}/actions/runs/{os.environ['GITHUB_RUN_ID']}"
    run = github(run_path)
    if (run["event"] != "workflow_dispatch" or run["head_branch"] != "main"
            or run["head_sha"] != commit or run["run_attempt"] != 1):
        raise SystemExit("Start a fresh release workflow for the reviewed main commit")
    excluded = {run[key]["login"].lower() for key in ("actor", "triggering_actor")}
    environment = github(f"{api}/environments/{ENVIRONMENT}")
    if not any(rule["type"] == "required_reviewers"
               and rule.get("prevent_self_review") is True and rule["reviewers"]
               for rule in environment["protection_rules"]):
        raise SystemExit("The Beta environment must require independent review")
    approved = [
        entry for entry in github(run_path + "/approvals")
        if entry["state"] == "approved" and entry["user"]["login"].lower() not in excluded
        and any(env["id"] == environment["id"] for env in entry["environments"])
    ]
    if not approved:
        raise SystemExit("This run has no independent Beta environment approval")


def evidence_manifest(directory):
    if {item.name for item in directory.iterdir()} != EVIDENCE | {MANIFEST} or any(
            not item.is_file() or item.is_symlink() for item in directory.iterdir()):
        raise SystemExit("Unexpected files in the reviewed release evidence")
    manifest = directory / MANIFEST
    digest = file_sha256(manifest)
    if digest != os.environ["POCKETOPS_MANIFEST_SHA256"]:
        raise SystemExit("Release evidence differs from the approved artifact manifest")
    rows = [line.split("  ", 1) for line in manifest.read_text(encoding="ascii").splitlines()]
    expected = {name: checksum for checksum, name in rows}
    if len(rows) != len(expected) or expected.keys() != EVIDENCE | {APK} or not all(
            SHA256.fullmatch(checksum) for checksum in expected.values()):
        raise SystemExit("Release checksum list must describe exactly the public assets")
    expected[MANIFEST] = digest
    if any(file_sha256(directory / name) != expected[name] for name in EVIDENCE):
        raise SystemExit("Reviewed release evidence bytes differ from the manifest")
    return expected


def check_target(api, tag, commit, *, published=False):
    if not published and github(f"{api}/git/ref/heads/main")["object"]["sha"] != commit:
        raise SystemExit("main moved since the reviewed release build")
    ref = f"refs/tags/{tag}"
    listed = subprocess.check_output(
        ["git", "ls-remote", "origin", ref, ref + "^{}"], text=True,
    )
    entries = dict(tuple(reversed(line.split("\t"))) for line in listed.splitlines())
    if (entries or published) and entries.get(ref + "^{}", entries.get(ref)) != commit:
        raise SystemExit("Release tag does not identify the reviewed commit")


def confirm_public_download(url, expected_digest, expected_size):
    if not 1 <= expected_size <= 256 * 1024 ** 2:
        raise SystemExit("Public APK size is outside the inspection bounds")
    request = Request(url, headers={"Accept-Encoding": "identity"})
    for attempt in range(3):
        try:
            digest = hashlib.sha256()
            remaining = expected_size
            deadline = time.monotonic() + 120
            with urlopen(request, timeout=20) as response:
                while remaining and time.monotonic() < deadline:
                    chunk = response.read(min(1024 ** 2, remaining))
                    if not chunk:
                        break
                    digest.update(chunk)
                    remaining -= len(chunk)
                if remaining or response.read(1) or digest.hexdigest() != expected_digest:
                    raise SystemExit("Public APK bytes differ from the accepted release")
            return
        except (URLError, TimeoutError):
            if attempt == 2:
                raise SystemExit(f"Release was published but public download could not be verified: {url}") from None
            time.sleep(3 * (attempt + 1))


def main(directory):
    require_hosted_main()
    commit = os.environ["REVIEWED_COMMIT"]
    tag = os.environ["POCKETOPS_RELEASE_TAG"]
    if (os.environ["GITHUB_REPOSITORY"] != REPO or os.environ["GITHUB_REF"] != "refs/heads/main"
            or not re.fullmatch(r"flutter-v\d+\.\d+\.\d+-beta\.[1-9]\d*", tag)
            or not re.fullmatch(r"[0-9a-f]{40}", commit)
            or subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip() != commit):
        raise SystemExit("The Beta must be published from the reviewed main commit")

    api = f"repos/{REPO}"
    require_approval(api, commit)
    expected = evidence_manifest(directory)
    report = read_json(directory / "app-release.json")
    review = read_json(Path("docs/pocketops/release/security-review.json"))
    validation = read_json(directory / "sbom-validation.json")
    if (tag != f"flutter-v{report['version']}-beta.{report['versionCode']}"
            or report["signature"] != "RELEASE-KEY-SIGNED"
            or report["apkSha256"] != expected[APK] or review["apkSha256"] != expected[APK]
            or review["certificateSha256"] != report["certificateSha256"]
            or validation["status"] != "VERIFIED" or validation["commit"] != commit
            or validation["apkSha256"] != expected[APK] or validation["sbomSha256"] != expected["sbom.cdx.json"]
            or not all(SHA256.fullmatch(validation[key]) for key in ("gradleVerificationSha256", "expatEvidenceSha256"))):
        raise SystemExit("Release evidence is not bound to the accepted APK and reviewed SBOM")

    draft_id = review["draftReleaseId"]
    endpoint = f"{api}/releases/{draft_id}"
    expected_sizes = {name: (directory / name).stat().st_size for name in expected if name != APK}
    expected_sizes[APK] = report["apkSizeBytes"]

    def read_assets():
        pages = github(endpoint + "/assets", "--paginate", "--slurp")
        found = {}
        for item in (item for page in pages for item in page):
            name = item["name"]
            if (name not in expected or name in found or item["state"] != "uploaded"
                    or item["digest"] != f"sha256:{expected[name]}" or item["size"] != expected_sizes[name]):
                raise SystemExit(f"Unexpected or different asset in the accepted draft: {name}")
            found[name] = item
        if APK not in found or found[APK]["content_type"] != "application/vnd.android.package-archive":
            raise SystemExit("The accepted draft must already contain the installable APK")
        return found

    release = github(endpoint)
    allowed_targets = {review["sourceCommit"], commit}
    if (release["target_commitish"] not in allowed_targets or not release["prerelease"]
            or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]+", release["tag_name"])
            or (not release["draft"] and release["tag_name"] != tag)):
        raise SystemExit("Release ID does not identify the accepted draft")
    check_target(api, tag, commit, published=not release["draft"])
    assets = read_assets()
    if release["draft"]:
        missing = sorted(expected.keys() - assets.keys())
        if missing:
            subprocess.run([
                "gh", "release", "upload", release["tag_name"], "--repo", REPO, "--",
                *(str(directory / name) for name in missing),
            ], check=True)
        current = github(endpoint)
        if (read_assets().keys() != expected.keys() or not current["draft"]
                or not current["prerelease"]
                or any(current[key] != release[key] for key in ("id", "target_commitish", "tag_name"))):
            raise SystemExit("Draft changed during staging")
        check_target(api, tag, commit)
        github(endpoint, "--method", "PATCH", "--input", "-", body={
            "tag_name": tag, "target_commitish": commit, "draft": False,
            "prerelease": True, "make_latest": "false", "name": f"PocketOps Android {tag.removeprefix('flutter-v')}",
            "body": (directory / "beta-release-notes.md").read_text(encoding="utf-8"),
        })

    public = github(f"{api}/releases/tags/{tag}")
    url = f"https://github.com/{REPO}/releases/download/{tag}/{APK}"
    assets = read_assets()
    if public["id"] != draft_id or public["draft"] or not public["prerelease"] or (
            assets.keys() != expected.keys() or assets[APK]["browser_download_url"] != url):
        raise SystemExit("Published assets do not match the accepted release")
    check_target(api, tag, commit, published=True)
    confirm_public_download(url, expected[APK], expected_sizes[APK])
    print(f"Verified public Android APK: {url}")
    with Path(os.environ["GITHUB_STEP_SUMMARY"]).open("a", encoding="utf-8") as summary:
        summary.write(f"\n[下载已验收的签名 APK]({url})\n")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
