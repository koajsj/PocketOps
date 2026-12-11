"""Write and verify a deterministic source archive and its SHA-256 manifest."""

import gzip
import hashlib
import os
import sys
import tarfile
import tempfile
from pathlib import Path

from apk_evidence import file_sha256 as digest, require_hosted_main


def verify_archive(archive, epoch, members):
    expected = dict(members)
    with tarfile.open(archive, mode="r|gz") as tar:
        for item in tar:
            name = item.name
            if name not in expected:
                raise SystemExit(f"Unexpected or duplicate archive entry: {name}")
            mode, checksum = expected.pop(name)
            if ((item.mtime, item.uid, item.gid, item.uname, item.gname, item.mode)
                    != (epoch, 0, 0, "", "", mode)):
                raise SystemExit(f"Archive metadata differs from the declared source: {name}")
            if checksum is None and item.isdir():
                continue
            if checksum is None or not item.isfile():
                raise SystemExit(f"Archive entry type mismatch: {name}")
            with tar.extractfile(item) as content:
                if hashlib.file_digest(content, "sha256").hexdigest() != checksum:
                    raise SystemExit(f"Archive content mismatch: {name}")
    if expected:
        raise SystemExit(f"Missing archive entries: {', '.join(expected)}")


def assemble(source_tree, epoch, destination):
    paths = sorted(source_tree.rglob("*"), key=lambda path: path.relative_to(source_tree).as_posix())
    manifest = source_tree / "SOURCE_MANIFEST.sha256"
    if manifest.exists():
        raise SystemExit("SOURCE_MANIFEST.sha256 is reserved for archive assembly")
    records = {}
    for path in paths:
        relative = path.relative_to(source_tree).as_posix()
        if (path.is_symlink() or not (path.is_file() or path.is_dir()) or "\\" in relative
                or any(ord(character) < 32 for character in relative)):
            raise SystemExit(f"Unsupported source archive entry: {relative}")
        if path.is_file():
            records[path] = digest(path)
    manifest.write_text("".join(
        f"{checksum}  ./{path.relative_to(source_tree).as_posix()}\n" for path, checksum in records.items()
    ), encoding="utf-8")
    records[manifest] = digest(manifest)

    with tempfile.TemporaryDirectory(dir=destination.parent) as scratch:
        temporary = Path(scratch) / "source.tar.gz"
        members = {}
        with temporary.open("xb") as output, gzip.GzipFile(
            fileobj=output, mode="wb", filename="", mtime=0,
        ) as compressed:
            with tarfile.open(fileobj=compressed, mode="w|", format=tarfile.PAX_FORMAT) as tar:
                for path in [source_tree, *sorted([*paths, manifest], key=lambda path: path.as_posix())]:
                    entry = tar.gettarinfo(str(path), path.relative_to(source_tree.parent).as_posix())
                    entry.mtime = epoch
                    entry.uid = entry.gid = 0
                    entry.uname = entry.gname = ""
                    entry.mode = 0o755 if path.is_dir() or entry.mode & 0o111 else 0o644
                    members[entry.name] = entry.mode, records.get(path)
                    if path.is_dir():
                        tar.addfile(entry)
                    else:
                        with path.open("rb") as content:
                            tar.addfile(entry, content)
        verify_archive(temporary, epoch, members)
        checksum = digest(temporary)
        os.link(temporary, destination)
    print(f"{checksum}  {destination.name}")


if __name__ == "__main__":
    require_hosted_main()
    assemble(Path(sys.argv[1]), int(sys.argv[2]), Path(sys.argv[3]))
