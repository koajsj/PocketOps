"""Read published source archives as data and verify the exact bytes on hosted CI."""

import ast
import hashlib
import json
import re
import shutil
import stat
import subprocess
import tarfile
import zipfile
from pathlib import PurePosixPath
from urllib.parse import urlsplit

from apk_evidence import LEGAL_NAME, SHA256, file_sha256 as digest, pub_lock, require_hosted_main

DARTSSH_MANIFEST = "docs/pocketops/dartssh2-source.sha256"
DARTSSH_REVISION = "57603cc503dcaf28b9bcf9b1dd8ea8c4803b400d"
DARTSSH_REF = "pkg:pub/dartssh2@2.22.5"
EXCLUDED = re.compile(
    r"(?:^|/)(?:libproot(?:-loader)?\.so|fl_build|\.gitmodules|\.env(?:\.[^/]*)?"
    r"|key\.properties|local\.properties)(?:$|/)"
    r"|\.(?:so|dll|dylib|class|jar|aar|apk|aab|jks|keystore|p12|pfx|key|pem|"
    r"zip|tar|tgz|gz|bz2|xz|7z|rar)$", re.I,
)
PRIVATE_KEY = re.compile(rb"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----\r?\n[ \t]*[A-Za-z0-9+/]{24,}")


def download(url, destination, *, timeout=120):
    require_hosted_main()
    parts = urlsplit(url)
    if parts.scheme != "https" or not parts.hostname or parts.username or parts.password or parts.query or parts.fragment:
        raise SystemExit(f"Expected a public pinned HTTPS URL: {url}")
    return subprocess.run([
        "curl", "--disable", "--fail", "--silent", "--show-error", "--location", "--max-redirs", "4",
        "--proto", "=https", "--proto-redir", "=https", "--connect-timeout", "15",
        "--retry", "2", "--retry-max-time", str(timeout),
        "--max-time", str(timeout), "--max-filesize", "1073741824",
        "--output", str(destination), "--", url,
    ], capture_output=True).returncode


def locked_pub_sources(path):
    hosted = {}
    for name, fields in pub_lock(path).items():
        if fields.get("source") == "hosted":
            version = fields["version"]
            sha256 = fields["sha256"]
            if (fields["url"] != "https://pub.dev" or not SHA256.fullmatch(sha256)
                    or not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+(?:[-+][0-9a-zA-Z.+-]+)?", version)):
                raise SystemExit(f"Unsupported hosted Pub lock entry: {name}")
            hosted[f"pkg:pub/{name}@{version}"] = {
                "revision": version, "sha256": sha256,
                "source": f"https://pub.dev/api/archives/{name}-{version}.tar.gz",
            }
    return hosted


ENGINE_DIR = "engine/src/flutter/third_party/"
ENGINE_SOURCE_CHECKOUTS = {
    "angle": ENGINE_DIR + "angle",
    "boringssl": ENGINE_DIR + "boringssl/src",
    "dart-sdk": ENGINE_DIR + "dart",
    "expat": ENGINE_DIR + "expat",
    "freetype2": ENGINE_DIR + "freetype2",
    "harfbuzz": ENGINE_DIR + "harfbuzz",
    "icu": ENGINE_DIR + "icu",
    "khronos-vulkan-validation-layers": ENGINE_DIR + "vulkan-deps/vulkan-validation-layers/src",
    "libjpeg-turbo": ENGINE_DIR + "libjpeg-turbo/src",
    "libpng": ENGINE_DIR + "libpng",
    "libwebp": ENGINE_DIR + "libwebp",
    "rapidjson": ENGINE_DIR + "rapidjson",
    "skia": ENGINE_DIR + "skia",
    "wuffs": ENGINE_DIR + "wuffs",
    "zlib": ENGINE_DIR + "zlib",
}
# Required native inputs already traced to the Android engine and Dart runtime.
ANDROID_ENGINE_INPUTS = (
    "boringssl", "dart-sdk", "expat", "freetype2", "harfbuzz", "icu", "libjpeg-turbo", "libpng", "libwebp",
    "rapidjson", "skia", "wuffs", "zlib",
)
WUFFS_MIRROR_REVISION = "600cd96cf47788ee3a74b40a6028b035c9fd6a61"
WUFFS_SOURCE_REVISION = "1b9a6cb85b9f359595bd264d4c95da5d1291adc5"
WUFFS_SOURCE_ID = "wuffs-authoring-source"
WUFFS_SOURCE_URL = f"https://codeload.github.com/google/wuffs/tar.gz/{WUFFS_SOURCE_REVISION}"
WUFFS_SOURCE_SHA256 = "5f88f62b930b835da82d659689a4fe6849b600decf829ab97311c2b0cb21c5e8"
# Confirmed mirrors permit a stable archive download by the identical Git pin.
ENGINE_SOURCE_MIRRORS = {
    "boringssl": "google/boringssl",
    "dart-sdk": "dart-lang/sdk",
    "khronos-vulkan-validation-layers": "KhronosGroup/Vulkan-ValidationLayers",
    "skia": "google/skia",
}


def dictionary(node):
    if not isinstance(node, ast.Dict):
        return {}
    return {key.value: value for key, value in zip(node.keys, node.values, strict=True)
            if isinstance(key, ast.Constant) and isinstance(key.value, str)}


def deps_git_checkouts(deps):
    """Read literal DEPS URLs, string concatenation and Var() references as data."""
    fields = {
        target.id: entry.value for entry in ast.parse(deps).body if isinstance(entry, ast.Assign)
        for target in entry.targets if isinstance(target, ast.Name)
    }
    variables = dictionary(fields.get("vars"))

    def string(node):
        if isinstance(node, ast.Constant) and isinstance(node.value, str):
            return node.value
        if isinstance(node, ast.Call) and isinstance(node.func, ast.Name) and node.func.id == "Var":
            if len(node.args) == 1 and not node.keywords and isinstance(node.args[0], ast.Constant):
                value = variables.get(node.args[0].value)
                if isinstance(value, ast.Constant) and isinstance(value.value, str):
                    return value.value
        if isinstance(node, ast.BinOp) and isinstance(node.op, ast.Add):
            left, right = string(node.left), string(node.right)
            if left is not None and right is not None:
                return left + right
        return None

    entries = []
    for checkout, expression in sorted(dictionary(fields.get("deps")).items()):
        attrs = dictionary(expression)
        value = string(attrs.get("url", expression)) or ""
        repository, _, revision = value.rpartition("@")
        if not re.fullmatch(r"[0-9a-f]{40}", revision):
            continue
        url = urlsplit(repository)
        if url.scheme != "https" or not url.hostname or url.username or url.password or url.query or url.fragment:
            continue
        entry = {"checkout": checkout, "repository": repository, "revision": revision}
        condition = string(attrs.get("condition"))
        if condition:
            entry["condition"] = condition
        entries.append(entry)
    return entries


def engine_archive_urls(source_id, entry):
    revision = entry["revision"]
    repository = entry["repository"]
    if source_id in ENGINE_SOURCE_MIRRORS:
        yield f"https://codeload.github.com/{ENGINE_SOURCE_MIRRORS[source_id]}/tar.gz/{revision}"
    if urlsplit(repository).hostname.endswith(".googlesource.com"):
        yield f"{repository.removesuffix('.git')}/+archive/{revision}.tar.gz"


def file_checksums(android_root):
    return {
        name: digest(android_root / name)
        for name in ("gradlew", "gradle/wrapper/gradle-wrapper.jar", "gradle/wrapper/gradle-wrapper.properties")
    }


def verify_observed_source(ref, item, observed):
    # A reviewed Git source tree can supply a Maven release whose repository lacks a source jar.
    strict = (ref.startswith("pkg:pub/") and ref != DARTSSH_REF) or ref in ANDROID_ENGINE_INPUTS or ref == WUFFS_SOURCE_ID
    materialized = observed and "sha256" in observed
    if strict and (not materialized or observed["status"] not in {
            "SOURCE_AND_NOTICES_VERIFIED", "INPUT_OBSERVED_PENDING_REVIEW"}):
        raise SystemExit(f"Required locked or SDK source was not observed: {ref}")
    if materialized and (strict or item["source"] == observed["source"]):
        hash_key = "archiveTreeSha256" if is_gitiles_archive(observed["source"], observed["revision"]) else "sha256"
        if (not SHA256.fullmatch(item.get(hash_key, ""))
                or any(item.get(key) != observed.get(key) for key in ("source", hash_key, "revision"))):
            raise SystemExit(f"Reviewed source does not match observed upstream input: {ref}")


def is_gitiles_archive(url, revision):
    parts = urlsplit(url)
    return (bool(re.fullmatch(r"[a-z0-9.-]+\.googlesource\.com", parts.hostname or ""))
            and bool(re.fullmatch(r"[0-9a-f]{40}", revision))
            and parts.path.endswith(f"/+archive/{revision}.tar.gz"))


def inspect_archive(path, *, check_distribution=False, collect_notices=False, notice_depth=1,
                    materialize_to=None, source_paths=(), tree_entries=None, required_files=None, notice_paths=()):
    prefixes = {PurePosixPath(item) for item in source_paths}
    if any(prefix.is_absolute() or ".." in prefix.parts or not prefix.parts
           or prefix.as_posix() not in source_paths for prefix in prefixes):
        raise SystemExit("sourcePaths must contain canonical relative archive paths")
    matched = set()
    pending_files = dict(required_files or {})
    pending_notices = set(notice_paths)
    notices = {}
    seen = set()
    selected_size = 0
    tree_size = 0

    def inspect_member(name, size, kind, open_content, executable=False, link=None):
        nonlocal selected_size, tree_size
        relative = PurePosixPath(name)
        if (relative.is_absolute() or ".." in relative.parts or "\\" in name
                or any(ord(character) < 32 for character in name)):
            raise SystemExit(f"Unsafe source archive path: {name!r}")
        if not relative.parts and kind == "directory":
            return
        if relative in seen:
            raise SystemExit(f"Duplicate source archive entry: {name}")
        seen.add(relative)
        if len(seen) > 500_000:
            raise SystemExit("Too many entries in a source archive")
        if tree_entries is not None:
            value = link
            if kind == "file":
                tree_size += size
                if tree_size > 2 * 1024 * 1024 * 1024:
                    raise SystemExit("Gitiles archive exceeds source tree size limit")
                with open_content() as content:
                    value = hashlib.file_digest(content, "sha256").hexdigest()
            elif kind not in {"directory", "symlink"}:
                raise SystemExit(f"Unsupported Gitiles archive member: {name}")
            tree_entries[relative.as_posix()] = (kind, executable, size, value)
        selected = {prefix for prefix in prefixes if relative == prefix or prefix in relative.parents}
        if name in pending_files:
            if kind != "file" or (prefixes and not selected):
                raise SystemExit(f"Required build input must be included as a source file: {name}")
            with open_content() as content:
                if hashlib.file_digest(content, "sha256").hexdigest() != pending_files.pop(name):
                    raise SystemExit(f"Source file differs from the recorded build input: {name}")
        if name in pending_notices and kind == "file":
            if check_distribution and prefixes and not selected:
                raise SystemExit(f"Selected source omits a reviewed notice location: {name}")
            pending_notices.remove(name)
        if check_distribution and (not prefixes or selected):
            if kind not in {"file", "directory"} or EXCLUDED.search(name):
                raise SystemExit(f"Excluded source archive member: {name}")
            if kind == "file":
                selected_size += size
                if size > 128 * 1024 * 1024 or selected_size > 2 * 1024 * 1024 * 1024:
                    raise SystemExit(f"Source archive exceeds distribution size limit: {name}")
                with open_content() as content:
                    header = content.read(8192)
                    if header.startswith(b"\x7fELF") or PRIVATE_KEY.search(header):
                        raise SystemExit(f"Excluded source archive object: {name}")
                if materialize_to is not None:
                    target = materialize_to / relative
                    target.parent.mkdir(parents=True, exist_ok=True)
                    with open_content() as content, target.open("xb") as output:
                        shutil.copyfileobj(content, output)
                    if executable:
                        target.chmod(0o755)
                    matched.update(selected)
        if (collect_notices and kind == "file" and len(relative.parts) <= notice_depth
                and LEGAL_NAME.fullmatch(relative.name)):
            with open_content() as content:
                if not 0 < size <= 2 * 1024 * 1024:
                    raise SystemExit(f"Unsupported source notice size: {name}")
                notices[name] = content.read()

    def complete(extension):
        if pending_files:
            raise SystemExit(f"Source archive is missing build inputs: {sorted(pending_files)}")
        if pending_notices:
            raise SystemExit(f"Source archive omits recorded notice locations: {sorted(pending_notices)}")
        if matched != prefixes:
            raise SystemExit(f"Required archive paths were not materialized: {sorted(prefixes - matched)}")
        return extension, notices

    if zipfile.is_zipfile(path):
        if tree_entries is not None:
            raise SystemExit("Expected a tar archive for Gitiles source")
        with zipfile.ZipFile(path) as archive:
            for member in archive.infolist():
                mode = stat.S_IFMT(member.external_attr >> 16)
                kind = "directory" if member.is_dir() else "file" if mode in (0, stat.S_IFREG) else "special"
                inspect_member(member.filename, member.file_size, kind, lambda: archive.open(member),
                               bool((member.external_attr >> 16) & 0o111))
        return complete(".zip")
    try:
        with tarfile.open(path, mode="r:*") as archive:
            suffix = ".tar"
            for member in archive:
                kind = "directory" if member.isdir() else "file" if member.isfile() else "symlink" if member.issym() else "special"
                inspect_member(member.name, member.size, kind, lambda: archive.extractfile(member),
                               bool(member.mode & 0o111), member.linkname if member.issym() else None)
    except tarfile.TarError as error:
        raise SystemExit("Unsupported source archive format") from error
    with path.open("rb") as content:
        magic = content.read(6)
    if magic.startswith(b"\x1f\x8b"):
        suffix = ".tar.gz"
    elif magic.startswith(b"BZh"):
        suffix = ".tar.bz2"
    elif magic == b"\xfd7zXZ\x00":
        suffix = ".tar.xz"
    return complete(suffix)


def archive_tree_sha256(entries):
    if not entries:
        raise SystemExit("Empty Gitiles source archive")
    # Bind path, object type, executable bit, size and file bytes or link
    # target. Archive ordering, gzip headers, owners and timestamps can vary.
    manifest = json.dumps(entries, sort_keys=True, ensure_ascii=True, separators=(",", ":"))
    return hashlib.sha256(manifest.encode("ascii")).hexdigest()
