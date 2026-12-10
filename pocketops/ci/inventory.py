"""Collect resolved Pub and Android runtime inputs without copying cache paths."""
import hashlib
import json
import os
import re
import subprocess
import sys
from pathlib import Path
from urllib.parse import unquote, urlparse

from apk_evidence import LEGAL_NAME, SHA256, file_sha256, pub_lock, text_evidence, write_json


def package_root(config, uri):
    parts = urlparse(uri)
    if parts.scheme == "file":
        return Path(unquote(parts.path)).resolve()
    if not parts.scheme:
        return (config.parent / unquote(uri)).resolve()
    raise SystemExit(f"Unexpected package root protocol: {parts.scheme}")


out = Path(sys.argv[1]).resolve()
out.mkdir(parents=True, exist_ok=True)
flutter = Path(os.environ["POCKETOPS_FLUTTER"]).resolve()
config = Path("pocketops/.dart_tool/package_config.json")
pub = json.loads((out / "pub-dependencies.json").read_text())
packages = {
    item["name"]: item for item in pub["packages"]
    if item["kind"] != "root"
}
root_package = next(item for item in pub["packages"] if item["kind"] == "root")
direct_main = set(root_package["directDependencies"])
direct_dev = set(root_package["devDependencies"])
lock = pub_lock(Path("pocketops/pubspec.lock"))
if set(lock) != set(packages):
    raise SystemExit("The resolved Pub graph does not match the lock package set")
runtime = set()
pending = list(direct_main)
while pending:
    name = pending.pop()
    if name not in runtime:
        runtime.add(name)
        pending.extend(packages[name].get("dependencies", []))

def pub_ref(name):
    return f"pkg:pub/{name}@{packages[name]['version']}"

app_ref = f"pkg:generic/pocketops@{root_package['version']}"
dependencies = [
    {"ref": app_ref, "dependsOn": sorted(map(pub_ref, direct_main | direct_dev))},
    *({"ref": pub_ref(name), "dependsOn": sorted(map(pub_ref, item.get("dependencies", [])))}
      for name, item in sorted(packages.items())),
]
components = []
notices = []
pub_evidence = {}
for package in json.loads(config.read_text())["packages"]:
    name = package["name"]
    if name not in packages:
        continue
    root = package_root(config, package["rootUri"])
    locked = packages[name]
    version = locked["version"]
    pin = lock[name]
    if (pin["version"], pin["source"]) != (version, locked["source"]):
        raise SystemExit(f"Resolved package differs from the Pub lock: {name}")
    archive = None
    if locked["source"] == "hosted":
        if pin["url"] != "https://pub.dev" or not SHA256.fullmatch(pin["sha256"]):
            raise SystemExit(f"Unapproved Pub hosted origin: {name}")
        archive = {"url": f"{pin['url']}/api/archives/{name}-{version}.tar.gz", "sha256": pin["sha256"]}
    if locked["source"] == "sdk" and not root.is_relative_to(flutter):
        raise SystemExit(f"Unapproved SDK source for {name}")
    if locked["source"] == "hosted" and not root.is_relative_to(Path(os.environ["PUB_CACHE"]).resolve()):
        raise SystemExit(f"Unapproved hosted source for {name}")
    if locked["source"] == "path" and root != Path("packages/dartssh2").resolve():
        raise SystemExit(f"Unapproved path source for {name}")
    if locked["source"] not in ("sdk", "path", "hosted"):
        raise SystemExit(f"Unapproved dependency source for {name}")
    license_files = sorted(path for path in root.iterdir()
                           if path.is_file() and LEGAL_NAME.fullmatch(path.name))
    evidence = [text_evidence(path.name, path.read_bytes()) for path in license_files]
    if name == "dartssh2":
        extra = Path("pocketops/assets/legal/dartssh2-bcrypt-NOTICES.txt")
        evidence.append(text_evidence(extra.as_posix(), extra.read_bytes()))
    pub_evidence[pub_ref(name)] = {"source": locked["source"], "archive": archive,
                                   "scope": "runtime-input" if name in runtime else "dev-only",
                                   "notices": evidence}
    for path in license_files:
        notices.append(f"--- {name} {version} / {path.name} ---\n{path.read_text(errors='replace')}")
    components.append({
        "type": "library", "name": name, "version": version,
        "purl": pub_ref(name), "bom-ref": pub_ref(name),
        "scope": "required" if name in runtime else "excluded",
        "properties": [
            {"name": "pocketops:pub:dependency",
             "value": ("direct-main" if name in direct_main else
                       "direct-dev" if name in direct_dev else
                       "transitive-main" if name in runtime else "transitive-dev")},
            {"name": "pocketops:pub:origin", "value": locked["source"]},
            *({"name": "pocketops:license-file-sha256:" + item["name"], "value": item["sha256"]}
              for item in evidence),
        ],
        "externalReferences": ([{"type": "distribution", "url": archive["url"],
                                 "hashes": [{"alg": "SHA-256", "content": archive["sha256"]}]}]
                               if archive else []),
    })

if set(pub_evidence) != {pub_ref(name) for name in packages}:
    raise SystemExit("Resolved Pub packages are missing from package_config.json")
write_json(out / "pub-evidence.json", pub_evidence)
(out / "third-party-pub-notices.txt").write_text("\n\n".join(notices) + "\n")
(out / "pubspec.lock").write_bytes(Path("pocketops/pubspec.lock").read_bytes())
ref = subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip()
build_info = json.loads(subprocess.check_output(
    ["flutter", "--version", "--machine"], text=True
))
(out / "build-metadata.json").write_text(json.dumps({
    "commit": ref,
    "upstream": "2aa0fbf04f4aba90172ab2a0d1dc5b24854f1e15",
    "dartssh2": "57603cc503dcaf28b9bcf9b1dd8ea8c4803b400d",
    "flutter": build_info["frameworkVersion"],
    "flutterFrameworkRevision": build_info["frameworkRevision"],
    "flutterEngineRevision": build_info["engineRevision"],
    "flutterMaterialFontsArchive": "https://storage.googleapis.com/" +
        (flutter / "bin/internal/material_fonts.version").read_text().strip(),
    "dart": build_info["dartSdkVersion"],
    "gradle": "9.8.0", "agp": "9.4.1", "kotlin": "2.3.21",
    "androidCompileSdk": "37.0", "androidBuildTools": "36.1.0",
    "androidNdk": "28.2.13676358",
    "pubLockSha256": hashlib.sha256((out / "pubspec.lock").read_bytes()).hexdigest(),
    "dartssh2SourceManifestSha256": file_sha256(Path("docs/pocketops/dartssh2-source.sha256")),
}, indent=2) + "\n")

maven_lock = out / "gradle.lockfile"
if maven_lock.is_file():
    metadata = out / "build-metadata.json"
    build = json.loads(metadata.read_text())
    build["mavenLockSha256"] = hashlib.sha256(maven_lock.read_bytes()).hexdigest()
    metadata.write_text(json.dumps(build, indent=2) + "\n")
maven = {}
maven_edges = {}
maven_artifacts = {}
maven_direct = set()
if maven_lock.is_file():
    for mode in ("debug", "release"):
        graph = json.loads((out / f"{mode}-maven-evidence.json").read_text())
        if graph["mode"] != mode:
            raise SystemExit(f"Unexpected Maven mode in {mode} resolution")
        locked_refs = set()
        for line in maven_lock.read_text().splitlines():
            if line.startswith(("#", "empty=")):
                continue
            coordinate, configurations = line.split("=", 1)
            if f"{mode}RuntimeClasspath" in configurations.split(","):
                group, name, version = coordinate.split(":")
                locked_refs.add(f"pkg:maven/{group}/{name}@{version}")
        actual = {component["ref"] for component in graph["modules"]}
        if locked_refs != actual:
            raise SystemExit(f"Actual {mode} resolution differs from the Gradle lock")
        maven_direct.update(graph["direct"])
        for component in graph["modules"]:
            ref = component["ref"]
            maven[ref] = component
            maven_edges.setdefault(ref, set()).update(component["dependsOn"])
        for artifact in graph["artifacts"]:
            maven_artifacts.setdefault(artifact["ref"], set()).add(
                (artifact["filename"], artifact["sha256"])
            )
    dependencies[0]["dependsOn"] = sorted(set(dependencies[0]["dependsOn"]) | maven_direct)
    dependencies.extend({"ref": ref, "dependsOn": sorted(edges)}
                        for ref, edges in sorted(maven_edges.items()))
    for ref, component in sorted(maven.items()):
        components.append({
            "type": "library", "group": component["group"], "name": component["name"],
            "version": component["version"], "purl": ref, "bom-ref": ref,
            "properties": [
                {"name": "pocketops:maven:dependency",
                 "value": "direct" if ref in maven_direct else "transitive"},
                *({"name": "pocketops:maven:artifact-sha256:" + name, "value": digest}
                  for name, digest in sorted(maven_artifacts.get(ref, set()))),
            ],
        })
(out / "sbom.cdx.json").write_text(json.dumps({
    "bomFormat": "CycloneDX", "specVersion": "1.5", "version": 1,
    "metadata": {"component": {"name": "PocketOps Android", "type": "application",
                               "bom-ref": app_ref, "purl": app_ref, "version": root_package["version"]}},
    "components": sorted(components, key=lambda item: item["purl"]),
    "dependencies": dependencies,
    "compositions": [{"aggregate": "incomplete"}],
}, indent=2) + "\n")
