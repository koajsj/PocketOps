"""Transfer a Release build to an isolated signer using a pinned CMS recipient."""
import argparse
import hashlib
import json
import os
import shutil
import stat
import subprocess
import tarfile
import tempfile
from pathlib import Path

from apk_evidence import SHA256, apk_entries, file_sha256, read_json, require_hosted_main, require_unsigned_apk

MIB = 1024 ** 2
ARCHIVE_LIMIT = 512 * MIB
ENVELOPE_LIMIT = ARCHIVE_LIMIT + MIB
ENVELOPE_NAME = "pocketops-unsigned-handoff.cms"
MANIFEST = "handoff-manifest.json"
APK = "app-release-unsigned.apk"
SOURCE_EVIDENCE = "pocketops-source-evidence.json"
WRAPPER_FILES = {
    "gradlew": Path("pocketops/android/gradlew"),
    "gradle-wrapper.jar": Path("pocketops/android/gradle/wrapper/gradle-wrapper.jar"),
}
BUILD_FILES = {
    APK: 256 * MIB,
    "build-metadata.json": MIB,
    "gradle-build-evidence.json": 64 * MIB,
    "gradle-verification.json": MIB,
    "gradle.lockfile": MIB,
    "pub-dependencies.json": MIB,
    "pub-evidence.json": 32 * MIB,
    "pubspec.lock": MIB,
    "release-apk-build-inputs.json": 32 * MIB,
    "release-maven-evidence.json": 96 * MIB,
    "release-r8-mapping.txt": 64 * MIB,
    "sbom.cdx.json": 32 * MIB,
    **dict.fromkeys(WRAPPER_FILES, MIB),
}


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def context():
    require_hosted_main()
    require(os.environ["GITHUB_WORKFLOW_REF"] ==
            "koajsj/PocketOps/.github/workflows/pocketops-android.yml@refs/heads/main"
            and os.environ["GITHUB_WORKFLOW_SHA"] == os.environ["GITHUB_SHA"],
            "Unsupported signing handoff workflow")
    return {field: os.environ[name] for field, name in (
        ("repository", "GITHUB_REPOSITORY"), ("ref", "GITHUB_REF"),
        ("commit", "GITHUB_SHA"), ("run", "GITHUB_RUN_ID"), ("attempt", "GITHUB_RUN_ATTEMPT"),
        ("workflow", "GITHUB_WORKFLOW_REF"), ("event", "GITHUB_EVENT_NAME"),
    )}


def regular_size(path, limit):
    info = path.lstat()
    require(stat.S_ISREG(info.st_mode) and 0 < info.st_size <= limit, "Invalid signing handoff file")
    return info.st_size


def openssl(*args):
    result = subprocess.run(["openssl", *args], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=180)
    require(result.returncode == 0, "Signing handoff cryptographic operation failed")
    return result.stdout


def pinned_recipient(scratch):
    pem = os.environ["POCKETOPS_SIGNING_HANDOFF_CERT"].strip()
    expected = os.environ["POCKETOPS_SIGNING_HANDOFF_CERT_SHA256"].strip()
    require(SHA256.fullmatch(expected) and 0 < len(pem) <= 16 * 1024, "Invalid signing handoff certificate pin")
    cert = scratch / "recipient.pem"
    cert.write_text(pem + "\n", encoding="ascii")
    openssl("x509", "-in", cert, "-checkend", "0", "-noout")
    der = openssl("x509", "-in", cert, "-outform", "DER")
    require(hashlib.sha256(der).hexdigest() == expected, "Signing handoff certificate does not match its pin")
    return cert


def pack(output, handoff, needs_sources):
    limits = {**BUILD_FILES, **({SOURCE_EVIDENCE: 16 * MIB} if needs_sources else {})}
    files = {name: WRAPPER_FILES.get(name, output / name) for name in limits}
    manifest = {"context": context(), "files": {}}
    for name, path in files.items():
        manifest["files"][name] = {"size": regular_size(path, limits[name]), "sha256": file_sha256(path)}
    require(read_json(output / "build-metadata.json")["commit"] == manifest["context"]["commit"],
            "Build evidence belongs to a different commit")
    require_unsigned_apk(output / APK)
    with tempfile.TemporaryDirectory(dir=os.environ["RUNNER_TEMP"]) as tmp:
        scratch = Path(tmp)
        cert = pinned_recipient(scratch)
        metadata = scratch / MANIFEST
        metadata.write_text(json.dumps(manifest, sort_keys=True) + "\n", encoding="utf-8")
        archive = scratch / "payload.tar"
        with tarfile.open(archive, "x", format=tarfile.USTAR_FORMAT) as tar:
            tar.add(metadata, arcname=MANIFEST, recursive=False)
            for name, path in files.items():
                tar.add(path, arcname=name, recursive=False)
        regular_size(archive, ARCHIVE_LIMIT)
        handoff.mkdir(mode=0o700)
        envelope = handoff / ENVELOPE_NAME
        openssl("cms", "-encrypt", "-binary", "-in", archive, "-outform", "DER", "-out", envelope,
                "-aes-256-gcm", "-recip", cert, "-keyopt", "rsa_padding_mode:oaep",
                "-keyopt", "rsa_oaep_md:sha256", "-keyopt", "rsa_mgf1_md:sha256")
        regular_size(envelope, ENVELOPE_LIMIT)


def unpack(download, output, expected_digest, needs_sources):
    expected_context = context()
    limits = {MANIFEST: 64 * 1024, **BUILD_FILES, **({SOURCE_EVIDENCE: 16 * MIB} if needs_sources else {})}
    files = list(download.iterdir())
    require(len(files) == 1 and SHA256.fullmatch(expected_digest), "Expected one exact signing handoff artifact")
    envelope = files[0]
    regular_size(envelope, ENVELOPE_LIMIT)
    require(file_sha256(envelope) == expected_digest, "Signing handoff artifact digest mismatch")
    private_pem = os.environ.pop("POCKETOPS_SIGNING_HANDOFF_PRIVATE_KEY", "").strip()
    require(0 < len(private_pem) <= 16 * 1024, "Signing handoff private key is unavailable")
    with tempfile.TemporaryDirectory(dir=os.environ["RUNNER_TEMP"]) as tmp:
        scratch = Path(tmp)
        cert = pinned_recipient(scratch)
        key = scratch / "recipient.key"
        key.write_text(private_pem + "\n", encoding="ascii")
        del private_pem
        archive = scratch / "payload.tar"
        try:
            openssl("cms", "-decrypt", "-binary", "-inform", "DER", "-in", envelope, "-recip", cert,
                    "-inkey", key, "-passin", "pass:", "-out", archive)
        finally:
            key.unlink()
        regular_size(archive, ARCHIVE_LIMIT)
        with tarfile.open(archive, "r:") as tar:
            members = {}
            for member in tar:
                name = member.name
                require(name in limits and name not in members and member.type == tarfile.REGTYPE
                        and 0 < member.size <= limits[name], "Unexpected signing handoff archive member")
                members[name] = member
            require(members.keys() == limits.keys(), "Signing handoff evidence is incomplete")
            with tar.extractfile(members[MANIFEST]) as data:
                manifest = json.load(data)
            require(set(manifest) == {"context", "files"} and manifest["context"] == expected_context
                    and manifest["files"].keys() == limits.keys() - {MANIFEST},
                    "Signing handoff does not belong to this build commit, run and attempt")
            extracted = scratch / "verified-inputs"
            extracted.mkdir(mode=0o700)
            for name, record in manifest["files"].items():
                member = members[name]
                require(record["size"] == member.size and SHA256.fullmatch(record["sha256"]),
                        "Invalid signing handoff member receipt")
                path = extracted / name
                with tar.extractfile(member) as source, path.open("xb") as destination:
                    shutil.copyfileobj(source, destination, MIB)
                require(file_sha256(path) == record["sha256"], "Signing handoff member digest mismatch")
        require(read_json(extracted / "build-metadata.json")["commit"] == expected_context["commit"],
                "Build evidence belongs to a different commit")
        apk = extracted / APK
        require_unsigned_apk(apk)
        recorded = read_json(extracted / "release-apk-build-inputs.json")
        require(recorded["mode"] == "release" and recorded["apkSha256BeforeSigning"] == file_sha256(apk)
                and recorded["entries"] == apk_entries(apk), "Unsigned APK differs from its build receipt")
        require(not output.exists(), "Signing output already exists")
        extracted.rename(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("pack", "unpack"))
    parser.add_argument("handoff", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--sources", action="store_true")
    args = parser.parse_args()
    os.umask(0o077)
    if args.mode == "pack":
        pack(args.output, args.handoff, args.sources)
    else:
        unpack(args.handoff, args.output, os.environ["POCKETOPS_HANDOFF_SHA256"], args.sources)


if __name__ == "__main__":
    main()
