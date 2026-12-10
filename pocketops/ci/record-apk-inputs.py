"""Capture the built variant before external signing can change its ZIP envelope."""
import os
import re
import shutil
import sys
from pathlib import Path

from apk_evidence import (FONT_SUFFIXES, LEGAL_NAME, apk_entries, file_sha256, source_file,
                          text_evidence, write_json)

mode, artifact, destination = sys.argv[1:]
apk = Path(artifact)
out = Path(destination)
flutter = Path(os.environ["POCKETOPS_FLUTTER"])
android = Path(os.environ["ANDROID_HOME"])
font_root = flutter / "bin/cache/artifacts/material_fonts"
font_inputs = [source_file(path, font_root) for path in sorted(font_root.rglob("*"))
               if path.is_file() and path.suffix.lower() in FONT_SUFFIXES]
font_notices = [text_evidence(path.relative_to(font_root).as_posix(), path.read_bytes())
                for path in sorted(font_root.rglob("*"))
                if path.is_file() and LEGAL_NAME.fullmatch(path.name)]
font_pin = (flutter / "bin/internal/material_fonts.version").read_text().strip()
font_stamp = flutter / "bin/cache/material_fonts.stamp"

engine_root = flutter / "bin/cache/artifacts/engine"
native_intermediates = {}
for stage in ("merged_native_libs", "stripped_native_libs"):
    directory = Path("pocketops/build/app/intermediates") / stage / mode
    native_intermediates[stage] = [
        {**source_file(path, directory), "apkPath": f"lib/{path.parent.name}/{path.name}"}
        for path in sorted(directory.glob("**/out/lib/*/*.so")) if path.is_file()
    ]

flutter_outputs = Path(f"pocketops/build/app/intermediates/flutter/{mode}")
asset_outputs = [source_file(path, flutter_outputs) for path in sorted(flutter_outputs.glob("flutter_assets/**/*"))
                 if path.is_file()]
font_outputs = [item for item in asset_outputs if Path(item["path"]).suffix.lower() in FONT_SUFFIXES]
font_depfile = flutter_outputs / "flutter_build.d"
dependencies = set()
if font_depfile.is_file():
    dependencies = {token.replace(r"\ ", " ") for token in re.findall(
        r"(?:\\ |[^\s])+", font_depfile.read_text().partition(": ")[2]
    )}
material_font_depends_on = [item["path"] for item in font_inputs
                            if str(font_root / item["path"]) in dependencies]
aot_outputs = [{**source_file(path, flutter_outputs), "apkPath": f"lib/{path.parent.name}/libapp.so"}
               for path in sorted(flutter_outputs.glob("*/app.so")) if path.is_file()]
engine_metadata = [source_file(path, flutter) for path in sorted(engine_root.glob("android*/*"))
                   if path.is_file() and (path.suffix == ".jar" or path.name in {"libflutter.so", "gen_snapshot"})]
for path in sorted(engine_root.glob("*/font-subset")):
    engine_metadata.append(source_file(path, flutter))
sdk_metadata = [source_file(path, android) for path in (
    android / "platforms/android-37.0/source.properties",
    android / "build-tools/36.1.0/source.properties",
    android / "ndk/28.2.13676358/source.properties",
) if path.is_file()]
native_triples = {"arm64-v8a": "aarch64-linux-android", "x86_64": "x86_64-linux-android"}
sysroot = android / "ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/lib"
platform_libraries = {
    abi: [source_file(path, sysroot) for path in sorted((sysroot / triple / "28").glob("*.so")) if path.is_file()]
    for abi, triple in native_triples.items()
}

mapping = Path(f"pocketops/build/app/outputs/mapping/{mode}/mapping.txt")
mapping_sha = None
if mapping.is_file():
    shutil.copyfile(mapping, out / f"{mode}-r8-mapping.txt")
    mapping_sha = file_sha256(mapping)
write_json(out / f"{mode}-apk-build-inputs.json", {
    "mode": mode, "apkSha256BeforeSigning": file_sha256(apk), "entries": apk_entries(apk),
    "materialFontArchive": "https://storage.googleapis.com/" + font_pin,
    "materialFontCacheStamp": font_stamp.read_text().strip() if font_stamp.is_file() else None,
    "materialFontInputs": font_inputs, "materialFontNotices": font_notices,
    "materialFontDepfileInputs": material_font_depends_on, "fontOutputs": font_outputs,
    "flutterAssetOutputs": asset_outputs, "flutterAotOutputs": aot_outputs,
    "nativeIntermediates": native_intermediates,
    "r8MappingSha256": mapping_sha, "engineCache": engine_metadata, "androidSdk": sdk_metadata,
    "androidSystemLibraryStubs": platform_libraries,
})
