"""Evidence formats shared by build-time collection and the signed APK review."""
import base64
import hashlib
import json
import os
import re
from pathlib import Path, PurePosixPath
from urllib.parse import unquote, urlparse
from zipfile import ZipFile

FLUTTER_ASSETS = "assets/flutter_assets/"
NOTICE_PATH = FLUTTER_ASSETS + "NOTICES.Z"
FONT_SUFFIXES = {".otf", ".ttf", ".ttc", ".woff", ".woff2"}
FLUTTER_SHADER_INPUTS = {
    "shaders/ink_sparkle.frag": ("flutter", "lib/src/material/shaders/ink_sparkle.frag"),
    "shaders/stretch_effect.frag": ("flutter", "lib/src/widgets/shaders/stretch_effect.frag"),
    "packages/material_ui/shaders/ink_sparkle.frag": ("material_ui", "lib/shaders/ink_sparkle.frag"),
}
LEGAL_NAME = re.compile(
    r"(?:LICEN[CS]ES?|NOTICE|COPYING|COPYRIGHT|THIRD[-_ ]PARTY(?:[-_ ]NOTICES?)?)(?:[._ -].+)?", re.I
)
SHA256 = re.compile(r"[0-9a-f]{64}")


def require_hosted_main():
    required = {
        "GITHUB_ACTIONS": "true",
        "RUNNER_ENVIRONMENT": "github-hosted",
        "RUNNER_OS": "Linux",
        "GITHUB_REPOSITORY": "koajsj/PocketOps",
        "GITHUB_REF": "refs/heads/main",
    }
    if any(os.environ.get(name) != value for name, value in required.items()):
        raise SystemExit("PocketOps release evidence requires the GitHub-hosted main workflow")


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


def write_json(path, value):
    path.write_text(json.dumps(value, indent=2, sort_keys=True) + "\n", encoding="utf-8")


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def file_sha256(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def text_evidence(name, content):
    return {"name": name, "sha256": sha256(content),
            "textBase64": base64.b64encode(content).decode("ascii")}


def notice_bytes(record):
    content = base64.b64decode(record["textBase64"], validate=True)
    if not content or sha256(content) != record["sha256"]:
        raise SystemExit(f"Invalid notice evidence: {record['name']}")
    return content


def apk_entries(path):
    entries = {}
    seen = set()
    with ZipFile(path) as archive:
        members = archive.infolist()
        mib = 1024 ** 2
        if (len(members) > 4096 or sum(member.file_size for member in members) > 512 * mib
                or any(member.file_size > 128 * mib for member in members)):
            raise SystemExit("APK archive exceeds inspection limits")
        for member in members:
            name = member.filename.rstrip("/")
            if (not name or name in seen or "\\" in name
                    or any(ord(character) < 32 for character in name)
                    or any(part in {"", ".", ".."} for part in name.split("/"))):
                raise SystemExit(f"Unsafe or duplicate APK archive member: {name}")
            seen.add(name)
            if not member.is_dir():
                with archive.open(member) as stream:
                    entries[name] = {"size": member.file_size,
                                     "sha256": hashlib.file_digest(stream, "sha256").hexdigest()}
    return dict(sorted(entries.items()))


def signature_entry(name):
    return bool(re.fullmatch(r"META-INF/(?:MANIFEST\.MF|[^/]+\.(?:SF|RSA|DSA|EC))", name, re.I))


def require_unsigned_apk(path):
    magic = b"APK Sig Block 42"
    with path.open("rb") as raw, ZipFile(raw) as archive:
        # The APK Signing Block footer, if present, directly precedes the ZIP central directory.
        if archive.start_dir >= len(magic):
            raw.seek(archive.start_dir - len(magic))
            if raw.read(len(magic)) == magic:
                raise SystemExit("The unsigned Release APK contains an APK Signing Block")
        if any(signature_entry(name) for name in archive.namelist()):
            raise SystemExit("The unsigned Release APK contains JAR signature entries")


def payload_sha256(entries):
    payload = {name: item for name, item in entries.items() if not signature_entry(name)}
    return sha256(json.dumps(payload, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode("utf-8"))


def pub_lock(path):
    """Read the canonical hosted fields emitted by Pub's lockfile writer."""
    packages = {}
    current = None
    inside = False
    for line in path.read_text(encoding="utf-8").splitlines():
        if line == "packages:":
            inside = True
        elif inside and line and not line.startswith((" ", "#")):
            break
        elif inside and (match := re.fullmatch(r"  ([A-Za-z0-9_]+):", line)):
            current = packages.setdefault(match[1], {})
        elif inside and (match := re.fullmatch(r"    (?:  )?(source|version|sha256|url): (.+)", line)):
            current[match[1]] = match[2].strip("\"'")
    return packages


def source_file(path, root):
    return {"path": path.relative_to(root).as_posix(), "size": path.stat().st_size,
            "sha256": file_sha256(path)}


def package_root(config, uri):
    parts = urlparse(uri)
    if parts.scheme == "file":
        return Path(unquote(parts.path)).resolve()
    if not parts.scheme:
        return (config.parent / unquote(uri)).resolve()
    raise SystemExit(f"Unexpected package root protocol: {parts.scheme}")
