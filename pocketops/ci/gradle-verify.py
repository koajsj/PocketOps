"""Install a reviewed Gradle pin set before resolution and bind it to the build evidence."""
import argparse
import csv
import os
import re
from itertools import groupby
from pathlib import Path
from xml.etree import ElementTree as ET

from apk_evidence import SHA256, file_sha256, read_json, require_hosted_main, sha256, write_json

PINS = Path("docs/pocketops/maven-verification-pins.tsv")
ANDROID = Path("pocketops/android")
LOCK = ANDROID / "app/gradle.lockfile"
METADATA = ANDROID / "gradle/verification-metadata.xml"
RECEIPT = "gradle-verification.json"
UNVERIFIED = {"status": "NOT_RUN", "reason": "Reviewed Maven pins are absent"}
NS = "https://schema.gradle.org/dependency-verification"
REPOSITORIES = (
    "https://dl.google.com/dl/android/maven2/",
    "https://repo.maven.apache.org/maven2/",
    "https://plugins.gradle.org/m2/",
    "https://storage.googleapis.com/download.flutter.io/",
)
COORDINATE = re.compile(r"[A-Za-z0-9_][A-Za-z0-9_.+-]*")
HEADER = ["group", "module", "version", "artifact", "sha256", "source"]


def locked_runtime():
    locked = set()
    for line in LOCK.read_text(encoding="utf-8").splitlines():
        coordinate, _, configurations = line.partition("=")
        if not line.startswith("#") and "releaseRuntimeClasspath" in configurations.split(","):
            parts = tuple(coordinate.split(":"))
            if len(parts) != 3 or parts in locked:
                raise SystemExit(f"Invalid or duplicate Release Maven lock coordinate: {coordinate}")
            locked.add(parts)
    if not locked:
        raise SystemExit("Release Maven lock requires at least one pinned runtime coordinate")
    return locked


def coordinates_valid(key):
    _, module, version, artifact = key
    return (all(COORDINATE.fullmatch(part) and ".." not in part for part in key)
            and not version.upper().endswith("-SNAPSHOT")
            and artifact.startswith((f"{module}-{version}.", f"{module}-{version}-")))


def repository_urls(key):
    group, module, version, artifact = key
    relative = f"{group.replace('.', '/')}/{module}/{version}/{artifact}"
    return [repo + relative for repo in REPOSITORIES]


def read_pins(locked):
    pins = {}
    with PINS.open(newline="", encoding="utf-8") as stream:
        rows = csv.reader(stream, delimiter="\t")
        if next(rows, None) != HEADER:
            raise SystemExit("Maven verification pins have an invalid header")
        for row in rows:
            if len(row) != len(HEADER):
                raise SystemExit(f"Invalid Maven pin at line {rows.line_num}")
            group, module, version, artifact, checksum, source = row
            key = (group, module, version, artifact)
            if (not coordinates_valid(key)
                    or not SHA256.fullmatch(checksum)
                    or source not in repository_urls(key)
                    or key in pins):
                raise SystemExit(f"Invalid or duplicate Maven pin at line {rows.line_num}")
            pins[key] = checksum
    for group, module, version in sorted(locked):
        if (group, module, version, f"{module}-{version}.pom") not in pins:
            raise SystemExit(f"Missing pinned runtime POM: {group}:{module}:{version}")
    return pins


def verification_xml(pins):
    root = ET.Element("verification-metadata", {"xmlns": NS})
    configuration = ET.SubElement(root, "configuration")
    ET.SubElement(configuration, "verify-metadata").text = "true"
    ET.SubElement(configuration, "verify-signatures").text = "false"
    components = ET.SubElement(root, "components")
    for coordinate, artifacts in groupby(sorted(pins), key=lambda key: key[:3]):
        group, module, version = coordinate
        element = ET.SubElement(components, "component", {"group": group, "name": module, "version": version})
        for key in artifacts:
            entry = ET.SubElement(element, "artifact", {"name": key[3]})
            ET.SubElement(entry, "sha256", {"value": pins[key], "origin": "Reviewed Maven pins"})
    ET.indent(root, space="   ")
    return ET.tostring(root, encoding="utf-8", xml_declaration=True) + b"\n"


def artifact_key(ref, name):
    group, artifact_version = ref.removeprefix("pkg:maven/").split("/", 1)
    artifact, version = artifact_version.rsplit("@", 1)
    return group, artifact, version, name


def verify_artifact(pins, ref, name, checksum):
    if pins.get(artifact_key(ref, name)) != checksum:
        raise SystemExit(f"Resolved build evidence is absent from or differs from the Maven pins: {ref} {name}")


def build_receipt(output, pins, metadata, locked):
    runtime = output / "release-maven-evidence.json"
    build = output / "gradle-build-evidence.json"
    graph = read_json(runtime)
    toolchain = read_json(build)
    if (graph["mode"] != "release" or not graph["artifacts"] or not graph["modules"]
            or set(toolchain["classpaths"]) != {":", ":app"}):
        raise SystemExit("Incomplete Maven runtime or Gradle classpath evidence")
    resolved = {(item["group"], item["name"], item["version"]) for item in graph["modules"]}
    if resolved != locked or len(graph["modules"]) != len(locked):
        raise SystemExit("Resolved Maven runtime coordinates differ from the Release lock")
    counted = {"runtimeArtifacts": 0, "runtimePoms": 0, "buildClasspathArtifacts": 0}
    for item in graph["modules"]:
        pom = item["pom"]
        if pom is None:
            raise SystemExit(f"No verification evidence for resolved Maven POM: {item['ref']}")
        verify_artifact(pins, item["ref"], f"{item['name']}-{item['version']}.pom", pom["sha256"])
        counted["runtimePoms"] += 1
    for item in graph["artifacts"]:
        verify_artifact(pins, item["ref"], item["filename"], item["sha256"])
        counted["runtimeArtifacts"] += 1
    for classpath in toolchain["classpaths"].values():
        for item in classpath["artifacts"]:
            if item["ref"].startswith("pkg:maven/"):
                verify_artifact(pins, item["ref"], item["filename"], item["sha256"])
                counted["buildClasspathArtifacts"] += 1
    return {"status": "VERIFIED", "mode": "strict", "gradle": toolchain["gradle"], "pinsSha256": file_sha256(PINS),
            "receiptScope": ["releaseRuntimeClasspath", "root-and-app-buildscript-classpaths"],
            "runtimeLockSha256": file_sha256(LOCK), "verificationMetadataSha256": sha256(metadata),
            "runtimeEvidenceSha256": file_sha256(runtime), "buildClasspathEvidenceSha256": file_sha256(build),
            "pinnedArtifacts": len(pins), "observed": counted}


def resolved_cache_evidence(output, files):
    # Cache contents alone do not establish use. Join only the exact resolved
    # coordinate, filename and digest, keeping unmatched inputs visible.
    runtime = output / "release-maven-evidence.json"
    build = output / "gradle-build-evidence.json"
    inputs = []

    def compare(scope, ref, name, digest):
        observed = files.get(artifact_key(ref, name), set())
        if digest is None:
            status = "NO_RESOLVED_DIGEST"
        elif not observed:
            status = "MISSING"
        elif len(observed) > 1:
            status = "CONFLICT"
        else:
            status = "MATCHED" if digest in observed else "MISMATCH"
        inputs.append({
            "scope": scope, "ref": ref, "artifact": name, "resolvedSha256": digest,
            "cacheStatus": status,
        })

    if runtime.is_file():
        graph = read_json(runtime)
        for module in graph["modules"]:
            compare("runtime-pom", module["ref"], f"{module['name']}-{module['version']}.pom",
                    module["pom"]["sha256"] if module["pom"] else None)
        for item in graph["artifacts"]:
            compare("runtime", item["ref"], item["filename"], item["sha256"])
    if build.is_file():
        for owner, graph in read_json(build)["classpaths"].items():
            for item in graph["artifacts"]:
                if item["ref"].startswith("pkg:maven/"):
                    compare(f"buildscript{owner}", item["ref"], item["filename"], item["sha256"])
    return {
        "reports": {path.name: file_sha256(path) if path.is_file() else None for path in (runtime, build)},
        "inputs": inputs,
    }


def observe(output):
    require_hosted_main()
    cache = Path(os.environ["GRADLE_USER_HOME"]) / "caches/modules-2/files-2.1"
    if not cache.is_dir():
        raise SystemExit("The fresh Gradle file cache is unavailable")
    files = {}
    unsupported = []
    for path in sorted(cache.glob("*/*/*/*/*")):
        group, module, version, _, artifact = path.relative_to(cache).parts
        if path.is_symlink() or not path.is_file():
            raise SystemExit("Unexpected Gradle file cache entry type")
        key = group, module, version, artifact
        if coordinates_valid(key):
            files.setdefault(key, set()).add(file_sha256(path))
        else:
            unsupported.append(":".join(key))
    locked = locked_runtime()
    missing = sorted(":".join(key) for key in locked if (*key, f"{key[1]}-{key[2]}.pom") not in files)
    resolved = resolved_cache_evidence(output, files)
    write_json(output / "gradle-observed-checksums.json", {
        "status": "NEEDS_INDEPENDENT_REVIEW",
        "commit": os.environ["GITHUB_SHA"],
        "run": os.environ["GITHUB_RUN_ID"],
        "runtimeLockSha256": file_sha256(LOCK),
        "scope": "Fresh GitHub runner Gradle file cache after the attempted release build",
        "missingLockedRuntimePoms": missing,
        "resolvedEvidence": resolved,
        "unsupportedCacheCoordinates": sorted(set(unsupported)),
        "artifacts": [
            {"group": group, "module": module, "version": version, "artifact": artifact,
             "observedSha256": sorted(hashes), "repositoryCandidates": repository_urls(key)}
            for key, hashes in sorted(files.items())
            for group, module, version, artifact in (key,)
        ],
    })
    print(f"Recorded {len(files)} Gradle artifact observations for independent review")
    matched = sum(item["cacheStatus"] == "MATCHED" for item in resolved["inputs"])
    print(f"Exact cache matches: {matched}/{len(resolved['inputs'])}. Missing locked POMs: {len(missing)}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("prepare", "record", "verify", "observe"))
    parser.add_argument("output", type=Path)
    parser.add_argument("--required", action="store_true", help="Require strict Maven verification for a public release")
    args = parser.parse_args()
    if args.mode == "observe":
        observe(args.output)
        return
    receipt = args.output / RECEIPT
    if not PINS.is_file():
        if args.required or METADATA.exists():
            raise SystemExit("Reviewed Maven pins are required; verification metadata cannot be accepted without them")
        if args.mode == "record":
            write_json(receipt, UNVERIFIED)
        elif args.mode == "verify" and read_json(receipt) != UNVERIFIED:
            raise SystemExit("Unexpected Gradle verification receipt without Maven pins")
        print("NOT_RUN: reviewed Maven pins are absent; private candidate evidence only")
        return
    locked = locked_runtime()
    pins = read_pins(locked)
    metadata = verification_xml(pins)
    if args.mode == "prepare":
        # The workflow installs this derived source file before any project Gradle invocation.
        METADATA.write_bytes(metadata)
        print(f"Installed strict verification metadata for {len(pins)} Maven artifact files")
        return
    if args.mode == "record" and METADATA.read_bytes() != metadata:
        raise SystemExit("Gradle verification metadata changed during the build")
    evidence = build_receipt(args.output, pins, metadata, locked)
    if args.mode == "record":
        write_json(receipt, evidence)
        (args.output / METADATA.name).write_bytes(metadata)
    elif read_json(receipt) != evidence:
        raise SystemExit("Gradle verification receipt differs from the committed pins or resolved evidence")
    print(f"Strict Gradle verification evidence matched {len(pins)} pinned Maven artifact files")


if __name__ == "__main__":
    main()
