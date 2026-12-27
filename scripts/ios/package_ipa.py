#!/usr/bin/env python3
"""Create and validate a developer-certificate-free IPA on macOS."""

import argparse
import os
from pathlib import Path
import plistlib
import re
import shutil
import stat
import subprocess
import tempfile
import zipfile


ROOT = Path(__file__).resolve().parents[2]
APP_ID = "app.myime.ios"
KEYBOARD_ID = "app.myime.ios.keyboard"
VOICE_RESOURCE_SIZES = {"model.int8.onnx": (25_000_000, 28_000_000), "tokens.txt": (10_000, 18_000)}
STATIC_FRAMEWORKS = ("SherpaOnnxC", "onnxruntime")
APP_GROUP = {"com.apple.security.application-groups": ["group.app.myime"]}
ENTITLEMENTS = {
    APP_ID: {**APP_GROUP, "com.apple.private.mediaexperience.startrecordinginthebackground.allow": True},
    KEYBOARD_ID: {
        **APP_GROUP,
        "com.apple.frontboard.launchapplications": True,
        "com.apple.security.exception.mach-lookup.global-name": ["com.apple.frontboard.systemappservices"],
    },
}
AI_PROMPTS = "HamsterKit_HamsterKit.bundle/AIPrompts/prompts.json"


def load_plist(path):
    with path.open("rb") as stream:
        return plistlib.load(stream)


def bundle_info(bundle):
    info_path = bundle / "Info.plist"
    if bundle.suffix == ".framework" and not info_path.is_file():
        info_path = bundle / "Resources/Info.plist"
    info = load_plist(info_path)
    name = info.get("CFBundleExecutable")
    if not isinstance(name, str) or name in ("", ".", "..") or Path(name).name != name:
        raise ValueError(f"{info_path}: invalid CFBundleExecutable: {name!r}")
    binary = bundle / name
    if not binary.is_file():
        raise ValueError(f"Missing executable: {binary}")
    return info, binary


def run(*args):
    subprocess.run(args, check=True)


def validate_entitlements(actual, bundle_id, source):
    expected = ENTITLEMENTS.get(bundle_id)
    # Serialize both sides to distinguish plist booleans from integers.
    if expected is None or plistlib.dumps(actual) != plistlib.dumps(expected):
        raise ValueError(f"{source}: entitlements differ from the exact allowlist for {bundle_id}")


def sign_bundle(info, binary, entitlements_path):
    validate_entitlements(load_plist(entitlements_path), info["CFBundleIdentifier"], entitlements_path)
    run("ldid", "-I" + info["CFBundleIdentifier"], f"-S{entitlements_path}", binary)


def sign_libraries(app):
    # Sign real files, including the target of a versioned framework's symlink.
    frameworks = sorted(app.rglob("*.framework"), key=lambda path: -len(path.parts))
    binaries = dict.fromkeys(bundle_info(path)[1].resolve() for path in frameworks if path.is_dir())
    for library in sorted(app.rglob("*.dylib")):
        if library.is_file():
            binaries[library.resolve()] = None
    for binary in binaries:
        binary.relative_to(app)
        run("ldid", "-S", binary)


def validate_bundle(info, binary, expected_id):
    if info.get("CFBundleIdentifier") != expected_id:
        raise ValueError(f"{binary}: expected bundle identifier {expected_id}")
    minimum = info.get("MinimumOSVersion", "")
    if not isinstance(minimum, str) or not re.fullmatch(r"[0-9]+(?:\.[0-9]+){0,2}", minimum):
        raise ValueError(f"{binary}: invalid MinimumOSVersion: {minimum!r}")
    version = tuple(map(int, minimum.split(".")))
    if version + (0,) * (3 - len(version)) > (17, 0, 0):
        raise ValueError(f"{binary}: MinimumOSVersion {minimum} exceeds 17.0")
    archs = subprocess.check_output(("xcrun", "lipo", "-archs", binary), text=True).split()
    if archs != ["arm64"]:
        raise ValueError(f"{binary}: expected arm64, got {archs}")
    signed = plistlib.loads(subprocess.check_output(("ldid", "-e", binary)))
    validate_entitlements(signed, expected_id, binary)


def remove_static_framework_stubs(app, binaries):
    """Drop the placeholder dylibs Xcode embeds for statically linked XCFrameworks."""
    stubs = [app / "Frameworks" / f"{name}.framework" for name in STATIC_FRAMEWORKS]
    stubs = [stub for stub in stubs if stub.is_dir()]
    if not stubs:
        return
    others = [path for path in app.rglob("*.framework") if path.is_dir() and path not in stubs]
    loaders = {*binaries, *(bundle_info(path)[1] for path in others), *app.rglob("*.dylib")}
    for loader in sorted(loaders):
        # Dependencies are indented. The first line only repeats the inspected path.
        output = subprocess.check_output(("xcrun", "otool", "-L", loader), text=True)
        dependencies = [line for line in output.splitlines() if line[:1].isspace()]
        for stub in stubs:
            if any(f"{stub.name}/" in line for line in dependencies):
                raise ValueError(f"{loader}: loads {stub.name} at run time")
    for stub in stubs:
        binary = stub / stub.stem
        if binary.is_file():
            # Only stdout: "no symbols" on stderr includes the framework's own name.
            symbols = subprocess.check_output(("xcrun", "nm", "-a", binary))
            if b"SherpaOnnxCreate" in symbols or b"OrtGetApiBase" in symbols:
                raise ValueError(f"{stub}: contains the speech engine instead of a placeholder")
    for stub in stubs:
        shutil.rmtree(stub)
        print(f"Removed unused static framework placeholder: {stub.name}")
    if not any((app / "Frameworks").iterdir()):
        (app / "Frameworks").rmdir()


def validate_voice_binaries(app, keyboard, keyboard_binary):
    forbidden_frameworks = {"sherpaonnxc.framework", "onnxruntime.framework"}
    if any(path.name.casefold() in forbidden_frameworks for path in app.rglob("*.framework")):
        raise ValueError("Static speech frameworks must only be linked")
    symbols = subprocess.check_output(("xcrun", "nm", "-a", keyboard_binary))
    executable = keyboard_binary.read_bytes()
    if any(marker in symbols or marker in executable for marker in (b"SherpaOnnx", b"OrtGetApiBase")):
        raise ValueError(f"{keyboard}: speech engine symbols in keyboard executable")


def validate_voice_resources(archive, app_prefix, keyboard_prefix):
    model_files = {}
    for entry in archive.infolist():
        if not entry.filename.startswith(app_prefix) or entry.is_dir():
            continue
        parts = Path(entry.filename).parts
        name = parts[-1].casefold()
        if "test_wavs" in parts or name == "bbpe.model":
            raise ValueError(f"Unexpected speech test or vocabulary asset: {entry.filename}")
        if entry.filename.startswith(keyboard_prefix):
            if name in VOICE_RESOURCE_SIZES or name.endswith((".onnx", ".ort")) or "VoiceKit_VoiceKit.bundle" in parts:
                raise ValueError(f"Speech model in keyboard extension: {entry.filename}")
        elif name in VOICE_RESOURCE_SIZES:
            low, high = VOICE_RESOURCE_SIZES[name]
            expected = app_prefix + "VoiceKit_VoiceKit.bundle/Model/" + name
            if entry.filename != expected or name in model_files or not low <= entry.file_size <= high:
                raise ValueError(f"Unexpected speech model resource location or size: {entry.filename}")
            model_files[name] = entry.filename
    if model_files.keys() != VOICE_RESOURCE_SIZES.keys():
        raise ValueError("Main app is missing offline speech model resources")


def validate_ai_resources(archive, app_prefix, keyboard_prefix):
    expected = (ROOT / "shared/ai/prompts.json").read_bytes()
    for prefix in (app_prefix, keyboard_prefix):
        name = prefix + AI_PROMPTS
        entries = [entry for entry in archive.infolist() if entry.filename == name]
        if len(entries) != 1 or not stat.S_ISREG(entries[0].external_attr >> 16):
            raise ValueError(f"{name}: expected one regular prompts file in the IPA")
        if archive.read(entries[0]) != expected:
            raise ValueError(f"{name}: differs from shared/ai/prompts.json")


def validate_zip(ipa, staging, app, keyboard, binaries):
    with zipfile.ZipFile(ipa) as archive:
        bad_entry = archive.testzip()
        if bad_entry:
            raise ValueError(f"{ipa}: corrupt ZIP entry: {bad_entry}")
        app_prefix = app.relative_to(staging).as_posix() + "/"
        keyboard_prefix = keyboard.relative_to(staging).as_posix() + "/"
        validate_ai_resources(archive, app_prefix, keyboard_prefix)
        validate_voice_resources(archive, app_prefix, keyboard_prefix)
        info = plistlib.loads(archive.read(app_prefix + "Info.plist"))
        microphone = info.get("NSMicrophoneUsageDescription")
        if not isinstance(microphone, str) or not microphone.strip():
            raise ValueError("Main app must declare NSMicrophoneUsageDescription")
        if info.get("UIBackgroundModes") != ["audio"]:
            raise ValueError("Main app must declare exactly the audio background mode")
        keyboard_info = plistlib.loads(archive.read(keyboard_prefix + "Info.plist"))
        if "UIBackgroundModes" in keyboard_info:
            raise ValueError("Keyboard extension must not declare background modes")
        shared_support = app_prefix + "SharedSupport/"
        for resource in ("SharedSupport.zip", "wanxiang-mini.zip"):
            if archive.getinfo(shared_support + resource).file_size == 0:
                raise ValueError(f"{resource} is empty in the IPA")
        for binary in binaries:
            entry = archive.getinfo(binary.relative_to(staging).as_posix())
            mode = entry.external_attr >> 16
            if not stat.S_ISREG(mode) or not mode & stat.S_IXUSR:
                raise ValueError(f"{entry.filename}: ZIP entry is not an executable file")


def package(archive, output):
    apps = sorted((archive / "Products/Applications").glob("*.app"))
    if len(apps) != 1 or not apps[0].is_dir():
        raise ValueError(f"{archive}: expected one archived iOS app under Products/Applications")
    output.parent.mkdir(parents=True, exist_ok=True)

    with tempfile.TemporaryDirectory(prefix=".ipa-", dir=output.parent) as temp:
        staging = Path(temp)
        payload = staging / "Payload"
        payload.mkdir()
        app = payload / apps[0].name
        run("ditto", apps[0], app)
        extensions = sorted((app / "PlugIns").glob("*.appex"))
        if len(extensions) != 1 or not extensions[0].is_dir():
            raise ValueError(f"{app}: expected one keyboard extension in PlugIns")
        app_info, app_binary = bundle_info(app)
        keyboard_info, keyboard_binary = bundle_info(extensions[0])
        keyboard_attrs = keyboard_info["NSExtension"]["NSExtensionAttributes"]
        if keyboard_attrs.get("RequestsOpenAccess") is not True:
            raise ValueError(f"{extensions[0]}: RequestsOpenAccess must be true")

        remove_static_framework_stubs(app, (app_binary, keyboard_binary))
        validate_voice_binaries(app, extensions[0], keyboard_binary)
        sign_libraries(app)
        sign_bundle(keyboard_info, keyboard_binary, ROOT / "ios/HamsterKeyboard/HamsterKeyboard.entitlements")
        sign_bundle(app_info, app_binary, ROOT / "ios/Hamster/Hamster.entitlements")
        validate_bundle(app_info, app_binary, APP_ID)
        validate_bundle(keyboard_info, keyboard_binary, KEYBOARD_ID)

        ipa = staging / "package.ipa"
        subprocess.run(("zip", "-qry", ipa, "Payload"), cwd=staging, check=True)
        validate_zip(ipa, staging, app, extensions[0], (app_binary, keyboard_binary))
        os.replace(ipa, output)
    print(f"Verified IPA: {output}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path, help="path to the Hamster .xcarchive")
    parser.add_argument("output", type=Path, help="path to the output .ipa")
    args = parser.parse_args()
    try:
        package(args.archive.resolve(), args.output.resolve())
    except (OSError, ValueError, KeyError, zipfile.BadZipFile, subprocess.CalledProcessError) as error:
        parser.exit(1, f"IPA packaging failed: {error}\n")


if __name__ == "__main__":
    main()
