"""Validate the independent Git history, source-only scope and pinned embedded source."""
import argparse
import hashlib
import re
import subprocess
import xml.etree.ElementTree as ET
from pathlib import PurePosixPath

from material_icons import icon_source_receipt

DENIED_OBJECTS = (
    "49a736220ba5ca6e551cbeb2a28e11b2e82e3762",
    "2aa0fbf04f4aba90172ab2a0d1dc5b24854f1e15",
    "e73642655e872853cd9b8afeae50963ecc5c5850",
    "a58ca5ebc73605df48c36c0fa12ab03628563e98",
    "2a45fd5eddf2a5681bce4a7b6e873295073b7d95",
    "b18ea920e62e4a34792c0c4df14672cc7522f6e7",
    "27f9fb00ccab1d6d06c94388cf915cfacb43707f",
)
DENIED_HASHES = {
    "f56f70226f098b4896e406e152ad77706359fd9f6008e2315ce0da08438d51b1",
    "2749e35fd01554387119b02194438d83d679bc781a89b5376ad76fb718411877",
}
ROOT_FILES = {".gitattributes", ".gitignore", "LICENSE", "README.md", "THIRD-PARTY-NOTICES.txt",
              ".github/workflows/pocketops-android.yml"}
SOURCE_ROOTS = ("docs/pocketops/", "pocketops/", "packages/dartssh2/")
LAUNCHER_ICON = "@mipmap/ic_pocketops"
# Binary exceptions are limited to the supplied original and its launcher renditions.
LAUNCHER_ARTWORK = {
    "pocketops/android/artwork/launcher-icon.png":
        "9d4339fc70ef35f066b99bb4368cc64f8dbabb6487b97b1831be8efed22403d9",
    "pocketops/android/app/src/main/res/mipmap-mdpi/ic_pocketops.png":
        "08829f8a62d64ca1c95fe911b31ba58cf3d626d25debf114003422289a89f19c",
    "pocketops/android/app/src/main/res/mipmap-hdpi/ic_pocketops.png":
        "ceeb656a68623f826389af2943b8a54852050398f8cdf05ce0eeabda7f8edaf0",
    "pocketops/android/app/src/main/res/mipmap-xhdpi/ic_pocketops.png":
        "9580e7200edc6b02f3cedf56c52c5d3d03ae33e17be6321c0f7e6bde5f17058b",
    "pocketops/android/app/src/main/res/mipmap-xxhdpi/ic_pocketops.png":
        "507c8feb70270ea268283b9a179fe345ac608e6d0edfec6c8d56c537e664b2b8",
    "pocketops/android/app/src/main/res/mipmap-xxxhdpi/ic_pocketops.png":
        "e224d2dd80c518e6ebe6d8ed959c9541ffc3efeb3c8623bc3abcf5cbf301e90c",
}
DENIED_PATH = re.compile(
    r"(?:^|/)(?:\.gitmodules|\.env(?:\.[^/]*)?|key\.properties|local\.properties"
    r"|build|\.dart_tool|\.gradle|fl_build|jniLibs)(?:/|$)"
    r"|\.(?:so|dll|dylib|aar|jar|apk|aab|jks|keystore|p12|pfx|pem|key|gz|zip)(?:$|/)",
    re.I,
)
SECRET = re.compile(
    rb"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----(?:\r?\n|\\n)[ \t]*(?:[A-Za-z0-9+/]{24,}|Proc-Type:)"
    rb"|(?:gh[pousr]_[a-zA-Z0-9]{30,}|github_pat_[a-zA-Z0-9_]{20,}|AKIA[A-Z0-9]{16})"
    rb"|(?i:\b(?:password|passwd|api[_-]?key|access[_-]?token|client[_-]?secret)\s*[:=]\s*"
    rb"['\x22][^\s'\x22$]{12,}['\x22])"
)


def git(*args):
    return subprocess.check_output(["git", *args])


def tree(revision):
    entries = git("ls-files", "--stage", "-z") if revision is None else git("ls-tree", "-r", "-z", revision)
    result = {}
    for entry in entries.split(b"\0")[:-1]:
        spec, path = entry.decode().split("\t", 1)
        mode, detail, value = spec.split()
        if mode not in ("100644", "100755") or detail == "commit":
            raise SystemExit(f"Non-regular source entry: {path}")
        if revision is None and value != "0":
            raise SystemExit(f"Unmerged source entry: {path}")
        result[path] = detail if revision is None else value
    return result


def check_tree(files, seen):
    for path, object_id in files.items():
        if (path not in ROOT_FILES and not path.startswith(SOURCE_ROOTS)) or DENIED_PATH.search(path):
            raise SystemExit(f"Excluded publication path: {path}")
        artwork_digest = LAUNCHER_ARTWORK.get(path)
        key = object_id, artwork_digest
        if key in seen:
            continue
        data = git("cat-file", "blob", object_id)
        checksum = hashlib.sha256(data).hexdigest()
        if artwork_digest:
            if not data.startswith(b"\x89PNG\r\n\x1a\n") or checksum != artwork_digest:
                raise SystemExit(f"Launcher artwork differs from the reviewed PNG: {path}")
        else:
            if (b"\0" in data or data.startswith(b"\x7fELF") or SECRET.search(data)
                    or checksum in DENIED_HASHES):
                raise SystemExit(f"Binary, excluded object or potential embedded secret: {path}")
            try:
                data.decode("utf-8")
            except UnicodeDecodeError:
                raise SystemExit(f"Non-UTF-8 source: {path}") from None
        seen.add(key)


def read(files, path):
    return git("cat-file", "blob", files[path])


def check_snapshot(files):
    manifest = read(files, "docs/pocketops/dartssh2-source.sha256")
    pinned = {}
    for line in manifest.decode().splitlines():
        digest, path = line.split("  ", 1)
        if (not re.fullmatch(r"[0-9a-f]{64}", digest) or path in pinned
                or ".." in PurePosixPath(path).parts):
            raise SystemExit("Invalid embedded-source checksum manifest")
        pinned[path] = digest
    actual = {path for path in files if path.startswith("packages/dartssh2/")}
    if set(pinned) != actual or not {"packages/dartssh2/LICENSE", "packages/dartssh2/pubspec.yaml"} <= actual:
        raise SystemExit("Embedded dartssh2 scope differs from the pinned manifest")
    for path, digest in pinned.items():
        if hashlib.sha256(read(files, path)).hexdigest() != digest:
            raise SystemExit(f"Embedded dartssh2 checksum mismatch: {path}")
    if read(files, "LICENSE") != read(files, "pocketops/assets/legal/AGPL-3.0.txt"):
        raise SystemExit("In-app AGPL text differs from LICENSE")
    bcrypt = read(files, "packages/dartssh2/lib/src/utils/bcrypt.dart")
    notice = read(files, "pocketops/assets/legal/dartssh2-bcrypt-NOTICES.txt")
    header = bcrypt.split(b"\nimport 'dart:math'", 1)[0].split(b"\n\n", 1)[1].rstrip()
    if notice.split(b"\n\n", 1)[1].rstrip() != header:
        raise SystemExit("In-app bcrypt notice differs from the pinned source")

    icon_source_receipt(lambda path: read(files, path.as_posix()))
    if re.search(rb"(?m)^\s*uses-material-design:\s*true\s*$",
                 read(files, "pocketops/pubspec.yaml")):
        raise SystemExit("The SDK Material Icons font must remain outside the APK")

    ns = "{http://schemas.android.com/apk/res/android}"
    manifest = ET.fromstring(read(files, "pocketops/android/app/src/main/AndroidManifest.xml"))
    permissions = {p.attrib[ns + "name"] for p in manifest if p.tag.startswith("uses-permission")}
    app = manifest.find("application")
    if permissions != {"android.permission.INTERNET"} or app is None:
        raise SystemExit("Unexpected permissions or missing application")
    if app.get(ns + "icon") != LAUNCHER_ICON or not LAUNCHER_ARTWORK.keys() <= files.keys():
        raise SystemExit("Missing reviewed Android launcher artwork or manifest reference")
    for field in ("allowBackup", "usesCleartextTraffic", "fullBackupContent"):
        if app.get(ns + field) != "false":
            raise SystemExit(f"Unexpected manifest setting: {field}")
    if [node.tag for node in app] != ["activity", "meta-data", "receiver"]:
        raise SystemExit("Unexpected Android component in source manifest")
    receiver = app[-1]
    if len(receiver) or receiver.attrib != {
        ns + "name": "androidx.profileinstaller.ProfileInstallReceiver",
        "{http://schemas.android.com/tools}node": "remove",
    }:
        raise SystemExit("Expected a manifest merge rule removing the profile installer receiver")
    print(f"Verified Android source manifest and {len(pinned)} vendored dartssh2 source files")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--index", action="store_true", help="Inspect staged changes and all existing publication refs")
    args = parser.parse_args()
    for object_id in DENIED_OBJECTS:
        result = subprocess.run(["git", "cat-file", "-e", object_id], capture_output=True)
        if result.returncode == 0:
            raise SystemExit(f"Excluded Git object present: {object_id}")

    seen = set()
    snapshot = tree(None if args.index else "HEAD")
    check_tree(snapshot, seen)
    check_snapshot(snapshot)
    roots = git("rev-list", "--max-parents=0", "--all", "HEAD").splitlines()
    if roots != [b"d98b1d837555ed204fd88c1fb03af5783870a470"]:
        raise SystemExit("Expected the approved independent publication root")
    for commit in git("rev-list", "--all", "HEAD").decode().splitlines():
        check_tree(tree(commit), seen)
    print(f"Static source policy checked {len(seen)} distinct Git blobs")


if __name__ == "__main__":
    main()
