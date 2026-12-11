"""Capture the built variant before external signing can change its ZIP envelope."""
import os
import re
import shutil
import sys
from pathlib import Path

from apk_evidence import (FLUTTER_SHADER_INPUTS, apk_entries, file_sha256, require_unsigned_apk,
                          package_root, pub_lock, read_json, source_file, write_json)

from material_icons import icon_source_receipt

artifact, destination = sys.argv[1:]
mode = "release"
apk = Path(artifact)
require_unsigned_apk(apk)
out = Path(destination)
flutter = Path(os.environ["POCKETOPS_FLUTTER"])
android = Path(os.environ["ANDROID_HOME"])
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
depfile = flutter_outputs / "flutter_build.d"
dependencies = set()
if depfile.is_file():
    dependencies = {token.replace(r"\ ", " ") for token in re.findall(
        r"(?:\\ |[^\s])+", depfile.read_text().partition(": ")[2]
    )}
config = Path("pocketops/.dart_tool/package_config.json")
packages = {item["name"]: item["rootUri"] for item in read_json(config)["packages"]}
lock = pub_lock(Path("pocketops/pubspec.lock"))
shader_inputs = {}
for asset, (package, relative) in FLUTTER_SHADER_INPUTS.items():
    if (flutter_outputs / "flutter_assets" / asset).is_file():
        root = package_root(config, packages[package])
        path = root / relative
        if str(path) in dependencies:
            shader_inputs[asset] = {**source_file(path, root),
                                    "componentRef": f"pkg:pub/{package}@{lock[package]['version']}"}
aot_outputs = [{**source_file(path, flutter_outputs), "apkPath": f"lib/{path.parent.name}/libapp.so"}
               for path in sorted(flutter_outputs.glob("*/app.so")) if path.is_file()]
engine_metadata = [source_file(path, flutter) for path in sorted(engine_root.glob("android*/*"))
                   if path.is_file() and (path.suffix == ".jar" or path.name in {"libflutter.so", "gen_snapshot"})]
for path in sorted(engine_root.glob("*/impellerc")):
    engine_metadata.append(source_file(path, flutter))
sdk_metadata = [source_file(path, android) for path in (
    android / "platforms/android-37.0/source.properties",
    android / "build-tools/36.1.0/source.properties",
    android / "ndk/28.2.13676358/source.properties",
)]
native_triples = {"arm64-v8a": "aarch64-linux-android", "x86_64": "x86_64-linux-android"}
sysroot = android / "ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/lib"
platform_libraries = {
    abi: [source_file(path, sysroot) for path in sorted((sysroot / triple / "28").glob("*.so")) if path.is_file()]
    for abi, triple in native_triples.items()
}

mapping = Path(f"pocketops/build/app/outputs/mapping/{mode}/mapping.txt")
if not mapping.is_file() or not mapping.stat().st_size:
    raise SystemExit("Release R8 mapping is missing or empty")
shutil.copyfile(mapping, out / "release-r8-mapping.txt")
mapping_sha = file_sha256(mapping)
write_json(out / f"{mode}-apk-build-inputs.json", {
    "mode": mode, "apkSha256BeforeSigning": file_sha256(apk), "entries": apk_entries(apk),
    "materialIcons": icon_source_receipt(),
    "flutterAssetOutputs": asset_outputs, "shaderInputs": shader_inputs, "flutterAotOutputs": aot_outputs,
    "nativeIntermediates": native_intermediates,
    "r8MappingSha256": mapping_sha, "engineCache": engine_metadata, "androidSdk": sdk_metadata,
    "androidSystemLibraryStubs": platform_libraries,
})
