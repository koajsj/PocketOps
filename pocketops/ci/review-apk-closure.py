"""Inventory one APK and gate publication on a reviewed, signed dependency closure."""
import argparse
import csv
import gzip
import json
import re
import struct
from collections import defaultdict
from pathlib import Path, PurePosixPath
from zipfile import ZipFile

from apk_evidence import (FLUTTER_ASSETS, FLUTTER_SHADER_INPUTS, FONT_SUFFIXES, LEGAL_NAME,
                          NOTICE_PATH, SHA256,
                          apk_entries, file_sha256, notice_bytes, payload_sha256, read_json, sha256,
                          signature_entry, write_json)
from material_icons import ICON_LICENSE, ICON_REF, icon_source_receipt
from review_apk_notice import FLUTTER_NOTICE_REVIEW, NOTICE_SOURCE_STATUSES, notice_provenance, source_matches_notice
from source_acquisition import ANDROID_ENGINE_INPUTS, is_gitiles_archive

ICON_LICENSE_ASSET = FLUTTER_ASSETS + ICON_LICENSE.relative_to("pocketops").as_posix()
REVIEW = Path("docs/pocketops/release/source-inputs.json")
SOURCE_ROOT = REVIEW.parent
PUB_LICENSE_REVIEW = Path("docs/pocketops/pub-license-evidence.json")
MAVEN_SOURCE_REVIEW = Path("docs/pocketops/maven-source-license-evidence.tsv")
ZLIB_SELECTION = Path("docs/pocketops/zlib-source-selection.json")
ZLIB_NOTICE = Path("docs/pocketops/notices/zlib-7eda07b.Zlib.txt")
KOTLIN_STDLIB_REF = "pkg:maven/org.jetbrains.kotlin/kotlin-stdlib@2.4.10"
KOTLIN_STDLIB_SOURCE_SHA256 = "5c4fa84ec945a63453e64bc0141c222ece806a2026c2961fe76b0be483896323"
KOTLIN_STDLIB_LICENSE = "Apache-2.0 AND BSD-3-Clause"
KOTLIN_STDLIB_NOTICES = {
    "kotlin-stdlib-2.4.10-gwt.APACHE-2.0.txt": "cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30",
    "kotlin-stdlib-2.4.10-threetenbp.BSD-3-Clause.txt": "d1bc53b493a3ab387b42717ed5c4b1976a5048996f81154278100bff86d39331",
}
FLUTTER_LICENSE_SEPARATOR = "\n" + "-" * 80 + "\n"
GENERATED_FLUTTER_ASSETS = {"AssetManifest.bin", "FontManifest.json", "NativeAssetsManifest.json"}
RELEASE_SIGNATURES = {"SIGNING_NOT_CONFIGURED", "RELEASE-KEY-SIGNED"}


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def canonical_hash(value):
    return sha256(json.dumps(value, separators=(",", ":"), sort_keys=True).encode())


def dex_classes(data):
    """Return class definitions, as opposed to referenced classes or DEX strings."""
    require(data.startswith(b"dex\n") and len(data) >= 112, "Invalid Android DEX header")
    strings_count, strings, types_count, types = struct.unpack_from("<4I", data, 56)
    count, definitions = struct.unpack_from("<2I", data, 96)
    require(strings + strings_count * 4 <= len(data) and types + types_count * 4 <= len(data)
            and definitions + count * 32 <= len(data), "Android DEX table exceeds its entry")
    read_uint = lambda offset: struct.unpack_from("<I", data, offset)[0]
    for index in range(count):
        type_idx = read_uint(definitions + index * 32)
        require(type_idx < types_count, "Invalid DEX class type index")
        string_idx = read_uint(types + type_idx * 4)
        require(string_idx < strings_count, "Invalid DEX string index")
        offset = read_uint(strings + string_idx * 4)
        for _ in range(5):
            require(offset < len(data), "Invalid DEX class descriptor offset")
            byte = data[offset]
            offset += 1
            if not byte & 0x80:
                break
        end = data.find(b"\0", offset)
        require(end > offset and data[offset:offset + 1] == b"L" and data[end - 1:end] == b";",
                "Invalid DEX class descriptor")
        yield data[offset + 1:end - 1].decode("utf-8", errors="surrogatepass") + ".class"


def flutter_sections(text):
    sections = defaultdict(set)
    bodies = {}
    for block in text.split(FLUTTER_LICENSE_SEPARATOR):
        labels, separator, license_text = block.lstrip("\n").partition("\n\n")
        require(separator and labels.strip() and license_text.strip(), "Malformed Flutter notice section")
        body = license_text.strip()
        digest = sha256(body.encode())
        bodies[digest] = body
        for label in labels.splitlines():
            sections[label].add(digest)
    return {label: sorted(digests) for label, digests in sorted(sections.items())}, bodies


def flutter_notice_sources(pub):
    # Reconcile the pinned Flutter collector's selected package files with the
    # emitted APK sections. The SDK's sky_engine LICENSE contains many labels.
    sources = defaultdict(lambda: defaultdict(list))
    for ref, record in sorted(pub.items()):
        legal = {notice["name"]: notice for notice in record["notices"]}
        selected = legal.get("NOTICES") or legal.get("LICENSE")
        if selected is None:
            continue
        package = ref.removeprefix("pkg:pub/").split("@", 1)[0]
        sections = notice_bytes(selected).decode("utf-8").split(FLUTTER_LICENSE_SEPARATOR)
        source = {"componentRef": ref, "file": selected["name"], "fileSha256": selected["sha256"]}
        for block in sections:
            labels, separator, body = block.partition("\n\n")
            if len(sections) == 1 or not separator:
                labels, body = package, block
            digest = sha256(body.strip().encode())
            for label in labels.splitlines():
                inputs = sources[label][digest]
                if source not in inputs:
                    inputs.append(source)
    return {label: dict(digests) for label, digests in sources.items()}


def archive_assets(apk, build, evidence_dir):
    classes = set()
    legal = {}
    with ZipFile(apk) as archive:
        for name in archive.namelist():
            if re.fullmatch(r"classes(?:[0-9]+)?\.dex", name):
                classes.update(dex_classes(archive.read(name)))
            if (LEGAL_NAME.fullmatch(PurePosixPath(name).name)
                    or name.startswith(FLUTTER_ASSETS + "assets/legal/")) and not name.endswith("/"):
                legal[name] = archive.read(name)
        with archive.open(NOTICE_PATH) as stored, gzip.GzipFile(fileobj=stored) as decoded:
            limit = 32 * 1024 * 1024
            flutter = decoded.read(limit + 1)
        require(0 < len(flutter) <= limit, "Flutter notices are empty or exceed the evidence limit")
    original_classes = set(classes)
    mapping = evidence_dir / "release-r8-mapping.txt"
    require(file_sha256(mapping) == build["r8MappingSha256"], "R8 mapping does not match the build evidence")
    for line in mapping.read_text().splitlines():
        mapped = re.fullmatch(r"([^ #]+) -> ([^ :]+):", line)
        if mapped and mapped[2].replace(".", "/") + ".class" in classes:
            original_classes.add(mapped[1].replace(".", "/") + ".class")
    return original_classes, legal, flutter


def flutter_asset_origins(payload, build, known_origins, legal):
    assets = {name: entry for name, entry in payload.items() if name.startswith(FLUTTER_ASSETS)}
    built = {f"assets/{item['path']}": {key: item[key] for key in ("size", "sha256")}
             for item in build["flutterAssetOutputs"]}
    require(assets == built, "APK Flutter assets differ from the recorded build outputs")
    origins = {}
    compiler = next((item for item in build["engineCache"] if item["path"].endswith("/linux-x64/impellerc")), None)
    for name in sorted(assets.keys() - known_origins.keys()):
        relative = name.removeprefix(FLUTTER_ASSETS)
        shader = build["shaderInputs"].get(relative)
        if relative in FLUTTER_SHADER_INPUTS and shader and compiler and shader["sha256"] != assets[name]["sha256"]:
            origins[name] = {"kind": "compiled-flutter-shader", "componentRefs": [shader["componentRef"]],
                             "input": shader, "compiler": compiler}
        elif name == NOTICE_PATH:
            origins[name] = {"kind": "generated-flutter-notices", "componentRefs": []}
        elif (name in legal and relative.startswith("assets/legal/")
              and (Path("pocketops") / relative).is_file()
              and file_sha256(Path("pocketops") / relative) == assets[name]["sha256"]):
            origins[name] = {"kind": "app-legal-text",
                             "componentRefs": [ICON_REF] if name == ICON_LICENSE_ASSET else []}
        elif relative in GENERATED_FLUTTER_ASSETS:
            origins[name] = {"kind": "generated-flutter-metadata", "componentRefs": []}
        else:
            origins[name] = {"kind": "unmatched-flutter-asset", "componentRefs": []}
    return origins


def native_origin(name, digest, build, maven_payloads):
    merged = build["nativeIntermediates"]["merged_native_libs"]
    stripped = build["nativeIntermediates"]["stripped_native_libs"]
    strip_matches = any(item["apkPath"] == name and item["sha256"] == digest for item in stripped)
    merged_digests = {item["sha256"] for item in merged if item["apkPath"] == name}
    if PurePosixPath(name).name == "libapp.so" and build["mode"] == "release":
        outputs = [item for item in build["flutterAotOutputs"] if item["apkPath"] == name]
        for item in outputs:
            if item["sha256"] == digest or (strip_matches and item["sha256"] in merged_digests):
                transform = "agp-strip" if item["sha256"] != digest else None
                return {"kind": "app-aot", "componentRefs": [ICON_REF], "includesApp": True,
                        "output": item, "transform": transform}
        return {"kind": "unmatched-aot", "componentRefs": []}
    matches = maven_payloads.get((PurePosixPath(name).name, digest), [])
    transform = None
    if not matches:
        if strip_matches:
            for merged_digest in sorted(merged_digests):
                matches = maven_payloads.get((PurePosixPath(name).name, merged_digest), [])
                if matches:
                    transform = {"kind": "agp-strip", "inputSha256": merged_digest, "outputSha256": digest}
                    break
    abi = name.split("/")[1]
    matches = [item for item in matches if abi in item["entry"].split("/") or
               item["ref"].startswith(f"pkg:maven/io.flutter/{abi.replace('-', '_')}_")]
    if matches:
        refs = {item["ref"] for item in matches}
        if PurePosixPath(name).name == "libflutter.so" and any(ref.startswith("pkg:maven/io.flutter/") for ref in refs):
            refs.add("flutter-engine")
        return {"kind": "maven-payload", "componentRefs": sorted(refs),
                "artifacts": matches, "transform": transform}
    return {"kind": "unmatched-native", "componentRefs": []}


def font_origin(name, digest, maven_payloads):
    file = PurePosixPath(name).name
    matches = maven_payloads.get((file, digest), [])
    if matches:
        return {"kind": "maven-payload", "componentRefs": sorted({item["ref"] for item in matches}),
                "artifacts": matches}
    return {"kind": "unmatched-font", "componentRefs": []}


def native_links(libraries, platform_libraries):
    links = {}
    bundled = defaultdict(dict)
    for name, elf in libraries.items():
        bundled[elf["abi"]][elf["soname"] or PurePosixPath(name).name] = name
    for name, elf in libraries.items():
        abi = elf["abi"]
        ndk_stubs = {PurePosixPath(item["path"]).name: item for item in platform_libraries[abi]}
        links[name] = {
            dependency: (
                {"kind": "apk-library", "path": bundled[abi][dependency]} if dependency in bundled[abi]
                else {"kind": "android-api-28-library", **ndk_stubs[dependency]} if dependency in ndk_stubs
                else {"kind": "unresolved"}
            )
            for dependency in elf["needed"]
        }
    return links


def rows_for_inputs(pub, maven, build, classes, flutter_notices):
    rows = {}
    texts = defaultdict(list)
    for ref, package in pub.items():
        name = ref.split("/", 1)[1].split("@", 1)[0]
        rows[ref] = {"disposition": package["scope"], "archive": package["archive"],
                     "notices": [], "flutterNoticeDigests": flutter_notices.get(name, [])}
        texts[ref].extend((item["name"], notice_bytes(item)) for item in package["notices"])
    artifacts = defaultdict(list)
    for item in maven["artifacts"]:
        artifacts[item["ref"]].append(item)
    for component in maven["modules"]:
        ref = component["ref"]
        files = artifacts[ref]
        rows[ref] = {"disposition": "runtime-input" if files else "metadata-only", "notices": [],
                     "artifactDigests": sorted({item["sha256"] for item in files}),
                     "dexClassMatches": sorted({name for item in files for name in item["classes"] if name in classes}),
                     "pom": component["pom"]}
        texts[ref].extend((f"{item['filename']}!/{notice['name']}", notice_bytes(notice))
                          for item in files for notice in item["notices"])
    rows["flutter-engine"] = {"disposition": "runtime-input", "notices": []}
    rows[ICON_REF] = {"disposition": "runtime-input", "notices": [],
                      "sourceRevision": build["materialIcons"]["revision"],
                      "observedLicense": "Apache-2.0",
                      "observedLicenseBasis": "Pinned SVG originals and upstream Apache-2.0 text"}
    rows["android-build-toolchain"] = {"disposition": "build-only", "notices": []}
    sky_engine = next((ref for ref in texts if ref.startswith("pkg:pub/sky_engine@")), None)
    if sky_engine:
        texts["flutter-engine"].extend(texts[sky_engine])
    texts[ICON_REF].append((ICON_LICENSE.name, ICON_LICENSE.read_bytes()))
    for ref, row in rows.items():
        row["notices"] = [{"name": name, "sha256": sha256(content)} for name, content in texts[ref]]
    grants = read_json(PUB_LICENSE_REVIEW)["components"]
    for ref, record in grants.items():
        if ref in pub and sorted({item["sha256"] for item in rows[ref]["notices"]}) == record["observedNoticeSha256"]:
            rows[ref]["observedLicense"] = record["license"]
            rows[ref]["observedLicenseBasis"] = record["basis"]
    return rows, texts


def observe_kotlin_source(rows, texts, source):
    if (KOTLIN_STDLIB_REF not in rows or not source
            or source.get("sha256") != KOTLIN_STDLIB_SOURCE_SHA256):
        return
    row = rows[KOTLIN_STDLIB_REF]
    for name, expected in KOTLIN_STDLIB_NOTICES.items():
        content = (SOURCE_ROOT.parent / "notices" / name).read_bytes()
        require(sha256(content) == expected, f"Kotlin stdlib source notice differs: {name}")
        texts[KOTLIN_STDLIB_REF].append((name, content))
        row["notices"].append({"name": name, "sha256": expected})
    row["observedLicense"] = KOTLIN_STDLIB_LICENSE
    row["observedLicenseBasis"] = "Pinned Kotlin source JAR and upstream GWT and ThreeTenBP attribution"


def attach_maven_sources(rows, observed):
    with MAVEN_SOURCE_REVIEW.open(newline="", encoding="utf-8") as stream:
        records = list(csv.DictReader(stream, delimiter="\t"))
    ledger = {record["component"]: record for record in records}
    require(len(records) == len(ledger), "Duplicate Maven source-license evidence")
    for ref, source in observed.items():
        if not ref.startswith("pkg:maven/") or ref not in rows or "sha256" not in source:
            continue
        evidence = {key: source[key] for key in ("source", "sha256", "status")}
        record = ledger.get(ref)
        if (record and record["source_jar_sha256"] == source["sha256"]
                and record["source_jar_url"] == source["source"]):
            evidence["licenseLead"] = {
                key: record[key] for key in (
                    "status", "license_or_pom_url", "license_or_pom_sha256", "notice_url", "notice_sha256",
                    "copyright_evidence",
                )
            }
        rows[ref]["mavenSourceEvidence"] = evidence


def maven_notice_material(rows):
    by_digest = defaultdict(set)
    for ref, row in rows.items():
        lead = row.get("mavenSourceEvidence", {}).get("licenseLead", {})
        for key in ("license_or_pom_sha256", "notice_sha256"):
            digest = lead.get(key, "")
            if SHA256.fullmatch(digest):
                by_digest[digest].add(ref)
    return {digest: sorted(refs) for digest, refs in sorted(by_digest.items())}


def check_review(report, rows, origins, android_payload, flutter_sections_by_label, flutter_bodies,
                 provenance, closure_hash, legal_gaps, support):
    if not REVIEW.is_file():
        return [
            *legal_gaps, f"Missing review: {REVIEW}",
            *(f"Incomplete component review: {ref}" for ref in sorted(rows)),
            *(f"Unreviewed Android payload origin: {name}" for name in sorted(android_payload)),
        ]
    approval = read_json(REVIEW)
    expected = approval.get("apkModes", {}).get(report["signature"])
    if not expected or expected.get("buildMode") != report["buildMode"]:
        return [*legal_gaps, f"Unreviewed APK build mode and signature: {report['buildMode']}/{report['signature']}"]
    gaps = list(legal_gaps)
    libraries = {name: digest for name, digest in report["libraries"].items()
                 if origins[name]["kind"] != "app-aot"}
    checks = {"libraries": libraries, "legalAndFontAssets": report["legalAndFontAssets"],
              "flutterNoticesSha256": report["flutterNoticesSha256"], "closureSha256": closure_hash}
    gaps.extend(f"Reviewed APK {key} differs" for key, actual in checks.items() if expected.get(key) != actual)
    sources = {row["id"]: row for row in approval.get("sources", [])}
    reviewed = expected.get("components", {})
    if set(reviewed) != set(rows):
        gaps.append("Reviewed component IDs differ from the exact input set")
    reviewed_payload = expected.get("androidPayload", {})
    if reviewed_payload.keys() != android_payload.keys():
        gaps.append("Reviewed Android payload paths differ from the APK entries")
    for name, origin in android_payload.items():
        record = reviewed_payload.get(name, {})
        refs = record.get("componentRefs")
        byte_matches = {match["ref"] for match in origin["mavenByteMatches"]}
        if (not isinstance(refs, list) or not refs or len(set(refs)) != len(refs)
                or not set(refs) <= (rows.keys() | {"pocketops-application"})
                or (byte_matches and not byte_matches.intersection(refs))
                or not record.get("basis", "").strip()):
            gaps.append(f"Unreviewed Android payload origin: {name}")
        else:
            origin.update(kind="reviewed-android-payload",
                          componentRefs=sorted(set(refs) - {"pocketops-application"}),
                          includesApp="pocketops-application" in refs,
                          basis=record["basis"])
            for ref in origin["componentRefs"]:
                rows[ref]["apkPaths"].append(name)
    flutter_labels = expected.get("flutterNoticeLabels", {})
    if set(flutter_labels) != set(flutter_sections_by_label):
        gaps.append("Reviewed Flutter attribution labels differ from the exact APK notices")
    for label, digests in flutter_sections_by_label.items():
        mappings = flutter_labels.get(label)
        if not isinstance(mappings, dict) or mappings.keys() != set(digests):
            gaps.append(f"Unmapped Flutter notice bodies: {label}")
            continue
        for digest, refs in mappings.items():
            if (not isinstance(refs, list) or not refs
                    or any(not isinstance(ref, str) or ref not in sources or ref == "pkg:pub/sky_engine@0.0.0"
                           or not source_matches_notice(provenance[label][digest], sources[ref]) for ref in refs)
                    or len(set(refs)) != len(refs)):
                gaps.append(f"Unverified source for Flutter notice: {label}/{digest}")
    notices_file = SOURCE_ROOT / "THIRD-PARTY-NOTICES.txt"
    reviewed_notices = notices_file.read_text(encoding="utf-8") if notices_file.is_file() else ""
    if not reviewed_notices.strip():
        gaps.append("Missing reviewed third-party notice text")
    missing_bodies = sorted(digest for digest, body in flutter_bodies.items() if body not in reviewed_notices)
    if missing_bodies:
        gaps.append(f"Reviewed notices omit {len(missing_bodies)} Flutter notice bodies: "
                    + ", ".join(missing_bodies[:5]))
    for ref, items in support.items():
        if ref.startswith("pkg:maven/"):
            for name, content in items:
                if content.decode("utf-8").replace("\r\n", "\n").strip() not in reviewed_notices:
                    gaps.append(f"Reviewed notices omit original Maven attribution: {ref} {name}")
    existing_notices = {file_sha256(path): path for path in sorted((SOURCE_ROOT.parent / "notices").glob("*.txt"))}
    for digest in maven_notice_material(rows):
        path = existing_notices.get(digest, SOURCE_ROOT / "maven-notices" / f"{digest}.txt")
        if not path.is_file() or file_sha256(path) != digest:
            gaps.append(f"Missing checksum-pinned Maven notice material: {digest}")
        elif path.read_text(encoding="utf-8").strip() not in reviewed_notices:
            gaps.append(f"Reviewed notices omit checksum-pinned Maven notice material: {digest}")
    for ref, row in rows.items():
        record = reviewed.get(ref, {})
        source = sources.get(ref, {})
        if (ref.startswith("pkg:maven/") and not ref.startswith("pkg:maven/io.flutter/")
                and row["artifactDigests"] and "licenseLead" not in row.get("mavenSourceEvidence", {})):
            gaps.append(f"Missing pinned Maven source and license ledger match: {ref}")
        distribution = record.get("disposition")
        if row["disposition"] == "runtime-input":
            allowed = {"distributed", "conservative-redistribution"}
        else:
            allowed = {row["disposition"]}
        license_text = source.get("license", "").strip()
        notice = source.get("notice", "").strip()
        observed_digests = sorted({item["sha256"] for item in row["notices"]} | set(row.get("flutterNoticeDigests", [])))
        if (distribution not in allowed or not record.get("basis", "").strip()
                or not license_text or license_text.upper() in {"UNKNOWN", "NOASSERTION", "UNRESOLVED", "NONE"}
                or (ref == ICON_REF and license_text != "Apache-2.0")
                or (ref == KOTLIN_STDLIB_REF and license_text != KOTLIN_STDLIB_LICENSE)
                or not source.get("copyright", "").strip() or not source.get("revision", "").strip()
                or not SHA256.fullmatch(source.get("sha256", ""))
                or not notice or notice not in reviewed_notices
                or record.get("noticeSha256") != sha256(notice.encode())
                or record.get("observedNoticeSha256", []) != observed_digests):
            gaps.append(f"Incomplete component review: {ref}")
        else:
            row["reviewedLicense"] = license_text
            row["reviewedDisposition"] = distribution
            row["reviewedSourceId"] = source["id"]
            if source["source"].startswith("https://"):
                row["reviewedSourceUrl"] = source["source"]
    return gaps


def unsigned_notice_evidence(directory, commit, required):
    path = directory / "maven-notice-originals.json"
    if not path.is_file():
        return {"status": "NOT_COLLECTED"}
    notices = read_json(path)
    require(notices["commit"] == commit and notices["ledgerSha256"] == file_sha256(MAVEN_SOURCE_REVIEW),
            "Maven originals refer to another commit or ledger")
    originals = {item["sha256"]: item for item in notices["originals"]}
    require(len(originals) == len(notices["originals"]), "Duplicate Maven original digest")
    local = {file_sha256(item) for item in MAVEN_SOURCE_REVIEW.parent.glob("notices/*.txt")}
    matches = {}
    for digest, refs in required.items():
        item = originals.get(digest, {})
        if not set(refs).issubset(item.get("components", [])):
            matches[digest] = "MISSING_COORDINATES"
        elif item["status"] == "EXISTING_ORIGINAL_MATCHED" and digest in local:
            matches[digest] = "REPOSITORY_BYTES_MATCHED"
        elif item["status"] == "SHA256_MATCHED":
            original = directory / "maven-notice-originals" / f"{digest}.txt"
            require(file_sha256(original) == digest, "Maven notice bytes differ from the collected digest")
            matches[digest] = "RUNNER_BYTES_MATCHED"
        else:
            matches[digest] = "NEEDS_EVIDENCE"
    return {"status": "NEEDS_DISTRIBUTION_REVIEW", "receiptSha256": file_sha256(path), "matches": matches}


def write_review_candidate(output, report, metadata, evidence, receipt, directory):
    sources = {item["id"]: item for item in receipt["sources"]}
    rows = evidence["components"]
    mappings = {}
    required_notices = maven_notice_material(rows)
    for label, bodies in evidence["flutterNoticeProvenance"].items():
        mappings[label] = {}
        for digest, origin in bodies.items():
            if origin.get("evidence_status") not in NOTICE_SOURCE_STATUSES:
                mappings[label][digest] = []
                continue
            refs = sorted(ref for ref, source in sources.items() if source_matches_notice(origin, source))
            if not refs:
                url = origin["source_archive"]
                revision = origin["revision"]
                ref = "notice-origin:" + canonical_hash([url, revision, origin["archive_sha256_or_tree_sha256"]])
                key = "archiveTreeSha256" if is_gitiles_archive(url, revision) else "sha256"
                sources[ref] = {"id": ref, "source": url, "revision": revision,
                                key: origin["archive_sha256_or_tree_sha256"], "status": "LEDGER_ONLY"}
                refs = [ref]
            mappings[label][digest] = refs
    components = {
        ref: {
            "observedDisposition": row["disposition"], "observedLicense": row.get("observedLicense"),
            "observedNoticeSha256": sorted({item["sha256"] for item in row["notices"]}
                                           | set(row.get("flutterNoticeDigests", []))),
        }
        for ref, row in rows.items()
    }
    candidate = {
        "apkSha256": report["apkSha256"],
        "certificateSha256": report["certificateSha256"], "payloadSha256": evidence["payloadSha256"],
        "flutterNoticeSourceLedgerSha256": evidence["flutterNoticeLedgerSha256"],
        "dependencyPins": {
            **{key: metadata[key] for key in ("pubLockSha256", "mavenLockSha256", "flutterFrameworkRevision",
                                              "flutterEngineRevision", "dartssh2SourceManifestSha256")},
            **{key: receipt[key] for key in ("gradleWrapper", "resolvedInventorySha256")},
        },
        "variantEvidence": {
            "signature": report["signature"], "buildMode": report["buildMode"],
            "closureSha256": evidence["closureSha256"], "flutterNoticesSha256": report["flutterNoticesSha256"],
            "libraries": {name: digest for name, digest in report["libraries"].items()
                          if evidence["nativeAndFontOrigins"][name]["kind"] != "app-aot"},
            "legalAndFontAssets": report["legalAndFontAssets"], "components": components,
            "androidPayload": evidence["androidPayloadOrigins"], "flutterNoticeLabels": mappings,
        },
        "mavenOriginalNoticeSha256": required_notices,
        "sourceCandidates": sorted(sources.values(), key=lambda item: item["id"]),
    }
    if report["signature"] == "RELEASE-KEY-SIGNED":
        write_json(output / "release-review-candidate.json", {
            **candidate, "status": "NEEDS_REVIEW", "reviewedSourceCommit": metadata["commit"],
        })
    else:
        write_json(output / "unsigned-source-review.json", {
            **candidate, "status": "UNSIGNED_NOT_FOR_RELEASE", "sourceCommit": metadata["commit"],
            "candidateSbomSha256": file_sha256(output / "sbom-apk.cdx.json"),
            "sourceReceiptSha256": file_sha256(directory / "pocketops-source-evidence.json"),
            "mavenOriginals": unsigned_notice_evidence(directory, metadata["commit"], required_notices),
        })


def write_reports(output, report, observed, maven, rows, support, gaps, evidence):
    write_json(output / "apk-closure.json", evidence)
    app = "pkg:generic/pocketops@" + report["version"]
    bom_components = []
    observed_components = {item["bom-ref"]: item for item in observed["components"]}
    maven_modules = {item["ref"]: item for item in maven["modules"]}
    for ref, row in sorted(rows.items()):
        original = observed_components.get(ref, {})
        component = {"type": "library", "bom-ref": ref, "name": original.get("name", ref),
                     "scope": "required" if row["disposition"] == "runtime-input" else "excluded"}
        component.update({key: original[key] for key in ("group", "purl", "version", "externalReferences") if key in original})
        if "sourceRevision" in row:
            component["version"] = row["sourceRevision"]
        properties = [*original.get("properties", []), {"name": "pocketops:apk:disposition", "value": row["disposition"]}]
        if row.get("artifactDigests"):
            properties.extend({"name": "pocketops:maven:variant-artifact-sha256", "value": digest}
                              for digest in row["artifactDigests"])
            properties.append({"name": "pocketops:dex:matched-class-count", "value": str(len(row["dexClassMatches"]))})
        if source := row.get("mavenSourceEvidence"):
            properties.extend({"name": f"pocketops:maven:source:{key}", "value": source[key]}
                              for key in ("source", "sha256", "status"))
        if "reviewedLicense" in row:
            component["licenses"] = [{"license": {"name": row["reviewedLicense"]}}]
            properties.append({"name": "pocketops:apk:reviewed-disposition", "value": row["reviewedDisposition"]})
            if url := row.get("reviewedSourceUrl"):
                refs = component.setdefault("externalReferences", [])
                if not any(item["url"] == url for item in refs):
                    refs.append({"type": "distribution", "url": url})
        elif "observedLicense" in row:
            component["licenses"] = [{"expression": row["observedLicense"]}]
            properties.extend([
                {"name": "pocketops:license:observed-text-grant", "value": row["observedLicense"]},
                {"name": "pocketops:license:observed-text-basis", "value": row["observedLicenseBasis"]},
            ])
        component["properties"] = properties
        bom_components.append(component)
    original_edges = {item["ref"]: item["dependsOn"] for item in observed["dependencies"]}
    deps = [{"ref": app, "dependsOn": sorted(
        {ref for ref in original_edges[observed["metadata"]["component"]["bom-ref"]] if ref.startswith("pkg:pub/")
         and rows[ref]["disposition"] == "runtime-input"} | set(maven["direct"]) | {"flutter-engine", ICON_REF}
    )}]
    for ref in sorted(rows):
        if ref in maven_modules:
            edges = maven_modules[ref]["dependsOn"]
        elif ref == "flutter-engine":
            edges = list(ANDROID_ENGINE_INPUTS)
        else:
            edges = original_edges.get(ref, [])
        deps.append({"ref": ref, "dependsOn": edges})
    assembly_files = []
    assembly_origins = evidence["nativeAndFontOrigins"] | evidence["flutterAssetOrigins"] | evidence["androidPayloadOrigins"]
    for name, origin in sorted(assembly_origins.items()):
        ref = "apk-file:" + name
        elf = report["nativeElf"].get(name)
        item = {
            "type": "file", "bom-ref": ref, "name": name, "scope": "required",
            "hashes": [{"alg": "SHA-256", "content": evidence["entries"][name]["sha256"]}],
            "properties": [{"name": "pocketops:apk:entry-origin", "value": origin["kind"]}],
        }
        if name == NOTICE_PATH:
            item["properties"].append({"name": "pocketops:notice-source-ledger-sha256",
                                       "value": evidence["flutterNoticeLedgerSha256"]})
        if origin.get("includesApp"):
            item["properties"].append({"name": "pocketops:apk:application-input", "value": "true"})
        if elf:
            item["properties"].extend(
                {"name": "pocketops:elf:" + key, "value": value}
                for key, value in elf.items() if key in {"abi", "architecture", "soname"} and value
            )
        assembly_files.append(item)
        deps[0]["dependsOn"].append(ref)
        deps.append({"ref": ref, "dependsOn": origin["componentRefs"]})
    deps[0]["dependsOn"].sort()
    write_json(output / "sbom-apk.cdx.json", {
        "bomFormat": "CycloneDX", "specVersion": "1.5", "version": 1,
        "metadata": {
            "lifecycles": [{"phase": "post-build"}],
            "component": {
                "name": "PocketOps Android", "type": "application", "bom-ref": app,
                "purl": app, "version": report["version"],
                "licenses": [{"license": {"name": "GNU Affero General Public License v3.0"}}],
                "hashes": [{"alg": "SHA-256", "content": report["apkSha256"]}],
                "components": assembly_files,
                "properties": [
                    {"name": "pocketops:apk:payload-sha256", "value": evidence["payloadSha256"]},
                    {"name": "pocketops:apk:closure-sha256", "value": evidence["closureSha256"]},
                ],
            },
        },
        "components": bom_components, "dependencies": deps,
        "compositions": [{"aggregate": "incomplete" if gaps else "complete", "assemblies": [app]}],
    })
    with (output / "apk-license-matrix.tsv").open("w", newline="", encoding="utf-8") as stream:
        table = csv.writer(stream, delimiter="\t", lineterminator="\n")
        table.writerow(["component", "disposition", "apk_paths", "dex_class_matches", "observed_notice_sha256",
                        "flutter_notice_sha256", "observed_license_text", "reviewed_license", "review_status"])
        for ref, row in sorted(rows.items()):
            table.writerow([ref, row.get("reviewedDisposition", row["disposition"]),
                            ",".join(row["apkPaths"]), len(row.get("dexClassMatches", [])),
                            ",".join(item["sha256"] for item in row["notices"]),
                            ",".join(row.get("flutterNoticeDigests", [])), row.get("observedLicense", ""),
                            row.get("reviewedLicense", ""),
                            "REVIEWED" if "reviewedLicense" in row else "NEEDS_EVIDENCE"])
    with (output / "THIRD-PARTY-NOTICES.apk.txt").open("wb") as stream:
        stream.write(b"PocketOps APK notice evidence (verbatim blocks; see apk-license-matrix.tsv for review status)\n")
        by_digest = defaultdict(list)
        texts = {}
        for ref, items in support.items():
            for name, content in items:
                digest = sha256(content)
                texts[digest] = content
                by_digest[digest].append(f"{ref} / {name}")
        for digest in sorted(texts):
            heading = "\n\n===== SHA-256 " + digest + " =====\n" + "\n".join(sorted(set(by_digest[digest]))) + "\n\n"
            stream.write(heading.encode())
            stream.write(texts[digest])
        stream.write(b"\n")
    unresolved = sum("reviewedLicense" not in row for row in rows.values())
    pub_runtime = sum(ref.startswith("pkg:pub/") and row["disposition"] == "runtime-input" for ref, row in rows.items())
    maven_files = len(maven["artifacts"])
    summary = ["# APK 闭包报告", "", f"- 状态 **{'BLOCKED' if gaps else 'REVIEWED'}**。",
               f"- APK SHA-256 `{report['apkSha256']}`，构建模式 `{report['buildMode']}`，签名类型 `{report['signature']}`。",
               f"- ZIP 文件 {len(evidence['entries'])} 项，原生库 {len(report['libraries'])} 项。",
               f"- Pub 运行时依赖 {pub_runtime} 项，Maven 解析组件 {len(maven['modules'])} 项，实际下载制品 {maven_files} 项。",
               f"- Flutter 通知署名 {len(evidence['flutterNoticeSections'])} 项，未完成逐组件许可审查 {unresolved} 项。",
               "- DEX 类命中和原生或字体字节溯源列于 JSON。Dart 运行时集合来自主依赖图，AOT 裁剪后的逐包保留情况需要独立证据。"]
    if gaps:
        summary.extend(["", "## 审核缺口", "", *[f"- {gap}" for gap in gaps]])
    (output / "sbom-summary.md").write_text("\n".join(summary) + "\n", encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    parser.add_argument("report", type=Path)
    parser.add_argument("evidence_dir", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--enforce", action="store_true")
    args = parser.parse_args()
    report = read_json(args.report)
    mode = report["buildMode"]
    require(mode == "release" and report["signature"] in RELEASE_SIGNATURES,
            "APK build mode and signature are inconsistent")
    if args.enforce:
        require(report["signature"] == "RELEASE-KEY-SIGNED", "Distribution requires a Release key")
    evidence_dir = args.evidence_dir
    output = args.output
    output.mkdir(parents=True, exist_ok=True)
    require(file_sha256(args.apk) == report["apkSha256"], "APK differs from the inspected digest")
    metadata = read_json(evidence_dir / "build-metadata.json")
    for filename, key, tracked in (
        ("pubspec.lock", "pubLockSha256", "pocketops/pubspec.lock"),
        ("gradle.lockfile", "mavenLockSha256", "pocketops/android/app/gradle.lockfile"),
    ):
        require(file_sha256(evidence_dir / filename) == metadata[key] == file_sha256(Path(tracked)),
                f"APK evidence has a different lock input: {filename}")
    document_names = [f"{mode}-apk-build-inputs.json", f"{mode}-maven-evidence.json", "pub-evidence.json",
                      "pub-dependencies.json", "gradle-build-evidence.json", "sbom.cdx.json"]
    input_digests = {filename: file_sha256(evidence_dir / filename) for filename in document_names}
    build, maven, pub, _, build_gradle, observed = [read_json(evidence_dir / name) for name in document_names]
    require(build["mode"] == maven["mode"] == mode, "APK evidence is for a different variant")
    require(build_gradle["gradle"] == metadata["gradle"], "Gradle evidence is for a different toolchain")
    entries = apk_entries(args.apk)
    payload = {name: item for name, item in entries.items() if not signature_entry(name)}
    require(payload == {name: item for name, item in build["entries"].items() if not signature_entry(name)},
            "Final APK content differs from the recorded build payload")
    require(payload_sha256(payload) == report["payloadSha256"], "APK payload digest differs from inspection")
    actual_native = {name: entry["sha256"] for name, entry in payload.items()
                     if re.fullmatch(r"lib/[^/]+/[^/]+\.so", name)}
    require(actual_native == report["libraries"], "APK native inventory differs from inspection")
    require(all(entries[name]["sha256"] == digest for name, digest in report["legalAndFontAssets"].items()),
            "APK font or notice bytes differ from inspection")
    classes, apk_legal, flutter = archive_assets(args.apk, build, evidence_dir)
    require(report["flutterNoticesSha256"] == sha256(flutter), "APK Flutter notices differ from inspection")
    flutter_labels, flutter_bodies = flutter_sections(flutter.decode("utf-8"))
    notice_sources = flutter_notice_sources(pub)
    provenance, open_notices = notice_provenance(flutter_labels)
    ledger_digest = file_sha256(FLUTTER_NOTICE_REVIEW)
    rows, support = rows_for_inputs(pub, maven, build, classes, flutter_labels)
    receipt_path = evidence_dir / "pocketops-source-evidence.json"
    source_receipt = read_json(receipt_path) if receipt_path.is_file() else {}
    if source_receipt:
        require(all(source_receipt[key] == metadata[key] for key in ("commit", "pubLockSha256", "mavenLockSha256"))
                and source_receipt["resolvedInventorySha256"] == input_digests["sbom.cdx.json"],
                "Source receipt is for a different commit or dependency inventory")
    source_inputs = {item["id"]: item for item in source_receipt.get("sources", [])}
    require(len(source_inputs) == len(source_receipt.get("sources", [])), "Duplicate source receipt IDs")
    attach_maven_sources(rows, source_inputs)
    source_gaps = []
    icons = icon_source_receipt()
    require(icons == build["materialIcons"], "Icon sources differ from the recorded build inputs")
    if source_receipt:
        require(source_inputs.get(ICON_REF) == icons, "Source receipt has different Material SVG inputs")
    require(ICON_LICENSE_ASSET in apk_legal and apk_legal[ICON_LICENSE_ASSET] == ICON_LICENSE.read_bytes(),
            "APK omits the original Material SVG license")
    observe_kotlin_source(rows, support, source_inputs.get(KOTLIN_STDLIB_REF))
    if KOTLIN_STDLIB_REF in rows and "observedLicense" not in rows[KOTLIN_STDLIB_REF]:
        source_gaps.append("Kotlin 标准库的 GWT 与 ThreeTenBP 归属缺少固定源 JAR 证据")
    engine_sources = {}
    for ref in ANDROID_ENGINE_INPUTS:
        source = source_inputs.get(ref, {})
        rows[ref] = {"disposition": "runtime-input", "notices": [],
                     "flutterNoticeDigests": flutter_labels.get("dart" if ref == "dart-sdk" else ref, [])}
        if source.get("revision"):
            rows[ref]["sourceRevision"] = source["revision"]
        archive_digest = source.get("archiveTreeSha256", source.get("sha256", ""))
        if (not re.fullmatch(r"[0-9a-f]{40}", source.get("revision", ""))
                or not SHA256.fullmatch(archive_digest)):
            source_gaps.append(f"缺少 Android 引擎输入的固定源码证据 `{ref}`")
            continue
        engine_sources[ref] = {"revision": source["revision"], "source": source["source"],
                               "contentSha256": archive_digest}
        if ref == "zlib":
            selection = read_json(ZLIB_SELECTION)
            if all(source.get(key) == selection[key] for key in ("revision", "source", "archiveTreeSha256")):
                original = ZLIB_NOTICE.read_bytes()
                require(sha256(original) == selection["licenseSha256"] == source["noticeSha256"]["LICENSE"],
                        "Pinned zlib source notice differs")
                support[ref].append(("LICENSE", original))
                rows[ref]["notices"].append({"name": "LICENSE", "sha256": sha256(original)})
            else:
                source_gaps.append("zlib 已变更，需重新核对可分发源码路径和通知")
    support["APK"] = [*sorted(apk_legal.items()), (NOTICE_PATH + " (decompressed)", flutter)]
    maven_payloads = defaultdict(list)
    maven_android_payloads = defaultdict(list)
    for artifact in maven["artifacts"]:
        for inner in artifact["payloads"]:
            maven_payloads[(PurePosixPath(inner["name"]).name, inner["sha256"])].append({
                "ref": artifact["ref"], "artifact": artifact["filename"], "artifactSha256": artifact["sha256"],
                "entry": inner["name"], "entrySha256": inner["sha256"],
            })
        for inner in artifact["androidPayloads"]:
            maven_android_payloads[(inner["name"], inner["sha256"])].append({
                "ref": artifact["ref"], "artifact": artifact["filename"],
                "artifactSha256": artifact["sha256"], **inner,
            })
    origins = {name: native_origin(name, digest, build, maven_payloads) for name, digest in actual_native.items()}
    origins.update({name: font_origin(name, entry["sha256"], maven_payloads)
                    for name, entry in payload.items() if PurePosixPath(name).suffix.lower() in FONT_SUFFIXES})
    asset_origins = flutter_asset_origins(payload, build, origins, apk_legal)
    android_payload = {name: {"kind": "unreviewed-android-payload", "componentRefs": [],
                              "mavenByteMatches": maven_android_payloads.get((name, entries[name]["sha256"]), [])}
                       for name in sorted(payload.keys() - origins.keys() - asset_origins.keys())}
    for row in rows.values():
        row["apkPaths"] = []
    for name, origin in {**origins, **asset_origins}.items():
        for ref in origin["componentRefs"]:
            rows[ref]["apkPaths"].append(name)
    gaps = [f"缺少 APK 文件的字节级来源证明 `{name}`" for name, item in {**origins, **asset_origins}.items()
            if item["kind"].startswith("unmatched-")]
    gaps.extend(source_gaps)
    gaps.extend(f"缺少 Flutter 通知的固定来源 `{pair}`" for pair in open_notices)
    observed_pairs = {(label, digest) for label, digests in flutter_labels.items() for digest in digests}
    input_pairs = {(label, digest) for label, digests in notice_sources.items() for digest in digests}
    if observed_pairs != input_pairs:
        gaps.append(f"Flutter 通知与 SDK 和 Pub 输入不一致：APK 独有 {len(observed_pairs - input_pairs)} 项，"
                    f"输入独有 {len(input_pairs - observed_pairs)} 项")
    links = native_links(report["nativeElf"], build["androidSystemLibraryStubs"])
    gaps.extend(f"缺少 ELF 动态依赖来源 `{name}` → `{dependency}`"
                for name, dependencies in links.items() for dependency, link in dependencies.items()
                if link["kind"] == "unresolved")
    flutter_refs = {ref for ref in rows if ref.startswith("pkg:maven/io.flutter/")}
    require(flutter_refs and all(ref.endswith("-" + metadata["flutterEngineRevision"]) for ref in flutter_refs),
            "Flutter Maven artifacts are inconsistent with the pinned engine revision")
    if not rows["flutter-engine"]["apkPaths"] or not rows["flutter-engine"]["notices"]:
        gaps.append("缺少 Flutter 引擎原生工件或 sky_engine 许可原文的对应证据")
    stable = {
        "mode": mode, "pubLock": metadata["pubLockSha256"], "mavenLock": metadata["mavenLockSha256"],
        "flutterEngine": metadata["flutterEngineRevision"], "flutterFramework": metadata["flutterFrameworkRevision"],
        "dartssh2Source": metadata["dartssh2SourceManifestSha256"],
        "artifactManifest": [{key: item[key] for key in ("ref", "filename", "sha256")}
                             for item in maven["artifacts"]],
        "buildClasspath": build_gradle, "pubGraph": input_digests["pub-dependencies.json"],
        "mavenGraph": maven["modules"], "notices": flutter_labels, "noticeSources": notice_sources,
        "flutterNoticeLedgerSha256": ledger_digest,
        "apkLegal": {name: sha256(data) for name, data in apk_legal.items()},
        "materialIcons": icons,
        "engineSources": engine_sources,
        "androidSystemLibraryStubs": build["androidSystemLibraryStubs"],
        "nativeAndFonts": {name: {"sha256": entries[name]["sha256"], "origin": item}
                           for name, item in origins.items() if item["kind"] != "app-aot"},
        "compiledShaders": {name: {"sha256": entries[name]["sha256"], "origin": item}
                            for name, item in asset_origins.items() if item["kind"] == "compiled-flutter-shader"},
        "androidPayloadPaths": sorted(android_payload),
        "componentNotices": {ref: row["notices"] for ref, row in rows.items()},
    }
    closure_hash = canonical_hash(stable)
    gaps = check_review(report, rows, origins, android_payload, flutter_labels, flutter_bodies,
                        provenance, closure_hash, gaps, support)
    evidence = {"apkSha256": report["apkSha256"], "certificateSha256": report["certificateSha256"],
                "signature": report["signature"], "commit": metadata["commit"], "mode": mode,
                "closureSha256": closure_hash, "inputDigests": input_digests, "entries": entries,
                "entryInventorySha256": canonical_hash(entries), "payloadSha256": payload_sha256(entries),
                "nativeAndFontOrigins": origins,
                "flutterAssetOrigins": asset_origins, "androidPayloadOrigins": android_payload,
                "nativeElf": report["nativeElf"], "nativeLinks": links, "flutterNoticeSections": flutter_labels,
                "flutterNoticeSources": notice_sources, "flutterNoticeProvenance": provenance,
                "flutterNoticeLedgerSha256": ledger_digest,
                "engineSources": engine_sources,
                "materialIconSourceReceipt": icons,
                "components": rows, "gaps": gaps, "status": "BLOCKED" if gaps else "REVIEWED"}
    write_reports(output, report, observed, maven, rows, support, gaps, evidence)
    if source_receipt and not args.enforce:
        write_review_candidate(output, report, metadata, evidence, source_receipt, evidence_dir)
    print(f"APK closure {evidence['status']}: {len(entries)} files, {len(rows)} components, {len(gaps)} gaps")
    if args.enforce and gaps:
        raise SystemExit("APK distribution closure is incomplete; see sbom-summary.md and apk-closure.json")


if __name__ == "__main__":
    main()
