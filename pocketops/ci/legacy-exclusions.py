"""Cross-check the legacy records against the archive, resolved inventory and APK paths."""
import csv
import hashlib
import json
import subprocess
import sys
import tarfile
import zipfile
from pathlib import Path


def sha256(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def verify(apk, source, inventory, destination):
    commit = subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip()
    with tarfile.open(source, "r|gz") as archive:
        paths = set()
        revision = None
        for item in archive:
            if item.isfile():
                path = item.name.partition("/")[2]
                paths.add(path)
                if path == "SOURCE_REVISION":
                    revision = archive.extractfile(item).read(64).decode().strip()
    if revision != commit:
        raise SystemExit("Legacy review archive revision mismatch")
    with zipfile.ZipFile(apk) as archive:
        entries = set(archive.namelist())
    components = json.loads(inventory.read_text())["components"]
    results = []
    with Path("docs/pocketops/legacy-license-dispositions.csv").open() as table:
        for item in csv.DictReader(table):
            if item["disposition"] != "EXCLUDED" or item["approved_to_include"] != "NO":
                raise SystemExit("Legacy record no longer describes an excluded input")
            component = item["component"]
            path = item["source_location"]
            ecosystem = item["ecosystem"]
            package_type = ("cargo" if ecosystem.startswith("Cargo") else
                            "npm" if ecosystem == "npm" else "pub")
            matches = [x["purl"] for x in components if x.get("purl", "").startswith(f"pkg:{package_type}/")
                       and x["name"] == component.removeprefix("packages/")]
            source_found = any(name == path or name.startswith(path + "/") for name in paths)
            apk_found = any(name == path or name.startswith(path + "/") or name.endswith("/" + path)
                            for name in entries)
            if source_found or apk_found or matches:
                raise SystemExit(f"Excluded legacy record found: {item['record']} {component}")
            results.append({"record": int(item["record"]), "component": component, "ecosystem": ecosystem,
                            "sourceLocation": path, "sourceRevision": item["source_revision"],
                            "disposition": "EXCLUDED"})
    if [item["record"] for item in results] != list(range(1, 49)):
        raise SystemExit("The 48 legacy source records were not reconciled")
    destination.write_text(json.dumps({
        "commit": commit, "apkSha256": sha256(apk), "archiveSha256": sha256(source),
        "inventorySha256": sha256(inventory), "records": results,
        "scope": "Recorded upstream paths in project source archive and APK, and typed component identities in resolved inventory. Native origin and external source material are reviewed separately.",
    }, ensure_ascii=False, indent=2) + "\n")
    print("Reconciled 48 excluded legacy records")


if __name__ == "__main__":
    verify(*map(Path, sys.argv[1:]))
