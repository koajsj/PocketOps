"""Require exact locked inputs and reviewed source and notice references for a tag."""
import hashlib
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path
from urllib.parse import urlparse

audit = Path(sys.argv[1])
release = Path("docs/pocketops/release")
revision = json.loads((audit / "build-metadata.json").read_text())
review = json.loads((release / "source-inputs.json").read_text())
bom = json.loads((release / "sbom.cdx.json").read_text())
observed = json.loads((audit / "sbom.cdx.json").read_text())

for lock, key in (("pubspec.lock", "pubLockSha256"), ("gradle.lockfile", "mavenLockSha256")):
    digest = hashlib.sha256((audit / lock).read_bytes()).hexdigest()
    if digest != review[key] or digest != revision[key]:
        raise SystemExit(f"Unreviewed dependency lock: {lock}")
if review["flutterEngineRevision"] != revision["flutterEngineRevision"]:
    raise SystemExit("Unreviewed Flutter engine revision")
if bom["bomFormat"] != "CycloneDX" or not any(
        item["aggregate"] == "complete" for item in bom["compositions"]):
    raise SystemExit("A reviewed, complete CycloneDX inventory is required")
if hashlib.sha256((release / "sbom.cdx.json").read_bytes()).hexdigest() != review["sbomSha256"]:
    raise SystemExit("Reviewed SBOM checksum mismatch")

notice_bytes = (release / "THIRD-PARTY-NOTICES.txt").read_bytes()
if hashlib.sha256(notice_bytes).hexdigest() != review["noticesSha256"]:
    raise SystemExit("Reviewed notices checksum mismatch")
notices = notice_bytes.decode("utf-8")
if not notices.strip():
    raise SystemExit("Reviewed notices are missing")

reviewed = {item["purl"] for item in bom["components"]}
known = {item["purl"] for item in observed["components"]}
if not known <= reviewed:
    raise SystemExit("Resolved components are missing from the reviewed inventory")

sources = review["sources"]
indexed = {item["id"]: item for item in sources}
expected = reviewed | {"flutter-engine", "material-icons", "android-build-toolchain"}
if len(indexed) != len(sources) or not expected <= indexed.keys():
    raise SystemExit("Reviewed source references do not cover the inventory and toolchain")
archives = {}
for item in sources:
    license_id = item["license"].strip()
    if (not license_id or license_id.upper() in {"NONE", "UNKNOWN", "NOASSERTION", "UNRESOLVED"}
            or not item["revision"].strip() or not item["copyright"].strip()
            or not item["notice"].strip() or item["notice"] not in notices
            or not re.fullmatch(r"[0-9a-f]{64}", item["sha256"])):
        raise SystemExit(f"Incomplete source or attribution for {item['id']}")
    url = urlparse(item["source"])
    if item["source"] == "docs/pocketops/dartssh2-source.sha256":
        pin = "57603cc503dcaf28b9bcf9b1dd8ea8c4803b400d"
        digest = hashlib.sha256(Path(item["source"]).read_bytes()).hexdigest()
        if item["id"] != "pkg:pub/dartssh2@2.22.5" or item["revision"] != pin or digest != item["sha256"]:
            raise SystemExit("Reviewed entry does not match the embedded dartssh2 source")
        continue
    if url.scheme != "https" or not url.hostname or url.username or url.password or url.query or url.fragment:
        raise SystemExit(f"A public pinned source URL is required for {item['id']}")
    previous = archives.setdefault(item["source"], item["sha256"])
    if previous != item["sha256"]:
        raise SystemExit(f"Conflicting archive digests for {item['id']}")

with tempfile.TemporaryDirectory() as scratch:
    archive = Path(scratch) / "source"
    for index, (url, digest) in enumerate(archives.items(), start=1):
        result = subprocess.run([
            "curl", "--fail", "--silent", "--location", "--max-redirs", "4",
            "--proto", "=https", "--proto-redir", "=https", "--connect-timeout", "20",
            "--max-time", "360", "--max-filesize", "2147483648", "--output", str(archive), url,
        ])
        if result.returncode:
            raise SystemExit(f"Reviewed source archive {index} is unavailable")
        with archive.open("rb") as content:
            if hashlib.file_digest(content, "sha256").hexdigest() != digest:
                raise SystemExit(f"Reviewed source archive {index} has a different SHA-256")
        archive.unlink()
print(f"Reviewed lock checksums, notices and {len(indexed)} source references")
