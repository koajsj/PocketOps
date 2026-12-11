"""Bind the pinned Expat source assessment to the native libraries of one APK."""

import argparse
import re
from pathlib import Path, PurePosixPath
from zipfile import ZipFile

from apk_evidence import SHA256, file_sha256, read_json, sha256, write_json

ENGINE = "4d35714800b9266b6693a58e1225ecd7e9e45ed7"
ENGINE_DEPS_SHA256 = "24c5a2504705ae5442d7250f6c9e79ba613b9d6ea28240bcb2d50148a1e7449b"
EXPAT = "8e49998f003d693213b538ef765814c7d21abada"
EXPAT_TREE_SHA256 = "9acb8299c198644df104d580bf5d71d34ab36784e262e77b12bd9daedbc4f8e2"
EXPAT_SOURCE = (
    "https://chromium.googlesource.com/external/github.com/libexpat/libexpat/"
    f"+archive/{EXPAT}.tar.gz"
)
AFFECTED_CVES = """
CVE-2025-59375 CVE-2025-66382 CVE-2026-115506 CVE-2026-118370 CVE-2026-124317
CVE-2026-128241 CVE-2026-134703 CVE-2026-137951 CVE-2026-137992 CVE-2026-139881
CVE-2026-141595 CVE-2026-141596 CVE-2026-24515 CVE-2026-25210 CVE-2026-32776
CVE-2026-32777 CVE-2026-32778 CVE-2026-41080 CVE-2026-45186 CVE-2026-50219
CVE-2026-56131 CVE-2026-56132 CVE-2026-56403 CVE-2026-56404 CVE-2026-56405
CVE-2026-56406 CVE-2026-56407 CVE-2026-56408 CVE-2026-56409 CVE-2026-56410
CVE-2026-56411 CVE-2026-56412 CVE-2026-66046 CVE-2026-72522 CVE-2026-76641
CVE-2026-76957 CVE-2026-77214 CVE-2026-93990
""".split()
ABI_MODULES = {"arm64-v8a": "arm64_v8a_release", "x86_64": "x86_64_release"}
EXPAT_NAME = re.compile(r"(?:^|[/_.-])(?:lib)?expat(?=[_.-]|$)", re.IGNORECASE)
NATIVE_PATH = re.compile(r"lib/[^/]+/[^/]+\.so")
# Corroborating binary data only. LTO and symbol stripping can hide evidence.
PARSER_MARKERS = {
    "invalidToken": b"not well-formed (invalid token)\0",
    "asynchronousEntity": b"asynchronous entity\0",
    "unexpectedState": b"unexpected parser state\0",
    "unboundPrefix": b"unbound prefix\0",
}


def recorded_origin(name, digest, maven, build, revision):
    abi = name.split("/")[1]
    ref = f"pkg:maven/io.flutter/{ABI_MODULES[abi]}@1.0.0-{revision}"
    intermediate = build["nativeIntermediates"]
    possible_inputs = {digest}
    if any(item["apkPath"] == name and item["sha256"] == digest
           for item in intermediate["stripped_native_libs"]):
        possible_inputs.update(item["sha256"] for item in intermediate["merged_native_libs"]
                               if item["apkPath"] == name)
    origins = []
    for artifact in maven["artifacts"]:
        if artifact["ref"] != ref:
            continue
        for entry in artifact["payloads"]:
            if entry["sha256"] in possible_inputs and entry["name"] == name:
                origins.append({"coordinate": ref, "archiveSha256": artifact["sha256"],
                                "entry": entry["name"], "entrySha256": entry["sha256"],
                                "agpStrip": entry["sha256"] != digest})
    return origins


def source_receipt(directory, commit):
    path = directory / "pocketops-source-evidence.json"
    if not path.is_file():
        return {"status": "NOT_COLLECTED"}
    receipt = read_json(path)
    sources = {item["id"]: item for item in receipt["sources"]}
    expat = sources.get("expat", {})
    if (len(sources) != len(receipt["sources"]) or receipt["commit"] != commit
            or sources.get("flutter-engine-DEPS", {}).get("sha256") != ENGINE_DEPS_SHA256
            or expat.get("revision") != EXPAT or expat.get("source") != EXPAT_SOURCE
            or expat.get("archiveTreeSha256") != EXPAT_TREE_SHA256
            or not SHA256.fullmatch(expat.get("noticeSha256", {}).get("COPYING", ""))):
        return {"status": "UNVERIFIED"}
    return {"status": "SOURCE_TREE_MATCHED", "archiveTreeSha256": expat["archiveTreeSha256"],
            "copyingSha256": expat["noticeSha256"]["COPYING"]}


def collect(apk, report, directory):
    apk_digest = file_sha256(apk)
    if apk_digest != report["apkSha256"] or report["buildMode"] != "release":
        raise SystemExit("Expat evidence requires the exact inspected Release APK")
    metadata = read_json(directory / "build-metadata.json")
    revision = metadata["flutterEngineRevision"]
    build = read_json(directory / "release-apk-build-inputs.json")
    maven = read_json(directory / "release-maven-evidence.json")
    native = {}
    with ZipFile(apk) as archive:
        paths = [name for name in archive.namelist() if NATIVE_PATH.fullmatch(name)]
        if len(paths) != len(set(paths)) or set(paths) != set(report["nativeElf"]):
            raise SystemExit("Native APK entries differ from the inspection record")
        for name in sorted(paths):
            entry = archive.getinfo(name)
            if not 0 < entry.file_size <= 128 * 1024 * 1024:
                raise SystemExit(f"Native APK entry exceeds the Expat inspection limit: {name}")
            content = archive.read(entry)
            digest = sha256(content)
            elf = report["nativeElf"][name]
            if not content.startswith(b"\x7fELF") or digest != elf["sha256"]:
                raise SystemExit(f"Expat evidence does not match inspected library: {name}")
            libraries = [PurePosixPath(name).name, elf["soname"] or "", *elf["needed"]]
            native[name] = {
                "sha256": digest,
                "expatNamedLibraries": sorted({item for item in libraries if EXPAT_NAME.search(item)}),
                "expatParserMarkers": sorted(key for key, value in PARSER_MARKERS.items() if value in content),
                "expatDynamicSymbols": elf["expatDynamicSymbols"],
            }
            if name in {f"lib/{abi}/libflutter.so" for abi in ABI_MODULES}:
                native[name]["engineOrigins"] = recorded_origin(name, digest, maven, build, revision)
    engines = [native.get(f"lib/{abi}/libflutter.so", {}) for abi in ABI_MODULES]
    origins = all(len(engine.get("engineOrigins", [])) == 1 for engine in engines)
    known = revision == ENGINE
    if not known:
        status = "BLOCKED_UNREVIEWED_ENGINE"
    elif not origins:
        status = "BLOCKED_UNPROVEN_LINKAGE"
    else:
        status = "BLOCKED_AFFECTED_PIN"
    return {
        "schemaVersion": 1, "status": status, "sourceCommit": metadata["commit"],
        "apkSha256": apk_digest, "payloadSha256": report["payloadSha256"],
        "certificateSha256": report["certificateSha256"], "engineRevision": revision,
        "nativeLibraries": native, "reachability": "APP_INPUT_PATH_NOT_VERIFIED",
        "expatSource": {
            "version": "2.7.1", "revision": EXPAT, "url": EXPAT_SOURCE,
            "engineDepsSha256": ENGINE_DEPS_SHA256,
            "advisoryQueryDate": "2026-12-11", "osvCommitMatches": AFFECTED_CVES,
            "candidateSourceReceipt": source_receipt(directory, metadata["commit"]),
        } if known else None,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    parser.add_argument("apk_report", type=Path)
    parser.add_argument("evidence_dir", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--enforce", action="store_true")
    args = parser.parse_args()
    evidence = collect(args.apk, read_json(args.apk_report), args.evidence_dir)
    write_json(args.output, evidence)
    print(f"Expat evidence {evidence['status']}: {args.output}")
    if args.enforce and evidence["status"].startswith("BLOCKED_"):
        raise SystemExit("Public release requires a reviewed engine without unresolved Expat advisories or linkage")


if __name__ == "__main__":
    main()
