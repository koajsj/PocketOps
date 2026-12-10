"""Require exact locked inputs and reviewed source and notice references for a tag."""
import hashlib
import json
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import zipfile
from pathlib import Path, PurePosixPath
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
manifest = Path("docs/pocketops/dartssh2-source.sha256")
if hashlib.sha256(manifest.read_bytes()).hexdigest() != review["dartssh2SourceManifestSha256"]:
    raise SystemExit("Embedded SSH source manifest was not reviewed")
if hashlib.sha256((audit / "sbom.cdx.json").read_bytes()).hexdigest() != review["resolvedInventorySha256"]:
    raise SystemExit("Resolved runtime graph or artifact checksums differ from the reviewed inputs")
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
    delivery = item.get("delivery")
    if item["source"] == "docs/pocketops/dartssh2-source.sha256":
        if delivery != "embedded":
            raise SystemExit("dartssh2 already ships as exact embedded source")
        pin = "57603cc503dcaf28b9bcf9b1dd8ea8c4803b400d"
        digest = hashlib.sha256(Path(item["source"]).read_bytes()).hexdigest()
        if item["id"] != "pkg:pub/dartssh2@2.22.5" or item["revision"] != pin or digest != item["sha256"]:
            raise SystemExit("Reviewed entry does not match the embedded dartssh2 source")
        continue
    if url.scheme != "https" or not url.hostname or url.username or url.password or url.query or url.fragment:
        raise SystemExit(f"A public pinned source URL is required for {item['id']}")
    if delivery not in ("archive", "reference") or not item.get("deliveryBasis", "").strip():
        raise SystemExit(f"Missing reviewed source distribution basis for {item['id']}")
    archive_record = archives.setdefault(item["source"], (item["sha256"], set()))
    if archive_record[0] != item["sha256"]:
        raise SystemExit(f"Conflicting archive digests for {item['id']}")
    archive_record[1].add(delivery)

excluded_hashes = {
    "f56f70226f098b4896e406e152ad77706359fd9f6008e2315ce0da08438d51b1",
    "2749e35fd01554387119b02194438d83d679bc781a89b5376ad76fb718411877",
}

def check_member(name, size, open_content):
    path = PurePosixPath(name)
    if path.is_absolute() or "\\" in name or ".." in path.parts or re.search(
        r"(?:^|/)(?:libproot(?:-loader)?\.so|fl_build|\.gitmodules|\.env|key\.properties|local\.properties)(?:$|/)",
        name, re.IGNORECASE,
    ):
        raise SystemExit(f"Excluded source archive member: {name}")
    if size in {321784, 18296}:
        with open_content() as content:
            if hashlib.file_digest(content, "sha256").hexdigest() in excluded_hashes:
                raise SystemExit(f"Excluded ELF in dependency source archive: {name}")

def source_archive_format(path):
    if zipfile.is_zipfile(path):
        with zipfile.ZipFile(path) as archive:
            for member in archive.infolist():
                check_member(member.filename, member.file_size, lambda: archive.open(member))
        return ".zip"
    try:
        with tarfile.open(path, mode="r:*") as archive:
            for member in archive:
                check_member(member.name, member.size if member.isfile() else 0,
                             lambda: archive.extractfile(member))
    except tarfile.TarError as error:
        raise SystemExit("Unsupported required source archive format") from error
    return ".tar-archive"

included = Path("upstream-sources")
with tempfile.TemporaryDirectory() as scratch:
    archive = Path(scratch) / "source"
    for index, (url, (digest, delivery)) in enumerate(archives.items(), start=1):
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
        if "archive" in delivery:
            included.mkdir(exist_ok=True)
            destination = included / (digest + source_archive_format(archive))
            if not destination.exists():
                with archive.open("rb") as origin, destination.open("xb") as target:
                    shutil.copyfileobj(origin, target)
        archive.unlink()
print(f"Reviewed lock checksums, notices and {len(indexed)} source references")
