"""Record merged manifest, certificate and APK/ELF alignment evidence on CI."""
import gzip
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path
from zipfile import ZIP_STORED, ZipFile

from apk_evidence import apk_entries, payload_sha256, signature_entry
from material_icons import ICON_LICENSE


def checked(condition, label):
    if not condition:
        raise SystemExit(label)


def command(*args):
    return subprocess.check_output(args, text=True)


def verify(apk, version, code, report_dir, build_mode):
    sdk = Path(os.environ["ANDROID_HOME"])
    tools = sdk / "build-tools/36.1.0"
    analyzer = sdk / "cmdline-tools/latest/bin/apkanalyzer"
    pkg = "dev.pocketops.candidate"
    android = "{http://schemas.android.com/apk/res/android}"
    get = lambda element, field: element.get(android + field)

    raw_manifest = command(analyzer, "manifest", "print", apk)
    report_dir.mkdir(parents=True, exist_ok=True)
    (report_dir / f"{apk.stem}.manifest.xml").write_text(raw_manifest)
    manifest = ET.fromstring(raw_manifest)
    checked(manifest.get("package") == pkg, "Package ID mismatch")
    checked(get(manifest, "versionName") == version, "Version name mismatch")
    checked(get(manifest, "versionCode") == code, "Version code mismatch")
    uses_sdk = manifest.find("uses-sdk")
    checked(uses_sdk is not None, "SDK levels are missing")
    checked(get(uses_sdk, "minSdkVersion") == "28", "Min SDK mismatch")
    checked(get(uses_sdk, "targetSdkVersion") == "36", "Target SDK mismatch")
    permissions = {
        get(node, "name") for node in manifest
        if node.tag.startswith("uses-permission")
    }
    private_permission = f"{pkg}.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION"
    checked(permissions in ({"android.permission.INTERNET"},
                            {"android.permission.INTERNET", private_permission}),
            "Unexpected manifest permissions")
    if private_permission in permissions:
        levels = [get(node, "protectionLevel") for node in manifest.findall("permission")
                  if get(node, "name") == private_permission]
        signature_level = re.compile(r"signature|(?:0x)?0*2", re.IGNORECASE)
        checked(len(levels) == 1 and signature_level.fullmatch(levels[0] or ""),
                f"AndroidX receiver permission must have exactly signature protection: {levels!r}")
    app = manifest.find("application")
    checked(app is not None, "Missing application")
    for field in ("allowBackup", "usesCleartextTraffic", "fullBackupContent"):
        checked(get(app, field) == "false", f"Unexpected manifest setting: {field}")
    signing_type = {
        "pocketops-debug-signed.apk": "DEBUG-SIGNED",
        "pocketops-rehearsal-signed.apk": "DEBUG-SIGNED",
        "pocketops-preview-signed.apk": "DEVICE-PREVIEW-SIGNED",
        "pocketops-release-signed.apk": "RELEASE-KEY-SIGNED",
    }[apk.name]
    debug_certificate = signing_type == "DEBUG-SIGNED"
    checked(build_mode in ("debug", "release"), "Unsupported APK build mode")
    debug = build_mode == "debug"
    checked(not debug or debug_certificate, "The debug build requires a debug certificate")
    preview = signing_type == "DEVICE-PREVIEW-SIGNED"
    checked((get(app, "debuggable") == "true") == debug, "Debug manifest mismatch")
    exported = [
        (node.tag, get(node, "name"))
        for node in app
        if get(node, "exported") == "true"
    ]
    checked(exported == [("activity", f"{pkg}.MainActivity")], "Unexpected exported component")

    signature = command(tools / "apksigner", "verify", "--verbose", "--print-certs", apk)
    hashes = re.findall(r"(?m)^Signer #\d+ certificate SHA-256 digest: ([a-fA-F0-9]{64})$", signature)
    checked(len(hashes) == 1, "Exactly one signer is required")
    checked(bool(re.search(r"(?m)^Signer #1 certificate DN: (?:.*, ?)?CN=Android Debug(?:,.*)?$", signature)) == debug_certificate,
            "Certificate does not match the selected signing type")
    checked(bool(re.search(r"(?m)^Signer #1 certificate DN: CN=PocketOps Device Preview$", signature)) == preview,
            "Certificate does not match the selected device preview signing type")
    command(tools / "zipalign", "-c", "-P", "16", "4", apk)
    excluded_hashes = {
        "f56f70226f098b4896e406e152ad77706359fd9f6008e2315ce0da08438d51b1",
        "2749e35fd01554387119b02194438d83d679bc781a89b5376ad76fb718411877",
    }
    libs = {}
    elf = {}
    assets = {}
    with ZipFile(apk) as archive, tempfile.TemporaryDirectory() as temp:
        names = archive.namelist()
        checked(len(names) == len(set(names)), "Duplicate APK ZIP entry")
        checked(not any(Path(name).stem.startswith("MaterialIcons") and
                        Path(name).suffix.lower() in {".otf", ".ttf", ".ttc", ".woff", ".woff2"}
                        for name in names), "Legacy Material Icons font in APK")
        notice_path = "assets/flutter_assets/NOTICES.Z"
        with archive.open(notice_path) as stored, gzip.GzipFile(fileobj=stored, mode="rb") as unpacked:
            notice_limit = 32 * 1024 * 1024
            bundled_notices = unpacked.read(notice_limit + 1)
        checked(0 < len(bundled_notices) <= notice_limit, "Flutter notices missing or over the review limit")
        bundled_notices.decode("utf-8")
        assets[notice_path] = hashlib.sha256(archive.read(notice_path)).hexdigest()
        for name in ("AGPL-3.0.txt", "dartssh2-bcrypt-NOTICES.txt", ICON_LICENSE.name):
            source = Path("pocketops/assets/legal") / name
            path = f"assets/flutter_assets/assets/legal/{name}"
            content = archive.read(path)
            checked(content == source.read_bytes(), f"APK legal text differs: {name}")
            assets[path] = hashlib.sha256(content).hexdigest()
        checked(not any(re.search(r"(?:^|/)libproot(?:-loader)?\.so$", item.filename, re.I)
                        for item in archive.infolist()), "Excluded PRoot entry in APK")
        for item in archive.infolist():
            if item.filename.lower().endswith((".otf", ".ttf")):
                assets[item.filename] = hashlib.sha256(archive.read(item)).hexdigest()
            if item.file_size in (321784, 18296):
                digest = hashlib.sha256(archive.read(item)).hexdigest()
                checked(digest not in excluded_hashes, f"Excluded ELF content: {item.filename}")
        entries = []
        for item in archive.infolist():
            if re.fullmatch(r"lib/[^/]+/[^/]+\.so", item.filename):
                entries.append(item)
            elif not item.is_dir():
                with archive.open(item) as content:
                    checked(content.read(4) != b"\x7fELF", f"ELF outside the native library layout: {item.filename}")
        expected = {"arm64-v8a": "AArch64", "x86_64": "Advanced Micro Devices X86-64"}
        for item in entries:
            _, abi, name = item.filename.split("/")
            checked(abi in expected, f"Unexpected ABI: {abi}")
            checked(item.compress_type == ZIP_STORED, f"Compressed native library: {item.filename}")
            checked(item.filename not in libs, f"Duplicate native library: {item.filename}")
            content = archive.read(item)
            digest = hashlib.sha256(content).hexdigest()
            library = Path(temp) / "lib.so"
            library.write_bytes(content)
            header = command("readelf", "-hW", library)
            checked(re.search(rf"(?m)^\s*Machine:\s+{expected[abi]}\s*$", header),
                    f"Wrong ELF architecture: {item.filename}")
            loads = [line.split() for line in command("readelf", "-lW", library).splitlines()
                     if line.lstrip().startswith("LOAD ")]
            checked(loads and all(int(load[-1], 16) >= 16384
                                  and int(load[1], 16) % 16384 == int(load[2], 16) % 16384
                                  for load in loads),
                    f"ELF PT_LOAD alignment below 16 KiB: {item.filename}")
            dynamic = command("readelf", "-dW", library)
            soname = re.findall(r"\(SONAME\).*?\[([^\]]+)\]", dynamic)
            checked(len(soname) <= 1, f"Unexpected SONAME count: {item.filename}")
            elf[item.filename] = {
                "abi": abi, "architecture": expected[abi], "soname": next(iter(soname), None),
                "needed": re.findall(r"\(NEEDED\).*?\[([^\]]+)\]", dynamic),
                "loadAlignments": [int(load[-1], 16) for load in loads],
                "sha256": digest,
            }
            libs[item.filename] = digest
        names = set(libs)
        for abi in expected:
            checked(f"lib/{abi}/libflutter.so" in names, f"Missing engine for {abi}")
            if not debug:
                checked(f"lib/{abi}/libapp.so" in names, f"Missing AOT library for {abi}")
    payload = {name: value for name, value in apk_entries(apk).items() if not signature_entry(name)}
    (report_dir / f"{apk.stem}.signature.txt").write_text(signature)
    (report_dir / f"{apk.stem}.flutter-notices.txt").write_bytes(bundled_notices)
    (report_dir / f"{apk.stem}.json").write_text(json.dumps({
        "package": pkg, "version": version, "versionCode": int(code),
        "minSdk": 28, "targetSdk": 36, "abis": sorted(expected),
        "signature": signing_type, "buildMode": build_mode,
        "certificateSha256": hashes[0].lower(), "libraries": libs, "nativeElf": elf,
        "legalAndFontAssets": assets,
        "flutterNoticesSha256": hashlib.sha256(bundled_notices).hexdigest(),
        "apkSha256": hashlib.sha256(apk.read_bytes()).hexdigest(),
        "payloadSha256": payload_sha256(payload),
        "alignmentCheckBytes": 16384,
    }, indent=2) + "\n")
    print(f"Verified {apk.name} and {len(libs)} native libraries")


if __name__ == "__main__":
    apk_arg, version_arg, code_arg, report_arg, mode_arg = sys.argv[1:]
    verify(Path(apk_arg), version_arg, code_arg, Path(report_arg), mode_arg)
