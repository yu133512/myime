#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
name=sherpa-onnx-streaming-zipformer-small-ctc-zh-int8-2025-04-01
sha=b3b309f7ce4a737195fcc6963ea19b0653a7d3401580af5ae0d3e284cbb71f0b
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
archive="$work/$name.tar.bz2"

curl --fail --location --silent --show-error \
  "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/$name.tar.bz2" \
  --output "$archive"

python3 - "$archive" "$sha" "$root/ios/Packages/VoiceKit" "$name" <<'PY'
import hashlib
from pathlib import Path
import shutil
import sys
import tarfile

archive, expected_sha, package, name = sys.argv[1:]
archive, package = Path(archive), Path(package)
with archive.open("rb") as stream:
    actual_sha = hashlib.file_digest(stream, "sha256").hexdigest()
if archive.stat().st_size != 21264113 or actual_sha != expected_sha:
    raise SystemExit(f"Unexpected model archive size or SHA-256: {actual_sha}")

# v2.0.4 CTC decodes byte BPE from SymbolTable(tokens.txt).
files = {
    "model.int8.onnx": "Sources/Model/model.int8.onnx",
    "tokens.txt": "Sources/Model/tokens.txt",
    "test_wavs/0.wav": "Tests/test_wavs/0.wav",
    "test_wavs/1.wav": "Tests/test_wavs/1.wav",
    "test_wavs/8k.wav": "Tests/test_wavs/8k.wav",
}
with tarfile.open(archive, "r:bz2") as source:
    members = {member.name.removeprefix("./"): member for member in source}
    for original, relative in files.items():
        member = members[f"{name}/{original}"]
        if not member.isfile() or not member.size:
            raise SystemExit(f"Invalid model archive member: {member.name}")
        output = package / relative
        output.parent.mkdir(parents=True, exist_ok=True)
        with source.extractfile(member) as src, output.open("wb") as dst:
            shutil.copyfileobj(src, dst)
PY
