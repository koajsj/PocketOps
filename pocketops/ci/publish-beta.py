"""Stage verified assets in a draft, compare GitHub digests, then publish."""
import hashlib
import json
import os
import re
import subprocess
import sys
from pathlib import Path


def gh(*args):
    return subprocess.check_output(["gh", *args], text=True)


def main(directory):
    repo = os.environ["GITHUB_REPOSITORY"]
    tag = os.environ["GITHUB_REF_NAME"]
    commit = os.environ["REVIEWED_COMMIT"]
    if (repo != "koajsj/PocketOps" or not re.fullmatch(r"flutter-v\d+\.\d+\.\d+-beta\.[1-9]\d*", tag)
            or not re.fullmatch(r"[0-9a-f]{40}", commit)):
        raise SystemExit("Invalid publication target")
    api = f"repos/{repo}"
    version = tag.removeprefix("flutter-v")
    title = f"PocketOps Flutter v{version}"
    metadata = json.loads((directory / "build-metadata.json").read_text())
    if metadata["commit"] != commit:
        raise SystemExit("Review does not apply to this artifact")
    files = {}
    for path in sorted(directory.iterdir()):
        if not path.is_file() or path.is_symlink() or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._+-]+", path.name):
            raise SystemExit(f"Unexpected asset: {path.name}")
        with path.open("rb") as stream:
            files[path.name] = (path.stat().st_size, "sha256:" + hashlib.file_digest(stream, "sha256").hexdigest())
    manifest = "".join(f"{digest.removeprefix('sha256:')}  {name}\n"
                       for name, (_, digest) in files.items() if name != "SHA256SUMS")
    if manifest != (directory / "SHA256SUMS").read_text():
        raise SystemExit("Checksum manifest does not describe exactly the proposed assets")
    apk = "pocketops-release-signed.apk"
    required = {apk, "pocketops-release-signed.json", "pocketops-release-signed.signature.txt",
                "signing-certificate.sha256", "SHA256SUMS", "pocketops-corresponding-source.tar.gz",
                "SOURCE_MANIFEST.sha256", "source-archive.sha256", "legacy-exclusions.json",
                "sbom.cdx.json", "sbom-validation.json", "sbom-summary.md", "apk-license-matrix.tsv",
                "THIRD-PARTY-NOTICES.txt", "beta-release-notes.md", "build-metadata.json",
                "apk-closure.json", "security-review.json"}
    if not required <= files.keys() or {name for name in files if name.endswith(".apk")} != {apk}:
        raise SystemExit("Incomplete asset set")
    if (directory / "security-review.json").read_bytes() != Path("docs/pocketops/release/security-review.json").read_bytes():
        raise SystemExit("Handoff security evidence differs from the reviewed source")
    subprocess.run([sys.executable, "pocketops/ci/review-security-evidence.py", str(directory / apk)], check=True)
    validation = json.loads((directory / "sbom-validation.json").read_text())
    if (validation["status"] != "VERIFIED" or validation["commit"] != commit
            or "sha256:" + validation["apkSha256"] != files[apk][1]
            or "sha256:" + validation["sbomSha256"] != files["sbom.cdx.json"][1]):
        raise SystemExit("SBOM validation does not describe the release APK and SBOM")

    def check_tag():
        ref = json.loads(gh("api", f"{api}/git/ref/tags/{tag}"))["object"]
        if ref["type"] != "tag":
            raise SystemExit("An annotated Beta tag is required")
        obj = json.loads(gh("api", f"{api}/git/tags/{ref['sha']}"))["object"]
        if obj["type"] != "commit" or obj["sha"] != commit:
            raise SystemExit("Tag no longer points to the reviewed commit")

    def fetch_assets(release_id):
        pages = json.loads(gh("api", "--paginate", "--slurp", f"{api}/releases/{release_id}/assets"))
        observed = {}
        for page in pages:
            for item in page:
                name = item["name"]
                if (name in observed or item["state"] != "uploaded"
                        or files.get(name) != (item["size"], item["digest"])):
                    raise SystemExit(f"Unexpected or conflicting uploaded asset: {name}")
                observed[name] = item["browser_download_url"]
        return observed

    check_tag()
    pages = json.loads(gh("api", "--paginate", "--slurp", f"{api}/releases"))
    previous = [release for page in pages for release in page if release["tag_name"] == tag]
    if not previous:
        gh("release", "create", tag, "--repo", repo, "--verify-tag", "--target", commit,
           "--prerelease", "--draft", "--title", title, "--notes-file", str(directory / "beta-release-notes.md"))
    release_id = json.loads(gh("release", "view", tag, "--repo", repo, "--json", "apiUrl"))["apiUrl"].rsplit("/", 1)[1]
    record = json.loads(gh("api", f"{api}/releases/{release_id}"))
    if (record["name"] != title or record["tag_name"] != tag or not record["prerelease"]
            or record["target_commitish"] != commit):
        raise SystemExit("Existing release belongs to another publication")
    present = fetch_assets(release_id)
    missing = sorted(files.keys() - present.keys())
    if missing:
        if not record["draft"]:
            raise SystemExit("Published release differs from the reviewed assets")
        gh("release", "upload", tag, "--repo", repo, "--", *(str(directory / name) for name in missing))
    if fetch_assets(release_id).keys() != files.keys():
        raise SystemExit("Draft is missing verified assets")
    check_tag()
    if record["draft"]:
        gh("release", "edit", tag, "--repo", repo, "--draft=false", "--prerelease", "--latest=false")
    final = json.loads(gh("api", f"{api}/releases/tags/{tag}"))
    urls = fetch_assets(release_id)
    if final["id"] != int(release_id) or final["draft"] or not final["prerelease"] or urls.keys() != files.keys():
        raise SystemExit("Published pre-release could not be verified")
    for name, url in urls.items():
        if url != f"https://github.com/{repo}/releases/download/{tag}/{name}":
            raise SystemExit(f"Unexpected public URL: {name}")
    print(final["html_url"])
    print(f"Verified {len(files)} published asset sizes and SHA-256 digests")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
