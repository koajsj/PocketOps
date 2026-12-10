"""Write the byte-reproducible source archive and its SHA-256 manifest."""
import gzip
import hashlib
import sys
import tarfile
from pathlib import Path


def digest(path):
    with path.open("rb") as content:
        return hashlib.file_digest(content, "sha256").hexdigest()


def assemble(source_tree, epoch, destination):
    paths = sorted(source_tree.rglob("*"), key=lambda path: path.relative_to(source_tree).as_posix())
    manifest = source_tree / "SOURCE_MANIFEST.sha256"
    if manifest.exists():
        raise SystemExit("SOURCE_MANIFEST.sha256 is reserved for archive assembly")
    records = []
    for path in paths:
        relative = path.relative_to(source_tree).as_posix()
        if path.is_symlink() or not (path.is_file() or path.is_dir()) or "\n" in relative:
            raise SystemExit(f"Unsupported source archive entry: {relative}")
        if path.is_file():
            records.append(f"{digest(path)}  ./{relative}\n")
    manifest.write_text("".join(records), encoding="utf-8")

    with destination.open("xb") as output, gzip.GzipFile(fileobj=output, mode="wb", filename="", mtime=0) as compressed:
        with tarfile.open(fileobj=compressed, mode="w|", format=tarfile.PAX_FORMAT) as tar:
            for path in [source_tree, *sorted([*paths, manifest])]:
                entry = tar.gettarinfo(str(path), path.relative_to(source_tree.parent).as_posix())
                entry.mtime = epoch
                entry.uid = entry.gid = 0
                entry.uname = entry.gname = ""
                entry.mode = 0o755 if path.is_dir() or entry.mode & 0o111 else 0o644
                if path.is_dir():
                    tar.addfile(entry)
                else:
                    with path.open("rb") as content:
                        tar.addfile(entry, content)
    print(f"{digest(destination)}  {destination.name}")


if __name__ == "__main__":
    assemble(Path(sys.argv[1]), int(sys.argv[2]), Path(sys.argv[3]))
