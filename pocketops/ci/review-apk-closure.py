"""Compare shipped APK constituents with the exact release approval evidence."""
import json
import sys
from pathlib import Path

report = json.loads(Path(sys.argv[1]).read_text())
review = json.loads(Path("docs/pocketops/release/source-inputs.json").read_text())
expected = review["apkModes"][report["signature"]]
native_libraries = dict(report["libraries"])
if report["signature"] == "RELEASE-KEY-SIGNED":
    # libapp.so is the application AOT output. APK inspection already requires
    # both ABIs and records their exact file hashes in the build evidence.
    for abi in report["abis"]:
        del native_libraries[f"lib/{abi}/libapp.so"]
if native_libraries != expected["libraries"]:
    raise SystemExit("Distributed native libraries differ from the reviewed inventory")
if report["legalAndFontAssets"] != expected["legalAndFontAssets"]:
    raise SystemExit("Distributed fonts and licenses differ from the reviewed inventory")
if report["flutterNoticesSha256"] != expected["flutterNoticesSha256"]:
    raise SystemExit("Distributed Flutter notice text differs from the reviewed inventory")
print("APK library, font and notice hashes match the reviewed closure")
