"""Require exact locked inputs and reviewed source and notice references for a tag."""
import hashlib
import json
import re
import shutil
import sys
import tempfile
from collections import defaultdict
from pathlib import Path
from urllib.parse import urlsplit

from apk_evidence import NOTICE_PATH, require_hosted_main, signature_entry, write_json
from material_icons import ICON_INDEX, ICON_LICENSE, ICON_REF, icon_source_receipt
from review_apk_notice import FLUTTER_NOTICE_REVIEW, source_matches_notice
from source_acquisition import (
    ANDROID_ENGINE_INPUTS, DARTSSH_MANIFEST, DARTSSH_REF, DARTSSH_REVISION, SHA256,
    WUFFS_MIRROR_REVISION, WUFFS_SOURCE_ID, WUFFS_SOURCE_REVISION, WUFFS_SOURCE_SHA256, WUFFS_SOURCE_URL,
    archive_tree_sha256, digest, download, file_checksums,
    inspect_archive, is_gitiles_archive, locked_pub_sources, verify_observed_source,
)

def validate_apk_sbom(bom, closure):
    app = bom["metadata"]["component"]
    properties = {row["name"]: row["value"] for row in app["properties"]}
    if (properties.get("pocketops:apk:payload-sha256") != closure["payloadSha256"]
            or properties.get("pocketops:apk:closure-sha256") != closure["closureSha256"]):
        raise SystemExit("APK SBOM has a different payload or closure digest")
    files = app["components"]
    components = bom["components"]
    component_refs = {row["bom-ref"] for row in components}
    identifiers = [app["bom-ref"], *(row["bom-ref"] for row in components), *(row["bom-ref"] for row in files)]
    edges = {row["ref"]: row["dependsOn"] for row in bom["dependencies"]}
    if (len(set(identifiers)) != len(identifiers) or len(edges) != len(bom["dependencies"])
            or edges.keys() != set(identifiers)
            or any(len(deps) != len(set(deps)) or not set(deps) <= edges.keys() for deps in edges.values())):
        raise SystemExit("APK SBOM dependency graph contains duplicate or unresolved references")
    origins = [closure[key] for key in ("nativeAndFontOrigins", "flutterAssetOrigins", "androidPayloadOrigins")]
    expected_files = origins[0] | origins[1] | origins[2]
    payload = {name for name in closure["entries"] if not signature_entry(name)}
    if (sum(map(len, origins)) != len(expected_files) or expected_files.keys() != payload
            or {row["name"] for row in files} != payload or len(files) != len(payload)
            or component_refs != closure["components"].keys()
            or not {row["bom-ref"] for row in files} <= set(edges[app["bom-ref"]])):
        raise SystemExit("APK SBOM does not contain every inspected non-signature file")
    for row in files:
        name = row["name"]
        if (row["hashes"] != [{"alg": "SHA-256", "content": closure["entries"][name]["sha256"]}]
                or edges[row["bom-ref"]] != expected_files[name]["componentRefs"]
                or ({"name": "pocketops:apk:application-input", "value": "true"} in row.get("properties", []))
                != expected_files[name].get("includesApp", False)):
            raise SystemExit(f"APK SBOM contradicts the file evidence: {name}")
    notice = next(row for row in files if row["name"] == NOTICE_PATH)
    if {"name": "pocketops:notice-source-ledger-sha256", "value": closure["flutterNoticeLedgerSha256"]} not in notice["properties"]:
        raise SystemExit("APK SBOM is missing its exact Flutter notice source ledger")
    if not app["licenses"] or any(not component.get("licenses") for component in components):
        raise SystemExit("APK SBOM has a component without reviewed license information")
    return {"componentCount": len(identifiers), "libraryCount": len(components), "fileCount": len(files),
            "dependencyNodeCount": len(edges)}


require_hosted_main()
audit = Path(sys.argv[1])
release = Path("docs/pocketops/release")
revision = json.loads((audit / "build-metadata.json").read_text())
review = json.loads((release / "source-inputs.json").read_text())
observed = json.loads((audit / "sbom.cdx.json").read_text())
apk = json.loads(Path("build-evidence/apk-report.json").read_text())
closure = json.loads(Path("build-evidence/apk-closure.json").read_text())
final_bom_path = Path("build-evidence/sbom-apk.cdx.json")
final_bom = json.loads(final_bom_path.read_text())
source_receipt = json.loads((audit / "pocketops-source-evidence.json").read_text())

if (closure["status"] != "REVIEWED" or closure["gaps"]
        or closure["commit"] != revision["commit"] or closure["apkSha256"] != apk["apkSha256"]):
    raise SystemExit("Corresponding source requires the reviewed final APK closure")
if digest(FLUTTER_NOTICE_REVIEW) != closure["flutterNoticeLedgerSha256"]:
    raise SystemExit("APK closure has a different Flutter notice source ledger")
if (final_bom["metadata"]["component"]["hashes"] != [{"alg": "SHA-256", "content": apk["apkSha256"]}]
        or final_bom["bomFormat"] != "CycloneDX" or final_bom["specVersion"] != "1.5"
        or final_bom["compositions"] != [{"aggregate": "complete", "assemblies": [
            final_bom["metadata"]["component"]["bom-ref"]]}]):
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
if not digest(release / "sbom.cdx.json") == review["sbomSha256"] == digest(final_bom_path):
    raise SystemExit("Regenerated APK SBOM is not byte-identical to the reviewed SBOM")

notice_bytes = (release / "THIRD-PARTY-NOTICES.txt").read_bytes()
if hashlib.sha256(notice_bytes).hexdigest() != review["noticesSha256"]:
    raise SystemExit("Reviewed notices checksum mismatch")
notices = notice_bytes.decode("utf-8")
if not notices.strip():
    raise SystemExit("Reviewed notices are missing")

validation = validate_apk_sbom(final_bom, closure)
if closure["mode"] != "release" or apk["buildMode"] != "release":
    raise SystemExit("Corresponding source requires an AOT Release build")

sources = review["sources"]
indexed = {item["id"]: item for item in sources}
pub_sources = locked_pub_sources(audit / "pubspec.lock")
expected = set(closure["components"]) | set(pub_sources) | {
    DARTSSH_REF, "flutter-engine", ICON_REF, "android-build-toolchain", WUFFS_SOURCE_ID,
} | set(ANDROID_ENGINE_INPUTS)
mappings = review["apkModes"][apk["signature"]]["flutterNoticeLabels"]
notice_refs = {ref for bodies in mappings.values() for refs in bodies.values() for ref in refs}
if len(indexed) != len(sources) or indexed.keys() != expected | notice_refs:
    raise SystemExit("Reviewed source references do not cover the inventory and toolchain")
framework_refs = {"pkg:pub/flutter@0.0.0", "pkg:pub/flutter_localizations@0.0.0"}
engine_refs = {"flutter-engine", "pkg:pub/sky_engine@0.0.0"} | {
    ref for ref in expected if ref.startswith("pkg:maven/io.flutter/")
}
observed_sources = {item["id"]: item for item in source_receipt["sources"]}
if len(observed_sources) != len(source_receipt["sources"]):
    raise SystemExit("Source evidence contains duplicate source IDs")
icons = icon_source_receipt()
if (icons != observed_sources[ICON_REF] or icons != closure["materialIconSourceReceipt"]
        or any(indexed[ICON_REF][key] != icons[key] for key in ("revision", "source", "sha256"))):
    raise SystemExit("Reviewed Material SVG sources differ from the compiled icon inputs")
wuffs = indexed[WUFFS_SOURCE_ID]
if (observed_sources["wuffs"]["revision"] != WUFFS_MIRROR_REVISION
        or (wuffs["revision"], wuffs["source"], wuffs["sha256"])
        != (WUFFS_SOURCE_REVISION, WUFFS_SOURCE_URL, WUFFS_SOURCE_SHA256)):
    raise SystemExit("Wuffs requires the authoring source used for the pinned generated C mirror")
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
for asset in (
    Path("packages/dartssh2/LICENSE"),
    Path("pocketops/assets/legal/dartssh2-bcrypt-NOTICES.txt"),
    ICON_LICENSE,
    Path("docs/pocketops/notices/kotlin-stdlib-2.4.10-gwt.APACHE-2.0.txt"),
    Path("docs/pocketops/notices/kotlin-stdlib-2.4.10-threetenbp.BSD-3-Clause.txt"),
    Path("docs/pocketops/notices/zlib-7eda07b.Zlib.txt"),
):
    if asset.read_text(encoding="utf-8").strip() not in notices:
        raise SystemExit(f"Reviewed notices omit original attribution: {asset}")

required_sources = engine_refs | set(ANDROID_ENGINE_INPUTS) | {WUFFS_SOURCE_ID} | framework_refs | {
    component["purl"] for component in observed["components"]
    if component["purl"] in pub_sources and component.get("scope") == "required"
} | {ref for ref, row in closure["components"].items()
     if ref.startswith("pkg:maven/") and row["artifactDigests"]}
shader_files = defaultdict(dict)
for asset in closure["flutterAssetOrigins"].values():
    if asset["kind"] == "compiled-flutter-shader":
        shader = asset["input"]
        ref = shader["componentRef"]
        source = indexed[ref]["source"]
        file = shader["path"]
        if ref in framework_refs:
            file = f"flutter-{revision['flutterFrameworkRevision']}/packages/flutter/{file}"
        shader_files[source][file] = shader["sha256"]
notice_locations = defaultdict(set)
for label, sections in closure["flutterNoticeProvenance"].items():
    for body, origin in sections.items():
        for ref in mappings[label][body]:
            if ref == DARTSSH_REF or not source_matches_notice(origin, indexed[ref]):
                continue
            path = origin["source_path"]
            if origin["evidence_status"] == "LOCKED_SDK_NOTICE":
                path = f"flutter-{origin['revision']}/{path}"
            notice_locations[origin["source_archive"]].add(path)
archives = {}
receipt = []
metadata_refs = {}
zlib_selection = json.loads(Path("docs/pocketops/zlib-source-selection.json").read_bytes())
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
    if ref == ICON_REF:
        if delivery != "embedded" or license_id != "Apache-2.0" or item.get("sourcePaths") is not None:
            raise SystemExit("Material Icons must use the embedded Apache-2.0 SVG sources")
        receipt.append({**item, "materializedPath": ICON_INDEX.as_posix(), "dartSha256": icons["dartSha256"]})
        continue
    url = urlsplit(item["source"])
    if url.scheme != "https" or not url.hostname or url.username or url.password or url.query or url.fragment:
        raise SystemExit(f"A public pinned source URL is required for {ref}")
    if delivery not in ("archive", "reference"):
        raise SystemExit(f"Missing reviewed source distribution basis for {ref}")
    if ref in required_sources and delivery != "archive":
        raise SystemExit(f"Required source must ship inside the archive: {ref}")
    paths = item.get("sourcePaths")
    if ref == "zlib" and any(item.get(key) != zlib_selection[key]
                             for key in ("revision", "source", "archiveTreeSha256", "sourcePaths")):
        raise SystemExit("Reviewed zlib paths differ from the pinned source selection")
    observed_input = observed_sources.get(ref, {})
    if ref == "zlib" and observed_input["noticeSha256"]["LICENSE"] != zlib_selection["licenseSha256"]:
        raise SystemExit("The zlib license differs from the pinned source selection")
    if observed_input.get("kind") == "maven-pom":
        row = closure["components"][ref]
        if (row["disposition"] != "metadata-only" or row["apkPaths"] or row["artifactDigests"]
                or delivery != "reference" or paths is not None
                or any(item[key] != observed_input[key] for key in ("source", "revision", "sha256"))
                or item["sha256"] != row["pom"]["sha256"]):
            raise SystemExit(f"Maven metadata is not distributed source: {ref}")
        metadata_refs[ref] = item
        continue
    if (ref.startswith("pkg:maven/") and not ref.startswith("pkg:maven/io.flutter/")
            and ref in required_sources and (paths is not None
                or observed_input.get("status") != "SOURCE_JAR_OBSERVED_PENDING_REVIEW"
                or any(item[key] != observed_input.get(key) for key in ("source", "revision", "sha256")))):
        raise SystemExit(f"Distributed Maven input requires its complete, checksum-pinned source JAR: {ref}")
    if paths is not None and (delivery != "archive" or not isinstance(paths, list) or not paths
                              or any(not isinstance(path, str) for path in paths)):
        raise SystemExit(f"Invalid selected archive paths: {ref}")
    if paths is not None and ref in pub_sources:
        expected_paths = {"lib", "pubspec.yaml", *observed_sources[ref]["noticeSha256"]}
        if not expected_paths <= set(paths):
            raise SystemExit(f"Selected Pub source must retain its library, manifest and root notices: {ref}")
    if paths is not None and ref == "rapidjson" and not {
            "include/rapidjson", "BUILD.gn", "LICENSE", "license.txt"} <= set(paths):
        raise SystemExit("Selected RapidJSON source must retain its headers, GN build file and root notices")
    if paths is not None and ref == WUFFS_SOURCE_ID and not {
            f"wuffs-{WUFFS_SOURCE_REVISION}/{name}"
            for name in ("LICENSE", "cmd", "go.mod", "go.sum", "internal", "lang", "lib", "script", "std")
    } <= set(paths):
        raise SystemExit("Selected Wuffs source must retain its language, generator and build inputs")
    archives.setdefault(item["source"], []).append(item)

included = Path("upstream-sources")
with tempfile.TemporaryDirectory() as scratch:
    archive = Path(scratch) / "source"
    for ref, item in sorted(metadata_refs.items()):
        if download(item["source"], archive, timeout=30) or digest(archive) != item["sha256"]:
            raise SystemExit(f"Resolved Maven metadata is unavailable or changed: {ref}")
        receipt.append({**item, "materializedPath": None, "downloadedSha256": item["sha256"]})
        archive.unlink()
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
            required_files=shader_files.get(url), notice_paths=notice_locations.get(url, ()),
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
write_json(Path("build-evidence/sbom-validation.json"), {
    "status": "VERIFIED", "commit": revision["commit"], "apkSha256": apk["apkSha256"],
    "sbomSha256": digest(Path("build-evidence/sbom-apk.cdx.json")), "closureSha256": closure["closureSha256"],
    "flutterNoticeLedgerSha256": closure["flutterNoticeLedgerSha256"],
    "gradleVerificationSha256": digest(Path("build-evidence/gradle-verification.json")),
    "expatEvidenceSha256": digest(Path("build-evidence/expat-evidence.json")),
    "checks": ["exact-reviewed-sbom-bytes", "component-and-edge-agreement", "complete-composition", "apk-file-hashes-and-origins",
               "reviewed-component-licenses", "locked-source-and-notice-agreement"],
    **validation,
})
print(f"Verified and materialized reviewed source for {len(indexed)} records")
