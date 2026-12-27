#!/usr/bin/env python3
"""Provision the pinned wanxiang-mini release for Trime."""

import hashlib
import os
import shutil
import stat
import tempfile
import urllib.request
from uuid import uuid4
from pathlib import Path, PurePosixPath, PureWindowsPath
from zipfile import ZipFile

VERSION = "0.2.0"
SHA256 = "8cc95e4e52cd9bd0665e60943424c3f9c24b875ea67bf6ceb919a0bcf2e12212"
URL = f"https://github.com/imfuxiao/wanxiang-mini/releases/download/{VERSION}/wanxiang-mini.zip"
ANDROID = Path(__file__).resolve().parents[1] / "android"


def verify(path):
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    if digest.hexdigest() != SHA256:
        raise ValueError(f"{path}: SHA-256 mismatch")


def unpack(archive, staging):
    with ZipFile(archive) as source:
        for item in source.infolist():
            path = PurePosixPath(item.filename)
            mode = stat.S_IFMT(item.external_attr >> 16)
            if (not path.parts or path.is_absolute() or ".." in path.parts
                    or "\\" in item.filename or ":" in item.filename
                    or PureWindowsPath(item.filename).anchor
                    or mode not in (0, stat.S_IFREG, stat.S_IFDIR)):
                raise ValueError(f"Unsafe archive entry: {item.filename}")
            target = staging.joinpath(*path.parts)
            if item.is_dir():
                target.mkdir(parents=True, exist_ok=True)
            else:
                target.parent.mkdir(parents=True, exist_ok=True)
                with source.open(item) as entry, target.open("xb") as output:
                    shutil.copyfileobj(entry, output)


def install_file(source, target):
    temporary = target.with_name(f".wanxiang-{uuid4().hex}.tmp")
    # Exclusive creation inherits the destination ACL and uses the normal file mode/umask.
    output = temporary.open("xb")
    try:
        with output, source.open("rb") as entry:
            shutil.copyfileobj(entry, output)
        os.replace(temporary, target)
    finally:
        temporary.unlink(missing_ok=True)


def main():
    deps = ANDROID / ".deps"
    deps.mkdir(exist_ok=True)
    archive = deps / "wanxiang-mini.zip"
    assets = ANDROID / "app/src/main/assets/shared"
    with tempfile.TemporaryDirectory(dir=deps) as work:
        work = Path(work)
        if not archive.exists():
            download = work / archive.name
            with urllib.request.urlopen(URL, timeout=120) as source, download.open("wb") as output:
                shutil.copyfileobj(source, output)
            verify(download)
            install_file(download, archive)
        verify(archive)
        staging = work / "assets"
        unpack(archive, staging)
        # Trime owns the default presets. Android's librime lacks Hamster's t9_processor.
        (staging / "default.yaml").unlink()
        (staging / "LICENSE").rename(staging / "wanxiang-LICENSE")
        t9 = staging / "t9.schema.yaml"
        content = t9.read_bytes()
        lines = content.splitlines(keepends=True)
        processor = [line for line in lines if line.strip() == b"- t9_processor"]
        if len(processor) != 1:
            raise ValueError("Unexpected t9 processor list")
        t9.write_bytes(content.replace(processor[0], b"", 1))
        for source in sorted(staging.rglob("*")):
            if not source.is_file():
                continue
            target = assets / source.relative_to(staging)
            if target.is_symlink() or any(parent.is_symlink() for parent in target.parents):
                raise ValueError(f"Unsafe asset path: {target}")
            target.parent.mkdir(parents=True, exist_ok=True)
            install_file(source, target)
    print(f"Prepared Android wanxiang-mini {VERSION} ({SHA256})")


if __name__ == "__main__":
    main()
