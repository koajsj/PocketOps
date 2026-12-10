"""Require exact locked inputs and reviewed source and notice references for a tag."""
import hashlib
import json
import re
import shutil
import sys
import tempfile
from pathlib import Path
from urllib.parse import urlsplit

from source_acquisition import (
    DARTSSH_MANIFEST, DARTSSH_REF, DARTSSH_REVISION, SHA256, archive_tree_sha256, digest, download, file_checksums,
    inspect_archive, is_gitiles_archive, locked_pub_sources, verify_observed_source,
)

def component_index(inventory):
    rows = {item["bom-ref"]: item for item in inventory["components"]}
    if len(rows) != len(inventory["components"]):
        raise SystemExit("SBOM contains duplicate component IDs")
    return rows


audit = Path(sys.argv[1])
release = Path("docs/pocketops/release")
revision = json.loads((audit / "build-metadata.json").read_text())
review = json.loads((release / "source-inputs.json").read_text())
bom = json.loads((release / "sbom.cdx.json").read_text())
observed = json.loads((audit / "sbom.cdx.json").read_text())
apk = json.loads(Path("build-evidence/apk-report.json").read_text())
closure = json.loads(Path("build-evidence/apk-closure.json").read_text())
final_bom = json.loads(Path("build-evidence/sbom-apk.cdx.json").read_text())
source_receipt = json.loads((audit / "pocketops-source-evidence.json").read_text())

if (closure["status"] != "REVIEWED" or closure["gaps"]
        or closure["commit"] != revision["commit"] or closure["apkSha256"] != apk["apkSha256"]):
    raise SystemExit("Corresponding source requires the reviewed final APK closure")
if (final_bom["metadata"]["component"]["hashes"] != [{"alg": "SHA-256", "content": apk["apkSha256"]}]
        or final_bom["bomFormat"] != "CycloneDX" or not final_bom["compositions"]
        or any(item["aggregate"] != "complete" for item in final_bom["compositions"])):
    raise SystemExit("Complete final SBOM must match the inspected APK")
for key in ("commit", "pubLockSha256", "mavenLockSha256"):
    if source_receipt[key] != revision[key]:
        raise SystemExit(f"Source evidence disagrees with build metadata: {key}")

for lock, key in (("pubspec.lock", "pubLockSha256"), ("gradle.lockfile", "mavenLockSha256")):
    actual = digest(audit / lock)
    if actual != review[key] or actual != revision[key]:
        raise SystemExit(f"Unreviewed dependency lock: {lock}")
manifest = Path(DARTSSH_MANIFEST)
if digest(manifest) != review["dartssh2SourceManifestSha256"]:
    raise SystemExit("Embedded SSH source manifest was not reviewed")
if not digest(audit / "sbom.cdx.json") == review["resolvedInventorySha256"] == source_receipt["resolvedInventorySha256"]:
    raise SystemExit("Resolved runtime graph or artifact checksums differ from the reviewed inputs")
for key in ("flutterFrameworkRevision", "flutterEngineRevision"):
    if review[key] != revision[key] or not re.fullmatch(r"[0-9a-f]{40}", revision[key]):
        raise SystemExit(f"Unreviewed Flutter revision: {key}")
wrapper = file_checksums(Path("pocketops/android"))
if wrapper != review["gradleWrapper"] or wrapper != source_receipt["gradleWrapper"]:
    raise SystemExit("Generated Gradle wrapper differs from the reviewed release inputs")
if bom["bomFormat"] != "CycloneDX" or not bom["compositions"] or not all(
        item["aggregate"] == "complete" for item in bom["compositions"]):
    raise SystemExit("A reviewed, complete CycloneDX inventory is required")
if digest(release / "sbom.cdx.json") != review["sbomSha256"]:
    raise SystemExit("Reviewed SBOM checksum mismatch")

notice_bytes = (release / "THIRD-PARTY-NOTICES.txt").read_bytes()
if hashlib.sha256(notice_bytes).hexdigest() != review["noticesSha256"]:
    raise SystemExit("Reviewed notices checksum mismatch")
notices = notice_bytes.decode("utf-8")
if not notices.strip():
    raise SystemExit("Reviewed notices are missing")

reviewed = component_index(bom)
actual = component_index(final_bom)
if set(reviewed) != set(actual) or bom["dependencies"] != final_bom["dependencies"]:
    raise SystemExit("Reviewed components or dependency edges differ from the final APK inventory")
for ref, item in actual.items():
    for key in ("purl", "type", "name", "group", "version", "scope", "licenses"):
        if reviewed[ref].get(key) != item.get(key):
            raise SystemExit(f"Reviewed component does not match final SBOM: {ref} {key}")
if closure["mode"] != "release" or apk["buildMode"] != "release":
    raise SystemExit("Corresponding source requires an AOT Release build")

sources = review["sources"]
indexed = {item["id"]: item for item in sources}
pub_sources = locked_pub_sources(audit / "pubspec.lock")
expected = set(closure["components"]) | set(pub_sources) | {
    DARTSSH_REF, "flutter-engine", "material-icons", "android-build-toolchain", "dart-sdk", "skia", "icu", "boringssl",
}
if len(indexed) != len(sources) or not expected <= indexed.keys():
    raise SystemExit("Reviewed source references do not cover the inventory and toolchain")
framework_refs = {"pkg:pub/flutter@0.0.0", "pkg:pub/flutter_test@0.0.0", "pkg:pub/flutter_localizations@0.0.0"}
engine_refs = {"flutter-engine", "pkg:pub/sky_engine@0.0.0"} | {
    ref for ref in expected if ref.startswith("pkg:maven/io.flutter/")
}
observed_sources = {item["id"]: item for item in source_receipt["sources"]}
source_aliases = {
    **{ref: "flutter-framework" for ref in framework_refs},
    **{ref: "flutter-engine" for ref in engine_refs},
}
for ref in expected:
    verify_observed_source(ref, indexed[ref], observed_sources.get(source_aliases.get(ref, ref)))
for refs, pin in ((framework_refs, revision["flutterFrameworkRevision"]),
                  (engine_refs, revision["flutterEngineRevision"])):
    for ref in refs & indexed.keys():
        if (indexed[ref]["revision"] != pin
                or indexed[ref]["source"] != f"https://codeload.github.com/flutter/flutter/tar.gz/{pin}"):
            raise SystemExit(f"Reviewed Flutter source does not match the build: {ref}")
for ref, pinned in pub_sources.items():
    if any(indexed[ref][key] != value for key, value in pinned.items()):
        raise SystemExit(f"Reviewed source differs from the Pub lock: {ref}")
for asset in (Path("packages/dartssh2/LICENSE"), Path("pocketops/assets/legal/dartssh2-bcrypt-NOTICES.txt")):
    if asset.read_text(encoding="utf-8").strip() not in notices:
        raise SystemExit(f"Reviewed notices omit original attribution: {asset}")

required_sources = engine_refs | {"dart-sdk", "skia", "icu", "boringssl"} | (framework_refs - {"pkg:pub/flutter_test@0.0.0"}) | {
    component["purl"] for component in observed["components"]
    if component["purl"] in pub_sources and component.get("scope") == "required"
}
archives = {}
receipt = []
for item in sorted(sources, key=lambda entry: entry["id"]):
    ref = item["id"]
    license_id = item["license"].strip()
    if (not license_id or license_id.upper() in {
            "NONE", "UNKNOWN", "NOASSERTION", "UNRESOLVED", "TBD", "NEEDS_EVIDENCE", "BLOCKED",
        }
            or not item["revision"].strip() or not item["copyright"].strip()
            or not item["notice"].strip() or item["notice"] not in notices
            or not SHA256.fullmatch(item["sha256"]) or not item["deliveryBasis"].strip()):
        raise SystemExit(f"Incomplete source or attribution for {ref}")
    delivery = item["delivery"]
    if ref == DARTSSH_REF:
        if (delivery != "embedded" or item["source"] != DARTSSH_MANIFEST
                or item["revision"] != DARTSSH_REVISION or digest(manifest) != item["sha256"]):
            raise SystemExit("Reviewed entry does not match the embedded dartssh2 source")
        receipt.append({**item, "materializedPath": DARTSSH_MANIFEST})
        continue
    url = urlsplit(item["source"])
    if url.scheme != "https" or not url.hostname or url.username or url.password or url.query or url.fragment:
        raise SystemExit(f"A public pinned source URL is required for {ref}")
    if delivery not in ("archive", "reference"):
        raise SystemExit(f"Missing reviewed source distribution basis for {ref}")
    if ref in required_sources and delivery != "archive":
        raise SystemExit(f"Required source must ship inside the archive: {ref}")
    paths = item.get("sourcePaths")
    if paths is not None and (delivery != "archive" or not isinstance(paths, list) or not paths
                              or any(not isinstance(path, str) for path in paths)):
        raise SystemExit(f"Invalid selected archive paths: {ref}")
    if paths is not None and ref in pub_sources:
        expected_paths = {"lib", "pubspec.yaml", *observed_sources[ref]["noticeSha256"]}
        if not expected_paths <= set(paths):
            raise SystemExit(f"Selected Pub source must retain its library, manifest and root notices: {ref}")
    archives.setdefault(item["source"], []).append(item)

included = Path("upstream-sources")
with tempfile.TemporaryDirectory() as scratch:
    archive = Path(scratch) / "source"
    for url, entries in sorted(archives.items()):
        gitiles = is_gitiles_archive(url, entries[0]["revision"])
        hash_key = "archiveTreeSha256" if gitiles else "sha256"
        expected_digest = entries[0].get(hash_key, "")
        if not SHA256.fullmatch(expected_digest) or any(
                item.get(hash_key) != expected_digest or is_gitiles_archive(url, item["revision"]) != gitiles
                for item in entries):
            raise SystemExit(f"Conflicting checksums for archive {url}")
        if download(url, archive, timeout=300):
            raise SystemExit(f"Reviewed source archive is unavailable: {url}")
        downloaded_digest = digest(archive)
        if not gitiles and downloaded_digest != expected_digest:
            raise SystemExit(f"Reviewed source archive has a different SHA-256: {url}")
        shipped = [item for item in entries if item["delivery"] == "archive"]
        paths = sorted({path for item in shipped for path in item.get("sourcePaths", [])})
        if paths and not all("sourcePaths" in item for item in shipped):
            raise SystemExit(f"Source records disagree on full or selected delivery: {url}")
        hosts_pub = any(item["id"] in pub_sources for item in entries)
        selection = included / expected_digest if paths else None
        tree = {} if gitiles else None
        extension, original_notices = inspect_archive(
            archive, check_distribution=bool(shipped), collect_notices=True,
            notice_depth=1 if hosts_pub else 2, materialize_to=selection, source_paths=paths, tree_entries=tree,
        )
        if tree is not None and archive_tree_sha256(tree) != expected_digest:
            raise SystemExit(f"Reviewed Gitiles source archive has a different tree SHA-256: {url}")
        if hosts_pub and not original_notices:
            raise SystemExit(f"Reviewed locked Pub archive contains no original attribution: {url}")
        for name, content in original_notices.items():
            if content.decode("utf-8").replace("\r\n", "\n").strip() not in notices:
                raise SystemExit(f"Reviewed notices omit original upstream attribution: {url} {name}")
        destination = selection
        if shipped and destination is None:
            included.mkdir(exist_ok=True)
            destination = included / (downloaded_digest + extension)
            if not destination.exists():
                with archive.open("rb") as origin, destination.open("xb") as target:
                    shutil.copyfileobj(origin, target)
        for item in entries:
            path = destination.as_posix() if item["delivery"] == "archive" else None
            receipt.append({**item, "materializedPath": path, "downloadedSha256": downloaded_digest})
        archive.unlink()

output = Path("build-evidence") / "source-acquisition.json"
with output.open("x", encoding="utf-8") as result:
    json.dump({"commit": revision["commit"], "apkSha256": apk["apkSha256"],
               "closureSha256": closure["closureSha256"], "gradleWrapper": wrapper,
               "sources": sorted(receipt, key=lambda entry: entry["id"])},
              result, indent=2, sort_keys=True)
    result.write("\n")
print(f"Verified and materialized reviewed source for {len(indexed)} records")
