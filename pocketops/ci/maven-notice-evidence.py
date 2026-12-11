"""Retrieve and check pinned Maven source notices on the GitHub runner."""
import base64
import binascii
import csv
import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from apk_evidence import SHA256, file_sha256, require_hosted_main, sha256, write_json

LEDGER = Path("docs/pocketops/maven-source-license-evidence.tsv")
GITILES_LICENSE = re.compile(
    r"https://android\.googlesource\.com/platform/frameworks/support/\+/[0-9a-f]{40}/LICENSE\.txt"
)
GITHUB_LICENSE = re.compile(
    r"https://github\.com/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/blob/"
    r"([0-9a-f]{40})/((?:license/)?(?:LICENSE(?:\.txt)?|NOTICE\.txt|COPYING))"
)


def retrieve(source):
    gitiles = GITILES_LICENSE.fullmatch(source)
    github = GITHUB_LICENSE.fullmatch(source)
    if gitiles:
        url = source + "?format=TEXT"
    elif github:
        url = "https://raw.githubusercontent.com/" + "/".join(github.groups())
    else:
        return "UNSUPPORTED_SOURCE", None
    result = subprocess.run([
        "curl", "--disable", "--silent", "--show-error", "--fail", "--location", "--max-redirs", "2",
        "--proto", "=https", "--proto-redir", "=https", "--connect-timeout", "5",
        "--max-time", "12", "--max-filesize", "262144", "--", url,
    ], capture_output=True)
    if result.returncode:
        return "SOURCE_UNAVAILABLE", None
    try:
        content = base64.b64decode(b"".join(result.stdout.split()), validate=True) if gitiles else result.stdout
        content.decode("utf-8")
    except (binascii.Error, UnicodeDecodeError):
        return "INVALID_NOTICE_TEXT", None
    return "RETRIEVED", content


def collect(expected, sources, existing, originals):
    receipt = {"sha256": expected, "components": sorted({ref for refs in sources.values() for ref in refs}),
               "origins": sorted(sources), "attempts": {}}
    if expected in existing:
        return {**receipt, "status": "EXISTING_ORIGINAL_MATCHED", "repositoryFile": str(existing[expected])}
    for source in sorted(sources):
        status, content = retrieve(source)
        if content is not None:
            status = "SHA256_MATCHED" if sha256(content) == expected else "SHA256_MISMATCH"
        receipt["attempts"][source] = status
        if status == "SHA256_MATCHED":
            path = originals / f"{expected}.txt"
            path.write_bytes(content)
            return {**receipt, "status": status, "matchedOrigin": source, "artifactFile": path.name}
    return {**receipt, "status": "NEEDS_EVIDENCE"}


def main(output):
    require_hosted_main()
    sources = {}
    with LEDGER.open(newline="", encoding="utf-8") as stream:
        for row in csv.DictReader(stream, delimiter="\t"):
            for field in ("license_or_pom", "notice"):
                checksum, url = row[field + "_sha256"], row[field + "_url"]
                if SHA256.fullmatch(checksum):
                    sources.setdefault(checksum, {}).setdefault(url, set()).add(row["component"])
    existing = {file_sha256(path): path for path in sorted(LEDGER.parent.glob("notices/*.txt"))}
    originals = output / "maven-notice-originals"
    originals.mkdir()
    with ThreadPoolExecutor(max_workers=8) as pool:
        jobs = [pool.submit(collect, checksum, entries, existing, originals)
                for checksum, entries in sorted(sources.items())]
        results = [job.result() for job in jobs]
    write_json(output / "maven-notice-originals.json", {
        "status": "NEEDS_DISTRIBUTION_REVIEW",
        "commit": os.environ["GITHUB_SHA"],
        "ledgerSha256": file_sha256(LEDGER),
        "originals": results,
    })
    matched = sum(row["status"] != "NEEDS_EVIDENCE" for row in results)
    print(f"Maven notice originals matched {matched}/{len(results)} pinned digests")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
