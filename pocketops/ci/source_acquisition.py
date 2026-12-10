"""Read published source archives as data and verify the exact bytes on hosted CI."""

import re
import shutil
import stat
import subprocess
import tarfile
import zipfile
from pathlib import PurePosixPath
from urllib.parse import urlsplit

from apk_evidence import LEGAL_NAME, SHA256, file_sha256 as digest, pub_lock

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
    parts = urlsplit(url)
    if parts.scheme != "https" or not parts.hostname or parts.username or parts.password or parts.query or parts.fragment:
        raise SystemExit(f"Expected a public pinned HTTPS URL: {url}")
    return subprocess.run([
        "curl", "--disable", "--fail", "--silent", "--show-error", "--location", "--max-redirs", "4",
        "--proto", "=https", "--proto-redir", "=https", "--connect-timeout", "15",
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


def file_checksums(android_root):
    return {
        name: digest(android_root / name)
        for name in ("gradlew", "gradle/wrapper/gradle-wrapper.jar", "gradle/wrapper/gradle-wrapper.properties")
    }


def verify_observed_source(ref, item, observed):
    # A reviewed Git source tree can supply a Maven release whose repository lacks a source jar.
    strict = (ref.startswith("pkg:pub/") and ref != DARTSSH_REF) or ref in {"dart-sdk", "skia"}
    materialized = observed and "sha256" in observed
    if strict and (not materialized or observed["status"] not in {
            "SOURCE_AND_NOTICES_VERIFIED", "INPUT_OBSERVED_PENDING_REVIEW"}):
        raise SystemExit(f"Required locked or SDK source was not observed: {ref}")
    if materialized and (strict or item["source"] == observed["source"]):
        if any(item[key] != observed[key] for key in ("source", "sha256", "revision")):
            raise SystemExit(f"Reviewed source does not match observed upstream input: {ref}")


def inspect_archive(path, *, check_distribution=False, collect_notices=False, notice_depth=1,
                    materialize_to=None, source_paths=()):
    prefixes = {PurePosixPath(item) for item in source_paths}
    if any(prefix.is_absolute() or ".." in prefix.parts or not prefix.parts
           or prefix.as_posix() not in source_paths for prefix in prefixes):
        raise SystemExit("sourcePaths must contain canonical relative archive paths")
    matched = set()
    notices = {}
    seen = set()
    selected_size = 0

    def inspect_member(name, size, kind, open_content, executable=False):
        nonlocal selected_size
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
        selected = {prefix for prefix in prefixes if relative == prefix or prefix in relative.parents}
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
        if matched != prefixes:
            raise SystemExit(f"Required archive paths were not materialized: {sorted(prefixes - matched)}")
        return extension, notices

    if zipfile.is_zipfile(path):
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
                kind = "directory" if member.isdir() else "file" if member.isfile() else "special"
                inspect_member(member.name, member.size, kind, lambda: archive.extractfile(member),
                               bool(member.mode & 0o111))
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
