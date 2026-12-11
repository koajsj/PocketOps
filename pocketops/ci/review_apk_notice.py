"""Link bundled Flutter notice bodies to pinned, independently reviewed origins."""
import csv
import re
from pathlib import Path

FLUTTER_NOTICE_REVIEW = Path("docs/pocketops/flutter-notice-source-evidence.tsv")
NOTICE_SOURCE_STATUSES = {
    "SOURCE_TEXT_MATCH", "LOCKED_PUB_NOTICE", "LOCKED_SDK_NOTICE",
    "EMBEDDED_SOURCE_NOTICE", "UPSTREAM_NOTICE_ORIGIN",
}


def notice_provenance(sections):
    with FLUTTER_NOTICE_REVIEW.open(encoding="utf-8", newline="") as handle:
        records = list(csv.DictReader(handle, delimiter="\t"))
    indexed = {(item["label"], item["notice_body_sha256"]): item for item in records}
    if len(records) != len(indexed):
        raise SystemExit("Duplicate Flutter notice source evidence")
    evidence = {}
    open_items = []
    for label, digests in sections.items():
        evidence[label] = {}
        for digest in digests:
            record = indexed.get((label, digest), {})
            evidence[label][digest] = record
            if record.get("evidence_status") not in NOTICE_SOURCE_STATUSES:
                open_items.append(f"{label}/{digest}")
    return evidence, open_items


def source_matches_notice(origin, source):
    checksum = origin.get("archive_sha256_or_tree_sha256", "")
    return (origin.get("source_archive") == source.get("source")
            and origin.get("revision") == source.get("revision")
            and isinstance(checksum, str) and re.fullmatch(r"[0-9a-f]{64}", checksum) is not None
            and checksum in {source.get("sha256"), source.get("archiveTreeSha256")}
            and bool(origin.get("source_path")))
