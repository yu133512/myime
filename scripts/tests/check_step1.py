#!/usr/bin/env python3
"""Validate STEP-1 iOS project and workflow structure with the Python standard library."""

from collections import deque
from hashlib import sha256
from io import BytesIO
from pathlib import Path
import plistlib
import re
import runpy
import shlex
import stat
import sys
from tempfile import TemporaryDirectory
from unittest.mock import patch
from urllib.parse import urlsplit
from xml.etree import ElementTree
from zipfile import ZipFile


ROOT = Path(__file__).resolve().parents[2]
IOS = ROOT / "ios"
APP_ID = "app.myime.ios"
KEYBOARD_ID = APP_ID + ".keyboard"
APP_GROUP = {"com.apple.security.application-groups": ["group.app.myime"]}
ENTITLEMENTS = {
    APP_ID: {**APP_GROUP, "com.apple.private.mediaexperience.startrecordinginthebackground.allow": True},
    KEYBOARD_ID: {
        **APP_GROUP,
        "com.apple.frontboard.launchapplications": True,
        "com.apple.security.exception.mach-lookup.global-name": ["com.apple.frontboard.systemappservices"],
    },
}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def load_plist(path):
    return plistlib.loads(path.read_bytes())


def openstep(text):
    """Read the dictionary, array and string subset used by project.pbxproj."""
    pattern = re.compile(
        r'(?P<skip>\s+|//[^\n]*|/\*.*?\*/)|"(?P<quoted>(?:\\.|[^"\\])*)"|'
        r'(?P<bare>[^\s"{}()=;,]+)|(?P<punct>[{}()=;,])', re.S
    )
    tokens = deque()
    pos = 0
    while pos < len(text):
        match = pattern.match(text, pos)
        require(match, f"Invalid pbxproj token at offset {pos}")
        if match.lastgroup != "skip":
            tokens.append((match.lastgroup, match[match.lastgroup]))
        pos = match.end()
    tokens.append(("eof", ""))

    def expect(symbol):
        require(tokens.popleft() == ("punct", symbol), f"pbxproj: expected {symbol!r}")

    def read():
        kind, value = tokens.popleft()
        if kind in ("bare", "quoted"):
            return value
        if value == "{":
            mapping = {}
            while tokens[0] != ("punct", "}"):
                key = read()
                require(isinstance(key, str) and key not in mapping, f"pbxproj: invalid or duplicate key {key!r}")
                expect("=")
                mapping[key] = read()
                expect(";")
            expect("}")
            return mapping
        if value == "(":
            items = []
            while tokens[0] != ("punct", ")"):
                items.append(read())
                if tokens[0] == ("punct", ")"):
                    break
                expect(",")
            expect(")")
            return items
        raise ValueError(f"pbxproj: unexpected token {value!r}")

    result = read()
    require(list(tokens) == [("eof", "")], "Trailing data in pbxproj")
    return result


def check_ios():
    plists = {path: load_plist(path) for suffix in ("*.plist", "*.entitlements") for path in IOS.rglob(suffix)}
    entitlement_files = {path.relative_to(IOS).as_posix() for path in plists if path.suffix == ".entitlements"}
    expected = {
        "Hamster": ("com.apple.product-type.application", APP_ID, {
            "Debug": "Hamster/HamsterDebug.entitlements",
            "Release": "Hamster/Hamster.entitlements",
        }),
        "HamsterKeyboard": ("com.apple.product-type.app-extension", KEYBOARD_ID, {
            name: "HamsterKeyboard/HamsterKeyboard.entitlements" for name in ("Debug", "Release")
        }),
    }
    require(entitlement_files == {file for _, _, configs in expected.values() for file in configs.values()},
            "Unexpected entitlement files")
    for _, bundle_id, configs in expected.values():
        for file in configs.values():
            require(plistlib.dumps(plists[IOS / file]) == plistlib.dumps(ENTITLEMENTS[bundle_id]),
                    f"{file}: does not match the exact entitlement allowlist for {bundle_id}")

    project = openstep((IOS / "Hamster.xcodeproj/project.pbxproj").read_text(encoding="utf-8"))
    objects = project["objects"]
    target_ids = objects[project["rootObject"]]["targets"]
    targets = {objects[target_id]["name"]: objects[target_id] for target_id in target_ids}
    require(set(targets) == set(expected), "Unexpected Xcode project targets")
    for name, (product_type, bundle_id, entitlement_paths) in expected.items():
        target = targets[name]
        require(target["productType"] == product_type, f"{name}: unexpected product type")
        configs = [objects[key] for key in objects[target["buildConfigurationList"]]["buildConfigurations"]]
        require({config["name"] for config in configs} == set(entitlement_paths), f"{name}: unexpected configurations")
        for config in configs:
            settings = config["buildSettings"]
            label = f"{name}/{config['name']}"
            require(settings["PRODUCT_BUNDLE_IDENTIFIER"] == bundle_id, f"{label}: invalid bundle id")
            require(settings["CODE_SIGN_ENTITLEMENTS"] == entitlement_paths[config["name"]],
                    f"{label}: invalid entitlements path")
            require(settings["INFOPLIST_FILE"] == f"{name}/Info.plist", f"{label}: invalid Info.plist path")
            require(tuple(map(int, settings["IPHONEOS_DEPLOYMENT_TARGET"].split("."))) <= (17, 0),
                    f"{label}: iOS 17.0 is below the deployment target")

    app_info = plists[IOS / "Hamster/Info.plist"]
    urls = app_info["CFBundleURLTypes"]
    require(len(urls) == 1, "Expected one application URL type")
    require(urls[0]["CFBundleURLName"] == APP_ID and urls[0]["CFBundleURLSchemes"] == ["myime"],
            "Invalid CFBundleURLName or CFBundleURLSchemes")
    attrs = plists[IOS / "HamsterKeyboard/Info.plist"]["NSExtension"]["NSExtensionAttributes"]
    require(attrs.get("RequestsOpenAccess") is True, "Keyboard RequestsOpenAccess must be true")

    constants = IOS / "Packages/HamsterKit/Sources/Constants/HamsterConstants.swift"
    values = dict(re.findall(r'^\s+public static let (\w+) = "([^"]+)"$', constants.read_text(encoding="utf-8"), re.M))
    require(values["keyboardBundleID"] == KEYBOARD_ID, "Wrong Swift keyboard bundle ID")
    require(values["appGroupName"] == APP_GROUP["com.apple.security.application-groups"][0],
            "Wrong Swift App Group")
    require(values["appURL"] == "myime://app.myime.ios", "Wrong Swift appURL")
    url = urlsplit(values["appURL"])
    require(url.scheme in urls[0]["CFBundleURLSchemes"] and url.hostname == urls[0]["CFBundleURLName"],
            "Swift appURL and Info.plist disagree")
    toolbar = IOS / "Packages/HamsterKeyboardKit/Sources/View/KeyboardToolbarView.swift"
    require('HamsterConstants.appURL' in toolbar.read_text(encoding="utf-8"), "Toolbar must reuse appURL")

    check_voice_integration(app_info, objects, targets)

    obsolete = re.compile(
        r"cloudkit|\bCKContainer\b|forUbiquityContainerIdentifier|NSUbiquitousContainers|"
        r"aps-environment|com\.apple\.developer\.(?:icloud|ubiquity)|"
        r"dev[.~]fuxiao[.~]app[.~]hamster|hamster://", re.I
    )
    for path in IOS.rglob("*"):
        if path.suffix in {".swift", ".yaml", ".yml", ".pbxproj", ".strings", ".xcscheme", ".sh"}:
            content = path.read_text(encoding="utf-8-sig")
        elif path in plists:
            content = repr(plists[path])
        else:
            continue
        match = obsolete.search(content)
        require(not match, f"{path.relative_to(ROOT)} contains a removed identifier: {match and match[0]}")
        require(path == constants or "myime://" not in content,
                f"{path.relative_to(ROOT)}: reference HamsterConstants.appURL for Swift links")
    for scheme in (IOS / "Hamster.xcodeproj/xcshareddata/xcschemes").glob("*.xcscheme"):
        ElementTree.parse(scheme)
    print(f"iOS project, targets, URL routes and {len(plists)} plists/entitlements are valid")


def check_voice_integration(app_info, objects, targets):
    packages = IOS / "Packages"
    store = (packages / "HamsterKit/Sources/VoiceTransferStore.swift").read_text(encoding="utf-8")
    scene = (IOS / "Hamster/SceneDelegate.swift").read_text(encoding="utf-8")
    views = (packages / "HamsteriOS/Sources/Model/SettingsSubView.swift").read_text(encoding="utf-8")
    toolbar = (packages / "HamsterKeyboardKit/Sources/View/KeyboardToolbarView.swift").read_text(encoding="utf-8")
    require('HamsterConstants.appURL + "/voice"' in store and "VoiceTransferStore.route" in toolbar
            and "VoiceTransferStore.route" in scene and scene.count("if openVoiceURL(url)") == 2
            and "VoiceSessionStore.standbyRoute" in scene
            and "showVoicePage(fromKeyboard: true, standby: standby)" in scene and "case voice" in views,
            "Voice URL must route from the keyboard through both scene entry points")
    require(bool(app_info.get("NSMicrophoneUsageDescription"))
            and app_info.get("UIBackgroundModes") == ["audio"], "Invalid microphone or background audio settings")
    require("UIBackgroundModes" not in load_plist(IOS / "HamsterKeyboard/Info.plist"),
            "Keyboard extension must not declare background modes")
    delegate = (IOS / "Hamster/AppDelegete.swift").read_text(encoding="utf-8")
    require("BackgroundVoiceService.shared.install()" in delegate, "Voice service must start before scene routing")
    app_sources = {objects[objects[file]["fileRef"]]["path"]
                   for phase in targets["Hamster"]["buildPhases"] if objects[phase]["isa"] == "PBXSourcesBuildPhase"
                   for file in objects[phase]["files"]}
    require("BackgroundVoiceService.swift" in app_sources, "Main app must compile the background voice service")

    def package_products(target):
        return {objects[ref]["productName"] for ref in target["packageProductDependencies"]}

    require(package_products(targets["Hamster"]) == {"HamsteriOS", "VoiceKit"}, "Main app must link VoiceKit")
    keyboard = targets["HamsterKeyboard"]
    require(package_products(keyboard) == {"HamsterKeyboardKit"}, "Unexpected keyboard package dependency")
    voice_dependency = next(objects[ref] for ref in targets["Hamster"]["packageProductDependencies"]
                            if objects[ref]["productName"] == "VoiceKit")
    require(objects[voice_dependency["package"]]["relativePath"] == "Packages/VoiceKit",
            "VoiceKit must be a local package")

    engine = re.compile(r"VoiceKit|SherpaOnnx|sherpa-onnx|onnxruntime|model\.int8\.onnx", re.I)
    for phase in keyboard["buildPhases"]:
        for build_file in objects[phase].get("files", []):
            file = objects[build_file]
            reference = objects[file.get("fileRef") or file["productRef"]]
            require(not engine.search(repr(reference)), "Speech engine or assets listed in keyboard build phase")
    for package in ("HamsterKit", "HamsterKeyboardKit", "HamsteriOS", "HamsterUIKit", "HamsterFileServer", "RimeKit"):
        manifest = (packages / package / "Package.swift").read_text(encoding="utf-8")
        require(not engine.search(manifest), f"{package} must build independently of VoiceKit")
    for directory in (IOS / "HamsterKeyboard", packages / "HamsterKit/Sources",
                      packages / "HamsterKeyboardKit/Sources"):
        for source in directory.rglob("*.swift"):
            require(not engine.search(source.read_text(encoding="utf-8")), f"{source.name} references speech engine")

    build = (ROOT / "scripts/ios/build_sherpa.sh").read_text(encoding="utf-8")
    model = (ROOT / "scripts/ios/fetch_voice_model.sh").read_text(encoding="utf-8")
    checks = (
        (build, "source_sha", "471fe179fc14b19e7b37361c0b6db219fc3e9b739bb07d90b04c4ef7d52f0587",
         'download "https://codeload.github.com/k2-fsa/sherpa-onnx/tar.gz/$commit"', '"$work/source.tar.gz" "$source_sha"'),
        (build, "ort_sha", "2fd99488c8033955795fd5b8785cd7308486fdbff7ec304685e8fe2b83137172",
         'download "https://github.com/csukuangfj/onnxruntime-libs/releases/download/',
         '"$work/ort.zip" "$ort_sha"'),
        (model, "sha", "b3b309f7ce4a737195fcc6963ea19b0653a7d3401580af5ae0d3e284cbb71f0b",
         '"https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/$name.tar.bz2"',
         '"$archive" "$sha"'),
    )
    for script, variable, digest, url, verification in checks:
        require(f"{variable}={digest}" in script and url in script and verification in script,
                f"Missing pinned download or checksum for {variable}")
    require(build.count("https://") == 2 and "shasum -a 256 -c -" in build
            and model.count("https://") == 1 and 'file_digest(stream, "sha256")' in model
            and "actual_sha != expected_sha" in model, "Voice downloads must verify SHA-256")
    print("Voice route, package boundaries and download checksums are valid")


def check_clipboard_storage_boundary():
    packages = IOS / "Packages"
    store = packages / "HamsterKit/Sources/ClipboardHistoryStore.swift"
    directory = "Clipboard"
    require(f'appendingPathComponent("{directory}",' in store.read_text(encoding="utf-8"),
            "Clipboard history must have its own App Group directory")
    sources = [
        packages / "HamsterFileServer/Sources",
        packages / "HamsteriOS/Sources/ViewModel/Backup",
        packages / "HamsteriOS/Sources/UILayer/Backup",
        packages / "HamsteriOS/Sources/ViewModel/UploadInputSchema",
        packages / "HamsteriOS/Sources/UILayer/UploadInputSchema",
    ]
    for source in sources:
        paths = list(source.rglob("*.swift"))
        require(paths, f"Missing source coverage for {source.relative_to(ROOT)}")
        for path in paths:
            require(directory.casefold() not in path.read_text(encoding="utf-8-sig").casefold(),
                    f"{path.relative_to(ROOT)} references the private clipboard store")
    print("Clipboard directory is absent from backup and file server sources")


def check_ai_integration():
    for target in ("Hamster", "HamsterKeyboard"):
        ats = load_plist(IOS / target / "Info.plist")["NSAppTransportSecurity"]
        require(ats.get("NSAllowsLocalNetworking") is True
                and not any(key.startswith("NSAllowsArbitraryLoads") for key in ats),
                f"{target}: ATS must allow local networking without arbitrary loads")

    packages = IOS / "Packages"
    kit = packages / "HamsterKit"
    ai = kit / "Sources/AI"
    keyboard = packages / "HamsterKeyboardKit/Sources/Controller/KeyboardInputViewController.swift"
    app = packages / "HamsteriOS/Sources"

    def read(path):
        return path.read_text(encoding="utf-8-sig")

    shared = ROOT / "shared/ai"
    bundled = ai / "AIPrompts"
    expected = {"prompts.json", "cases.json", "README.md"}
    require({path.name for path in shared.iterdir()} == {path.name for path in bundled.iterdir()} == expected,
            "Unexpected shared or bundled AI protocol files")
    for name in sorted(expected):
        require((shared / name).read_bytes() == (bundled / name).read_bytes(),
                f"AIPrompts/{name} must match shared/ai/{name} byte for byte")
    require('.copy("AI/AIPrompts")' in read(kit / "Package.swift")
            and 'subdirectory: "AIPrompts"' in read(ai / "AIProtocol.swift"),
            "The HamsterKit resource declaration and lookup must agree")

    store = read(ai / "AISettingsStore.swift")
    scene = read(IOS / "Hamster/SceneDelegate.swift")
    require('HamsterConstants.appURL + "/ai"' in store
            and "openUrl(URL(string: AISettingsStore.route))" in read(keyboard)
            and scene.count("if openAIURL(url)") == 2
            and scene.count("subView != .ai") == 2
            and "url.absoluteString == AISettingsStore.route" in scene
            and "root.showAIPage()" in scene
            and "case ai" in read(app / "Model/SettingsSubView.swift")
            and "presentViewController(AISettingsViewController())" in read(app / "UILayer/Main/MainViewController.swift"),
            "The /ai route must open settings from both scene entry points")

    # Look for outbound APIs in production Swift, including in the existing file server.
    download = app / "ViewModel/InputSchema/RemoteResourceDownloadService.swift"
    network = re.compile(
        r"\b(?:URLSession\w*|URLRequest|URLProtocol|NSURLConnection|CFNetwork|Alamofire|"
        r"NWConnection\w*|NWListener|CFHTTP\w*|CFStreamCreatePairWithSocket\w*|WKWebView|WebSocket\w*)\b"
        r"|\b(?:socket|connect|nw_connection_create|curl_easy_perform)\s*\("
        r"|\b(?:Data|String)\s*\(\s*contentsOf\s*:\s*URL\s*\(\s*string\s*:"
    )
    for path in IOS.rglob("*.swift"):
        relative = path.relative_to(IOS)
        if path == download or ai in path.parents or {"Tests", ".build", "build"} & set(relative.parts):
            continue
        match = network.search(read(path))
        require(not match, f"{relative}: unexpected outbound network API {match and match[0]}")

    require("containerURL(forSecurityApplicationGroupIdentifier: HamsterConstants.appGroupName)" in store
            and 'appendingPathComponent("AI", isDirectory: true)' in store
            and 'appendingPathComponent("settings.json")' in store
            and "isExcludedFromBackup = true" in store and "options: .atomic" in store
            and "UserDefaults" not in store, "AI settings must be private App Group files excluded from backups")
    require(not re.search(r"\bflock\b|request\.lock", store + read(ai / "AIClient.swift")),
            "AI requests and settings must not take App Group file locks")
    storage = read(kit / "Sources/Extensions/FileManager+.swift")
    require(re.search(r"static var sandboxDirectory:\s*URL\s*\{[^}]*\.url\(for:\s*\.documentDirectory", storage),
            "The file server root must be the app's Documents directory")
    upload = app / "ViewModel/UploadInputSchema/UploadInputSchemaViewModel.swift"
    require(re.findall(r"publicDirectory:\s*([\w.]+)", read(upload)) == ["FileManager.sandboxDirectory"],
            "The file server must only expose the app's Documents directory")
    backup = read(app / "ViewModel/Backup/BackupViewModel.swift").split("private func makeBackup()", 1)[1]
    require(re.findall(r"\bsrc:\s*([\w.]+)", backup)
            == ["FileManager.sandboxSharedSupportDirectory", "FileManager.sandboxUserDataDirectory"]
            and "zipItem(at: FileManager.tempBackupDirectory" in backup,
            "Backup must stage only the approved input directories and existing app configuration")
    private_ai = re.compile(r'\bAISettings(?:Store|Status)?\b|"/?AI(?:/[^"]*)?"|"settings\.json"')
    for directory in (packages / "HamsterFileServer/Sources", app / "ViewModel/Backup", app / "UILayer/Backup",
                      app / "ViewModel/UploadInputSchema", app / "UILayer/UploadInputSchema"):
        for path in directory.rglob("*.swift"):
            require(not private_ai.search(read(path)), f"{path.relative_to(ROOT)} references private AI settings")
    print("AI resource copies, ATS, URL route, network and storage boundaries are valid")


def workflow_yaml(path):
    """Read the block mappings, sequences and literal strings used by these workflows."""
    lines = deque()
    key_value = re.compile(r"([\w-]+):(?: +(.*)|$)")
    for line in path.read_text(encoding="utf-8").splitlines():
        stripped = line.lstrip(" ")
        if not stripped or stripped.startswith("#"):
            continue
        index = len(line) - len(stripped)
        require(not stripped.startswith("\t"), f"{path.name}: tab indentation")
        lines.append((index, stripped))

    def read_block(indent):
        if lines[0][1].startswith("- "):
            sequence = []
            while lines and lines[0][0] == indent and lines[0][1].startswith("- "):
                value = lines.popleft()[1][2:]
                if key_value.fullmatch(value):
                    lines.appendleft((indent + 2, value))
                    sequence.append(read_block(indent + 2))
                else:
                    sequence.append(scalar(value, indent))
            return sequence
        mapping = {}
        while lines and lines[0][0] == indent:
            match = key_value.fullmatch(lines.popleft()[1])
            require(match, f"{path.name}: invalid mapping")
            key, value = match.groups()
            require(key not in mapping, f"{path.name}: duplicate key {key}")
            mapping[key] = scalar(value, indent)
        return mapping

    def scalar(value, indent):
        if value is None:
            return read_block(lines[0][0]) if lines and lines[0][0] > indent else None
        if value == "|":
            block = []
            while lines and lines[0][0] > indent:
                block.append(lines.popleft())
            require(block, f"{path.name}: empty literal block")
            base = min(spaces for spaces, _ in block)
            return "\n".join(" " * (spaces - base) + line for spaces, line in block)
        if value.startswith(("'", '"')):
            require(value.endswith(value[0]) and len(value) > 1, f"{path.name}: unterminated quoted scalar")
            return value[1:-1]
        return value

    require(lines and lines[0][0] == 0, f"{path.name}: missing top-level mapping")
    result = read_block(0)
    require(not lines, f"{path.name}: unexpected indentation")
    return result


def check_workflow(platform, paths, runners, dependencies=None):
    path = ROOT / f".github/workflows/{platform}.yml"
    workflow = workflow_yaml(path)
    require(workflow["permissions"] == {"contents": "read"}, f"{path.name}: unexpected permissions")
    trigger = workflow["on"]
    require(set(trigger) == {"push", "workflow_dispatch"} and trigger["workflow_dispatch"] is None,
            f"{path.name}: expected push and workflow_dispatch")
    require(trigger["push"] == {"branches": ["main"], "paths": [*paths, path.relative_to(ROOT).as_posix()]},
            f"{path.name}: unexpected push filters")
    jobs = workflow["jobs"]
    dependencies = dependencies or {}
    require(set(jobs) == set(runners), f"{path.name}: unexpected job names")
    for name, runner in runners.items():
        job = jobs[name]
        require(job["runs-on"] == runner and job.get("needs") == dependencies.get(name),
                f"{path.name}/{name}: incorrect runner or dependency")
        steps = job["steps"]
        require(len(steps) >= 2 and steps[0]["uses"] == "actions/checkout@v7",
                f"{path.name}/{name}: expected checkout first")
        for step in steps:
            require(("run" in step) != ("uses" in step), f"{path.name}/{name}: step needs exactly one of uses or run")
            require("continue-on-error" not in job and "continue-on-error" not in step,
                    f"{path.name}/{name}: failure must propagate")
    print(f"Workflow structure valid: {path.relative_to(ROOT)}")
    return jobs


def check_ios_xcodebuild(jobs):
    archives = []
    for job in jobs.values():
        for step in job["steps"]:
            commands = step.get("run", "").replace("\\\n", "").splitlines()
            for command in commands:
                if not re.match(r"^\s*xcodebuild\s", command):
                    continue
                args = shlex.split(command, comments=True)
                options = {arg.split("=", 1)[0] for arg in args if arg.startswith("-")}
                require(not ({"-arch", "-destination"} <= options),
                        "iOS xcodebuild must not combine -arch and -destination")
                if args[1:2] == ["archive"]:
                    archives.append(args)
    require(len(archives) == 1, "Expected one iOS xcodebuild archive command")
    args = archives[0]
    require("-destination" in args, "iOS archive must specify -destination")
    destination_index = args.index("-destination") + 1
    require(args[destination_index:destination_index + 1] == ["generic/platform=iOS"],
            "iOS archive must target generic/platform=iOS")
    require("ARCHS=arm64" in args, "iOS archive must set ARCHS=arm64")


def check_ipa_voice_permissions():
    packager = runpy.run_path(str(ROOT / "scripts/ios/package_ipa.py"))
    validate = packager["validate_bundle"]

    def fake_mach_tool(args, **kwargs):
        if args[:3] == ("xcrun", "lipo", "-archs"):
            return "arm64"
        if args[:2] == ("ldid", "-e"):
            # The simulated Mach-O contains its entitlement payload directly.
            return args[-1].read_bytes()
        raise AssertionError(f"Unexpected tool call: {args!r}")

    relative_bundles = {
        APP_ID: "Payload/MyIME.app",
        KEYBOARD_ID: "Payload/MyIME.app/PlugIns/MyIMEKeyboard.appex",
    }
    with TemporaryDirectory() as temp:
        staging = Path(temp)
        ipa = staging / "test.ipa"
        for bundle_id, expected in ENTITLEMENTS.items():
            missing = next(key for key in expected if key not in APP_GROUP)
            cases = {
                "exact": expected,
                "extra": {**expected, "com.example.extra": True},
                "missing": {key: value for key, value in expected.items() if key != missing},
                "wrong type": {**expected, missing: 1},
            }
            for case, permissions in cases.items():
                with ZipFile(ipa, "w") as archive:
                    for identifier, relative in relative_bundles.items():
                        info = {"CFBundleIdentifier": identifier, "CFBundleExecutable": "Executable",
                                "MinimumOSVersion": "15.0"}
                        archive.writestr(f"{relative}/Info.plist", plistlib.dumps(info))
                        data = permissions if identifier == bundle_id else ENTITLEMENTS[identifier]
                        archive.writestr(f"{relative}/Executable", plistlib.dumps(data))
                with ZipFile(ipa) as archive:
                    archive.extractall(staging)
                for identifier, relative in relative_bundles.items():
                    bundle = staging / relative
                    info, binary = packager["bundle_info"](bundle)
                    should_pass = case == "exact" or identifier != bundle_id
                    with patch.object(packager["subprocess"], "check_output", side_effect=fake_mach_tool):
                        try:
                            validate(info, binary, identifier)
                        except ValueError as error:
                            require(not should_pass and "exact allowlist" in str(error),
                                    f"{identifier} ({case}): unexpected validation error: {error}")
                        else:
                            require(should_pass, f"{identifier}: accepted {case} entitlements")
    print("Simulated IPA rejected extra, missing and wrong-type entitlements for both targets")


def main():
    try:
        check_ios()
        check_ipa_voice_permissions()
        check_clipboard_storage_boundary()
        check_ai_integration()
        ios = check_workflow(
            "ios", ["ios/**", "shared/**", "scripts/**"],
            {name: "macos-15" for name in ("sherpa", "build", "test", "voice-test")},
            {"build": "sherpa", "voice-test": "sherpa"},
        )
        check_ios_xcodebuild(ios)
        require(set(ios["test"]["strategy"]["matrix"]["package"]) ==
                {"HamsterKit", "HamsterKeyboardKit", "HamsteriOS", "HamsterUIKit", "HamsterFileServer", "RimeKit"},
                "Original package tests must run independently")
        test_steps = ios["test"]["steps"]
        keyboard_gate = "${{ matrix.package == 'HamsterKeyboardKit' }}"
        named_tests = {step.get("name"): step for step in test_steps}
        require({"Run Swift package tests", "Run HamsterKeyboardKit tests with a result bundle",
                 "Export keyboard screen attachments", "Upload MyIME keyboard screens"} <= named_tests.keys(),
                "Keyboard screen test, export and upload steps are missing")
        standard = named_tests["Run Swift package tests"]
        keyboard = named_tests["Run HamsterKeyboardKit tests with a result bundle"]
        export = named_tests["Export keyboard screen attachments"]
        upload = named_tests["Upload MyIME keyboard screens"]
        require(standard.get("if") == "${{ matrix.package != 'HamsterKeyboardKit' }}"
                and 'test_package.py "ios/Packages/$SWIFT_PACKAGE"' in standard["run"],
                "Other packages must keep using the existing test runner")
        # Screens of a failing layout are the most useful ones, so export them as well.
        screens_gate = "${{ !cancelled() && matrix.package == 'HamsterKeyboardKit' }}"
        require(keyboard.get("if") == keyboard_gate
                and all(step.get("if") == screens_gate for step in (export, upload))
                and test_steps.index(keyboard) < test_steps.index(export) < test_steps.index(upload),
                "Only HamsterKeyboardKit should test, export and upload the keyboard screens in sequence")
        result_path = '"$RUNNER_TEMP/HamsterKeyboardKit.xcresult"'
        require("xcodebuild test" in keyboard["run"] and "-resultBundlePath " + result_path in keyboard["run"]
                and "xcresulttool export attachments --path " + result_path in export["run"]
                and "manifest.json" in export["run"] and "found != expected" in export["run"],
                "Keyboard screens must come from the test result bundle and all variants must be present")
        require(upload["uses"] == "actions/upload-artifact@v7" and upload["with"] == {
            "name": "myime-ios-screens",
            "path": "${{ runner.temp }}/myime-ios-screens/*.png",
            "if-no-files-found": "error",
        }, "Keyboard screen artifact must upload the exported PNGs")
        require(any("test_package.py ios/Packages/VoiceKit" in step.get("run", "")
                    for step in ios["voice-test"]["steps"]), "VoiceKit simulator tests are missing")
        require(all("submodules" not in job["steps"][0]["with"] for job in ios.values()),
                "iOS job should not check out submodules")
        android = check_workflow(
            "android", ["android/**", "shared/**", "scripts/prepare_android_wanxiang.py", ".gitmodules"],
            {"build": "ubuntu-24.04"},
        )["build"]
        require(android["steps"][0]["with"]["submodules"] == "recursive", "Android needs recursive submodules")
        check_dictionary_sync(android["steps"])
    except (ValueError, OSError, KeyError, IndexError) as error:
        print(f"STEP-1 static check failed: {error}", file=sys.stderr)
        return 1
    return 0


def check_dictionary_sync(steps):
    ios = (IOS / "InputSchemaBuild.sh").read_text(encoding="utf-8")
    script = (ROOT / "scripts/prepare_android_wanxiang.py").read_text(encoding="utf-8")
    for name, ios_pattern in (
        ("VERSION", r"imfuxiao/wanxiang-mini/releases/download/([\d.]+)/"),
        ("SHA256", r"^wanxiang_sha256=([a-f0-9]{64})$"),
    ):
        ios_value = re.search(ios_pattern, ios, re.M)
        android_value = re.search(rf'^{name} = "([^"]+)"$', script, re.M)
        require(ios_value and android_value and ios_value[1] == android_value[1],
                f"wanxiang-mini {name} differs between iOS and Android")
    print("iOS and Android use the same wanxiang-mini version and SHA-256")
    check_wanxiang_install()
    names = [step.get("name") for step in steps]
    cache = names.index("Cache wanxiang-mini archive")
    prepare = names.index("Prepare wanxiang-mini")
    require(cache < prepare < names.index("Run Android unit tests") < names.index("Build debug APKs"),
            "Android must cache and provision wanxiang-mini before tests and build")
    require(steps[cache]["uses"].startswith("actions/cache@")
            and steps[cache]["with"]["path"] == "android/.deps/wanxiang-mini.zip"
            and steps[prepare]["run"] == "python -X utf8 ../scripts/prepare_android_wanxiang.py",
            "Incorrect Android wanxiang-mini cache or provisioning path")

    android = ROOT / "android/app/src/main"
    ns = "{http://schemas.android.com/apk/res/android}"
    manifest = ElementTree.parse(android / "AndroidManifest.xml").getroot()
    require(all(node.get(ns + "name") != "android.permission.INTERNET" for node in manifest
                if node.tag.startswith("uses-permission")), "Android must have no INTERNET permission")
    print("Android manifest has no INTERNET permission")
    app = manifest.find("application")
    require(app is not None and app.get(ns + "allowBackup") == "false", "Android backups must be disabled")
    domains = {"root", "file", "database", "sharedpref", "external", "device_root",
               "device_file", "device_database", "device_sharedpref"}
    for key, root_tag, sections in (
        ("fullBackupContent", "full-backup-content", (".",)),
        ("dataExtractionRules", "data-extraction-rules", ("cloud-backup", "device-transfer")),
    ):
        attr = app.get(ns + key, "")
        require(attr.startswith("@xml/"), f"Android is missing {key}")
        rules = ElementTree.parse(android / "res/xml" / (attr[5:] + ".xml")).getroot()
        require(rules.tag == root_tag, f"Unexpected Android backup rules root for {key}")
        for section in sections:
            children = rules.find(section)
            require(children is not None and all(child.tag == "exclude" and child.get("path") == "."
                                                 for child in children)
                    and {child.get("domain") for child in children} == domains,
                    f"Android backup rules must exclude all domains in {key}/{section}")

    print("Android backups and device transfer exclude all data")
    sample = (ROOT / "shared/dict/sample.userdb.txt").read_text(encoding="utf-8")
    header = dict(re.findall(r"^#@/(\w+)\t([^\n]+)$", sample, re.M))
    require(header.get("db_type") == "userdb" and header.get("db_name") == "wanxiang.userdb"
            and bool(header.get("user_id")) and "\t喵输法\t" in sample, "Invalid sample Rime user dictionary")
    print("Shared sample has the expected Rime user dictionary headers")


def check_wanxiang_install():
    prepare = runpy.run_path(str(ROOT / "scripts/prepare_android_wanxiang.py"))
    main = prepare["main"]
    archive_bytes = BytesIO()
    with ZipFile(archive_bytes, "w") as archive:
        archive.writestr("default.yaml", "replace me")
        archive.writestr("LICENSE", "test license")
        archive.writestr("t9.schema.yaml", "processors:\n  - t9_processor\n  - other\n")
    payload = archive_bytes.getvalue()
    with TemporaryDirectory() as temporary:
        # macOS reaches its temporary directory through a symlink.
        android = Path(temporary).resolve()
        deps = android / ".deps"
        assets = android / "app/src/main/assets/shared"
        assets.mkdir(parents=True)
        (assets / "t9.schema.yaml").write_bytes(b"old schema")
        (assets / "default.yaml").write_bytes(b"Trime")
        replace = prepare["os"].replace
        installed = set()

        def check_replace(source, target):
            require(source.parent == target.parent, f"Staged outside destination directory: {target}")
            installed.add(target)
            replace(source, target)

        with patch.dict(main.__globals__, ANDROID=android, SHA256=sha256(payload).hexdigest()), \
                patch.object(prepare["urllib"].request, "urlopen", return_value=BytesIO(payload)), \
                patch.object(prepare["os"], "replace", side_effect=check_replace):
            main()
        require(installed == {deps / "wanxiang-mini.zip", assets / "wanxiang-LICENSE", assets / "t9.schema.yaml"},
                "Download and generated assets must be installed from destination-local files")
        require((assets / "default.yaml").read_bytes() == b"Trime"
                and (assets / "t9.schema.yaml").read_bytes() == b"processors:\n  - other\n",
                "Asset installation must preserve Trime defaults and filter the T9 processor")
        require(stat.S_IMODE((assets / "t9.schema.yaml").stat().st_mode)
                == stat.S_IMODE((assets / "default.yaml").stat().st_mode),
                "Installed assets must use the same permissions as ordinary new files")
        with patch.object(prepare["os"], "replace", side_effect=PermissionError("test replacement failure")):
            try:
                prepare["install_file"](assets / "default.yaml", assets / "t9.schema.yaml")
            except PermissionError:
                pass
            else:
                raise ValueError("Replacement failure was not reported")
        require(not list(assets.glob(".wanxiang-*.tmp"))
                and (assets / "t9.schema.yaml").read_bytes() == b"processors:\n  - other\n",
                "Replacement failure must preserve the old file and clean up staging")
    print("Wanxiang archive and assets use destination-local atomic replacement")


if __name__ == "__main__":
    raise SystemExit(main())
