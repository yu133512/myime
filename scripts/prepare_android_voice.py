#!/usr/bin/env python3
"""Install the pinned offline Android voice engine, model and test fixtures."""

import argparse
import hashlib
import os
from pathlib import Path
from contextlib import ExitStack
import shutil
import stat
import tarfile
import tempfile
import urllib.request
from uuid import uuid4

ANDROID = Path(__file__).resolve().parents[1] / "android"
BASE = "https://github.com/k2-fsa/sherpa-onnx/releases/download"
ENGINE = "sherpa-onnx-static-link-onnxruntime-2.0.4.aar"
MODEL = "sherpa-onnx-streaming-zipformer-small-ctc-zh-int8-2025-04-01"
PINS = {
    ENGINE: ("v2.0.4", 42076452, "0a8a733aeec4da28f0a22375606ee1c7d8b9c7125babd707a9a0d4e3a3975087"),
    f"{MODEL}.tar.bz2": ("asr-models", 21264113, "b3b309f7ce4a737195fcc6963ea19b0653a7d3401580af5ae0d3e284cbb71f0b"),
}
MEMBERS = {
    "model.int8.onnx": "assets/voice/model.int8.onnx",
    "tokens.txt": "assets/voice/tokens.txt",
    "test_wavs/0.wav": "test-assets/voice/0.wav",
    "test_wavs/1.wav": "test-assets/voice/1.wav",
}


def safe_path(path):
    for entry in (path, *path.parents):
        try:
            info = entry.lstat()
        except FileNotFoundError:
            continue
        if stat.S_ISLNK(info.st_mode) or getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT:
            raise ValueError(f"Unsafe symlink or reparse point: {entry}")


def digest(path):
    with path.open("rb") as source:
        result = hashlib.sha256()
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            result.update(chunk)
        return result.hexdigest()


def verify(path, size, sha):
    safe_path(path)
    if not path.is_file() or path.stat().st_size != size or digest(path) != sha:
        raise ValueError(f"{path}: size or SHA-256 mismatch")


def stage_copy(source, target, cleanup, retain):
    temporary = target.with_name(f".voice-{uuid4().hex}.tmp")
    with temporary.open("xb") as output:
        cleanup.callback(lambda: temporary.unlink(missing_ok=True) if temporary not in retain else None)
        with source.open("rb") as entry:
            shutil.copyfileobj(entry, output)
    return temporary


def install_files(files):
    retained_backups = set()
    with ExitStack() as cleanup:
        staged = []
        for source, target in files:
            safe_path(target)
            exists = target.is_file()
            if exists and target.stat().st_size == source.stat().st_size and digest(target) == digest(source):
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            temporary = stage_copy(source, target, cleanup, retained_backups)
            backup = stage_copy(target, target, cleanup, retained_backups) if exists else None
            staged.append((temporary, target, backup))

        installed = []
        try:
            for temporary, target, backup in staged:
                os.replace(temporary, target)
                installed.append((target, backup))
        except OSError as install_error:
            rollback_errors = []
            for target, backup in reversed(installed):
                try:
                    if backup is None:
                        target.unlink()
                    else:
                        os.replace(backup, target)
                except OSError as error:
                    if backup is not None:
                        retained_backups.add(backup)
                    rollback_errors.append(f"{target} (backup: {backup}): {error}")
            if rollback_errors:
                raise OSError(f"{install_error}; rollback failed: {'; '.join(rollback_errors)}") from install_error
            raise


def cached_release(cache, name, staging):
    tag, size, sha = PINS[name]
    archive = cache / name
    safe_path(archive)
    staged = staging / name
    if archive.exists():
        with archive.open("rb") as source, staged.open("xb") as output:
            shutil.copyfileobj(source, output)
        verify(staged, size, sha)
    else:
        with urllib.request.urlopen(f"{BASE}/{tag}/{name}", timeout=120) as source, staged.open("xb") as output:
            shutil.copyfileobj(source, output)
        verify(staged, size, sha)
        install_files([(staged, archive)])
    return staged


def prepare(cache, destination):
    safe_path(destination)
    destination.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination) as tmp:
        work = Path(tmp)
        engine = cached_release(cache, ENGINE, work)
        model = cached_release(cache, f"{MODEL}.tar.bz2", work)
        staged_files = [(engine, destination / ENGINE)]
        with tarfile.open(model, "r:bz2") as source:
            members = source.getmembers()
            for name, relative in MEMBERS.items():
                expected = f"{MODEL}/{name}"
                matches = [entry for entry in members if entry.name.removeprefix("./") == expected]
                if len(matches) != 1 or not matches[0].isfile() or not matches[0].size:
                    raise ValueError(f"Invalid model archive member: {expected}")
                staged = work / Path(relative).name
                with source.extractfile(matches[0]) as entry, staged.open("xb") as output:
                    shutil.copyfileobj(entry, output)
                staged_files.append((staged, destination / relative))
        install_files(staged_files)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cache", type=Path, default=ANDROID / ".deps" / "voice-cache")
    args = parser.parse_args()
    try:
        prepare(args.cache.absolute(), ANDROID / ".deps" / "voice")
    except (OSError, ValueError, tarfile.TarError) as error:
        parser.exit(1, f"Android voice preparation failed: {error}\n")
    print("Prepared Android offline voice (sherpa-onnx 2.0.4, Zipformer2 CTC zh-int8)")


if __name__ == "__main__":
    main()
