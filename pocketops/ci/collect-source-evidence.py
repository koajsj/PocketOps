"""Collect upstream source and notice evidence without declaring license closure."""

import concurrent.futures
import hashlib
import json
import re
import sys
import tempfile
import zipfile
from pathlib import Path, PurePosixPath

from source_acquisition import (
    DARTSSH_MANIFEST, DARTSSH_REF, DARTSSH_REVISION, ENGINE_SOURCE_CHECKOUTS, deps_git_checkouts,
    archive_tree_sha256, digest, download, engine_archive_urls, file_checksums, inspect_archive,
    is_gitiles_archive, locked_pub_sources,
)

audit = Path(sys.argv[1])
destination = Path(sys.argv[2])
metadata = json.loads((audit / "build-metadata.json").read_text(encoding="utf-8"))
inventory = json.loads((audit / "sbom.cdx.json").read_text(encoding="utf-8"))
components = {component["purl"]: component for component in inventory["components"]}
pub_sources = locked_pub_sources(audit / "pubspec.lock")
hosted = {
    ref for ref, component in components.items()
    if {"name": "pocketops:pub:origin", "value": "hosted"} in component.get("properties", [])
}
if set(pub_sources) != hosted:
    raise SystemExit("Published Pub archive coordinates do not cover the resolved hosted lock")


def verify_pub(task):
    ref, record = task
    with tempfile.TemporaryDirectory() as scratch:
        archive = Path(scratch) / "source.tar.gz"
        if download(record["source"], archive, timeout=30):
            return {"id": ref, **record, "status": "BLOCKED_SOURCE_UNAVAILABLE"}, {}
        if digest(archive) != record["sha256"]:
            raise SystemExit(f"Hosted source checksum differs from the lock: {ref}")
        _, notices = inspect_archive(archive, collect_notices=True)
    checksums = {PurePosixPath(name).name: hashlib.sha256(data).hexdigest() for name, data in notices.items()}
    expected = {
        item["name"].removeprefix("pocketops:license-file-sha256:"): item["value"]
        for item in components[ref]["properties"] if item["name"].startswith("pocketops:license-file-sha256:")
    }
    status = ("SOURCE_AND_NOTICES_VERIFIED" if checksums and checksums == expected
              else "NEEDS_NOTICE_REVIEW")
    return {"id": ref, **record, "status": status, "noticeSha256": checksums,
            "resolvedNoticeSha256": expected}, notices


def verify_maven(module):
    ref = module["ref"]
    version = module["version"]
    group = module["group"].replace(".", "/")
    name = module["name"]
    artifact = f"{group}/{name}/{version}/{name}-{version}"
    urls = [f"{base.rstrip('/')}/{artifact}-sources.jar" for base in module["repositories"]]
    if ref.startswith("pkg:maven/io.flutter/"):
        # The engine checkout is the source for binary-only Flutter Maven artifacts.
        return {"id": ref, "revision": version, "engineSource": "flutter-engine",
                "status": "PENDING_ENGINE_SOURCE_REVIEW"}, {}
    with tempfile.TemporaryDirectory() as scratch:
        archive = Path(scratch) / "sources.jar"
        for url in urls:
            if download(url, archive, timeout=15):
                continue
            _, notices = inspect_archive(archive, collect_notices=True, notice_depth=4)
            checksums = {name: hashlib.sha256(data).hexdigest() for name, data in notices.items()}
            return {
                "id": ref, "revision": version, "source": url, "sha256": digest(archive),
                "noticeSha256": checksums, "status": "SOURCE_JAR_OBSERVED_PENDING_REVIEW",
            }, notices
    return {"id": ref, "revision": version, "sourcesAttempted": urls, "status": "NEEDS_EXACT_SOURCE"}, {}


def observe_input(label, revision, url, *, font_asset=False, source_archive=False):
    with tempfile.TemporaryDirectory() as scratch:
        upstream = Path(scratch) / "upstream"
        record = {"id": label, "revision": revision, "source": url}
        if download(url, upstream, timeout=180 if source_archive else 30):
            return {**record, "status": "NEEDS_UPSTREAM_EVIDENCE"}, {}
        record.update(sha256=digest(upstream), status="INPUT_OBSERVED_PENDING_REVIEW")
        if font_asset:
            _, notices = inspect_archive(upstream, collect_notices=True, notice_depth=2)
            with zipfile.ZipFile(upstream) as archive:
                record["fontSha256"] = {
                    name: hashlib.sha256(archive.read(name)).hexdigest()
                    for name in sorted(archive.namelist()) if name.lower().endswith((".otf", ".ttf"))
                }
            return record, notices
        if source_archive:
            tree = {} if is_gitiles_archive(url, revision) else None
            _, notices = inspect_archive(upstream, collect_notices=True, notice_depth=2, tree_entries=tree)
            if tree is not None:
                record["archiveTreeSha256"] = archive_tree_sha256(tree)
            record["noticeSha256"] = {name: hashlib.sha256(data).hexdigest() for name, data in notices.items()}
            return record, notices
        return record, {label: upstream.read_bytes()}


maven = {}
for variant in ("debug", "release"):
    graph = json.loads((audit / f"{variant}-maven-evidence.json").read_text(encoding="utf-8"))
    repositories = [item["url"] for item in graph["repositoryCandidates"] if item["url"].startswith("https://")]
    for module in graph["modules"]:
        group = module["group"]
        owned = ("https://dl.google.com/dl/android/maven2"
                 if group.startswith(("androidx.", "com.android.", "com.google.android.")) else
                 "https://repo.maven.apache.org/maven2")
        ordered = sorted(repositories, key=lambda url: (url.rstrip("/") != owned, url))
        maven[module["ref"]] = {**module, "repositories": ordered}

framework = metadata["flutterFrameworkRevision"]
engine = metadata["flutterEngineRevision"]
font_url = metadata["flutterMaterialFontsArchive"]
font_revision = re.fullmatch(
    r"https://storage\.googleapis\.com/flutter_infra_release/flutter/fonts/([0-9a-f]{40})/fonts\.zip", font_url,
)
if not font_revision or any(not re.fullmatch(r"[0-9a-f]{40}", ref) for ref in (engine, framework)):
    raise SystemExit("Expected pinned Flutter engine and Material font input coordinates")
base = "https://raw.githubusercontent.com/flutter/flutter"
engine_deps = observe_input("flutter-engine-DEPS", engine, f"{base}/{engine}/DEPS")
engine_checkouts = (deps_git_checkouts(engine_deps[1]["flutter-engine-DEPS"].decode("utf-8"))
                    if engine_deps[1] else [])
checkout_index = {item["checkout"]: item for item in engine_checkouts}


def observe_engine_component(source_id, checkout):
    entry = checkout_index.get(checkout)
    if entry is None:
        return {"id": source_id, "checkout": checkout, "status": "NEEDS_ENGINE_DEPS_PIN"}, {}
    urls = list(engine_archive_urls(source_id, entry))
    for url in urls:
        record, notices = observe_input(source_id, entry["revision"], url, source_archive=True)
        if "sha256" in record:
            return {**entry, **record}, notices
    return {"id": source_id, **entry, "sourcesAttempted": urls, "status": "NEEDS_UPSTREAM_EVIDENCE"}, {}


with concurrent.futures.ThreadPoolExecutor(max_workers=12) as pool:
    pub_tasks = [pool.submit(verify_pub, item) for item in sorted(pub_sources.items())]
    maven_tasks = [pool.submit(verify_maven, maven[ref]) for ref in sorted(maven)]
    flutter_tasks = [
        pool.submit(observe_input, "flutter-framework-LICENSE", framework, f"{base}/{framework}/LICENSE"),
        pool.submit(observe_input, "flutter-engine-LICENSE", engine, f"{base}/{engine}/engine/src/flutter/LICENSE"),
        pool.submit(observe_input, "material-icons-sdk-archive", font_revision[1], font_url, font_asset=True),
        pool.submit(observe_input, "flutter-framework", framework,
                    f"https://codeload.github.com/flutter/flutter/tar.gz/{framework}", source_archive=True),
        pool.submit(observe_input, "flutter-engine", engine,
                    f"https://codeload.github.com/flutter/flutter/tar.gz/{engine}", source_archive=True),
        *(pool.submit(observe_engine_component, source_id, checkout)
          for source_id, checkout in sorted(ENGINE_SOURCE_CHECKOUTS.items())),
    ]
    records = [engine_deps, *(task.result() for task in [*pub_tasks, *maven_tasks, *flutter_tasks])]
(docs := destination.parent / "source-license-evidence").mkdir()
for record, notices in records:
    for name, data in notices.items():
        filename = re.sub(r"[^a-zA-Z0-9_.-]", "_", f"{record['id']}-{name}")
        with (docs / filename).open("xb") as output:
            output.write(data)
source_receipt = {
    "status": "INCOMPLETE",
    "commit": metadata["commit"],
    "pubLockSha256": digest(audit / "pubspec.lock"),
    "mavenLockSha256": digest(audit / "gradle.lockfile"),
    "resolvedInventorySha256": digest(audit / "sbom.cdx.json"),
    "gradleWrapper": file_checksums(Path("pocketops/android")),
    "engineDepsGitCheckouts": engine_checkouts,
    "sources": [
        {"id": DARTSSH_REF, "source": DARTSSH_MANIFEST, "revision": DARTSSH_REVISION,
         "sha256": digest(Path(DARTSSH_MANIFEST)), "status": "EMBEDDED"},
        *(record for record, _ in records),
    ],
}
destination.write_text(json.dumps(source_receipt, indent=2, sort_keys=True) + "\n", encoding="utf-8")
print(f"Recorded evidence for {len(source_receipt['sources'])} source inputs pending license closure")
