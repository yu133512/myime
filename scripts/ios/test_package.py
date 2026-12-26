#!/usr/bin/env python3
"""Run one Swift package's tests on an available iPhone simulator."""

import argparse
import json
from pathlib import Path
import subprocess


def load_json(*command, cwd=None):
    return json.loads(subprocess.check_output(command, cwd=cwd))


def runtime_version(runtime):
    return tuple(map(int, runtime["version"].split(".")))


def simulator():
    runtimes = load_json("xcrun", "simctl", "list", "runtimes", "--json")["runtimes"]
    devices = load_json("xcrun", "simctl", "list", "devices", "available", "--json")["devices"]
    sdk = subprocess.check_output(("xcrun", "--sdk", "iphonesimulator", "--show-sdk-version"), text=True)
    sdk_version = tuple(map(int, sdk.strip().split(".")))
    ios_runtimes = sorted(
        (runtime for runtime in runtimes
         if runtime["isAvailable"] and ".SimRuntime.iOS-" in runtime["identifier"]
         and runtime_version(runtime)[:2] <= sdk_version[:2]),
        key=runtime_version,
        reverse=True,
    )
    for runtime in ios_runtimes:
        for device in devices.get(runtime["identifier"], []):
            if device["isAvailable"] and device["name"].startswith("iPhone "):
                print(f"Testing on {device['name']} (iOS {runtime['version']})", flush=True)
                return device["udid"]
    raise SystemExit(f"No available iPhone simulator for active iOS SDK {sdk.strip()}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("package", type=Path)
    package = parser.parse_args().package.resolve()
    listing = load_json("xcodebuild", "-list", "-json", cwd=package)
    schemes = next((entry["schemes"] for entry in listing.values()
                    if isinstance(entry, dict) and "schemes" in entry), [])
    scheme = next((name for name in (package.name + "-Package", package.name) if name in schemes), None)
    if scheme is None:
        raise SystemExit(f"No test scheme for {package.name}: {schemes}")
    result = subprocess.run(
        ["xcodebuild", "test", "-scheme", scheme, "-destination", f"platform=iOS Simulator,id={simulator()}",
         "-parallel-testing-enabled", "NO", "CODE_SIGNING_ALLOWED=NO"],
        cwd=package,
    )
    raise SystemExit(result.returncode)


if __name__ == "__main__":
    main()
