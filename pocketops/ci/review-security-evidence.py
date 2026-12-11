"""Gate publication on manual review of the exact release payload and source."""
import json
import os
import re
import subprocess
import sys
from pathlib import Path

from apk_evidence import apk_entries, file_sha256, payload_sha256, read_json, signature_entry


RELEASE = Path("docs/pocketops/release")
REQUIRED_AREAS = {"sshTrust", "keystore", "commandApproval", "terminalClipboard", "sftp", "coldStart"}


def git(*args):
    return subprocess.check_output(["git", *args])


def committed_json(path, commit):
    content = path.read_bytes()
    if content != git("show", f"{commit}:{path.as_posix()}"):
        raise SystemExit(f"Review input differs from the reviewed commit: {path}")
    return json.loads(content)


def verify(apk, report):
    commit = os.environ["REVIEWED_COMMIT"]
    if not re.fullmatch(r"[0-9a-f]{40}", commit) or git("rev-parse", "HEAD").decode().strip() != commit:
        raise SystemExit("An exact reviewed checkout is required")
    inputs = committed_json(RELEASE / "source-inputs.json", commit)
    review = committed_json(RELEASE / "security-review.json", commit)
    if set(review) != {"sourceCommit", "payloadSha256", "apkSha256", "certificateSha256",
                       "draftReleaseId", "reviewer", "areas"}:
        raise SystemExit("Security review must contain only the documented fields")
    inspected = read_json(report)
    apk_digest = file_sha256(apk)
    certificate = review["certificateSha256"]
    draft_id = review["draftReleaseId"]
    if (inspected["signature"] != "RELEASE-KEY-SIGNED"
            or review["apkSha256"] != apk_digest or inspected["apkSha256"] != apk_digest
            or not re.fullmatch(r"[0-9a-f]{64}", certificate)
            or certificate != inspected["certificateSha256"]
            or type(draft_id) is not int or draft_id <= 0):
        raise SystemExit("Manual review must identify the exact draft APK and signing certificate")
    source = inputs.get("reviewedSourceCommit", "")
    if not re.fullmatch(r"[0-9a-f]{40}", source) or review.get("sourceCommit") != source:
        raise SystemExit("Security review does not identify the reviewed source commit")
    if subprocess.run(["git", "merge-base", "--is-ancestor", source, commit], check=False).returncode:
        raise SystemExit("Reviewed source is not an ancestor of the release commit")
    if subprocess.run(["git", "diff", "--quiet", source, commit, "--", ".",
                       ":(exclude)docs/pocketops/release/**"], check=False).returncode:
        raise SystemExit("Source or build inputs changed since the manual security review")

    # Canonical UTF-8 JSON contains every uncompressed file name, size and digest,
    # except standard JAR signature records. APK signing block bytes are outside ZIP entries.
    entries = {name: record for name, record in apk_entries(apk).items() if not signature_entry(name)}
    if not entries or review.get("payloadSha256") != payload_sha256(entries):
        raise SystemExit("Manual review does not cover this APK payload")
    reviewer = review.get("reviewer", "")
    if not isinstance(reviewer, str) or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.@-]{1,79}", reviewer):
        raise SystemExit("A sanitized reviewer identifier is required")
    areas = review.get("areas")
    if not isinstance(areas, dict) or set(areas) != REQUIRED_AREAS:
        raise SystemExit("All required manual security review areas must be recorded")
    for name, record in areas.items():
        reference = record.get("evidenceReference", "") if isinstance(record, dict) else ""
        if (not isinstance(record, dict) or set(record) != {"status", "evidenceReference"}
                or record.get("status") != "VERIFIED"
                or not isinstance(reference, str)
                or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._:/#-]{2,199}", reference)):
            raise SystemExit(f"Missing sanitized manual evidence for {name}")
    print(f"Manual security evidence matched the exact signed APK: {apk_digest}")


if __name__ == "__main__":
    verify(Path(sys.argv[1]), Path(sys.argv[2]))
