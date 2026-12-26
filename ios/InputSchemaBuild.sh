#!/usr/bin/env bash
set -euo pipefail

# 从固定来源构建共享配置和预置方案。no_download 使用已下载的相同输入。
cd "${CI_PRIMARY_REPOSITORY_PATH:-$(dirname "$0")}"
mkdir -p .deps Resources/SharedSupport

rime_archive=rime-deps-1.18.0-macOS-universal.tar.bz2
rime_sha256=e71a6ced95c03b3018afae8dfca5b6c78b6c484ff872c0e3750e21d5e423a25b
wanxiang_archive=wanxiang-mini.zip
wanxiang_sha256=8cc95e4e52cd9bd0665e60943424c3f9c24b875ea67bf6ceb919a0bcf2e12212
shared_commit=e1d048b9b27c47318011c55421baea4e155afabca04ca3dcfe7d2d1eebe9da0e
shared_repo=.deps/rime-base-shared-support

staging=$(mktemp -d "$PWD/.deps/schema.XXXXXXXX")
trap 'rm -rf "$staging"' EXIT

verify_sha256() {
  local file=$1
  local expected=$2
  [[ -f "$file" ]] || { echo "Missing input: $file" >&2; return 1; }
  printf '%s  %s\n' "$expected" "$file" | shasum -a 256 -c -
}

fetch_verified() {
  local name=$1
  local url=$2
  local digest=$3
  if [[ -z "${no_download:-}" ]]; then
    curl --fail --location --retry 3 --output "$staging/$name" "$url"
    verify_sha256 "$staging/$name" "$digest"
    mv -f "$staging/$name" ".deps/$name"
  else
    verify_sha256 ".deps/$name" "$digest"
  fi
}

fetch_verified "$rime_archive" \
  "https://github.com/rime/librime/releases/download/1.18.0/$rime_archive" "$rime_sha256"
fetch_verified "$wanxiang_archive" \
  "https://github.com/imfuxiao/wanxiang-mini/releases/download/0.2.0/$wanxiang_archive" "$wanxiang_sha256"

if [[ -z "${no_download:-}" ]]; then
  if [[ ! -d "$shared_repo/.git" ]]; then
    # 由远端协商 Git 对象格式，避免用默认 SHA-1 仓库拉取 SHA-256 对象。
    git clone --no-checkout https://github.com/imfuxiao/rime-base-shared-support.git "$shared_repo"
  fi
  if ! git -C "$shared_repo" cat-file -e "${shared_commit}^{commit}" 2>/dev/null; then
    git -C "$shared_repo" fetch --no-tags origin "$shared_commit"
  fi
fi
if [[ ! -d "$shared_repo/.git" ]] ||
   ! resolved=$(git -C "$shared_repo" rev-parse --verify "${shared_commit}^{commit}") ||
   [[ "$resolved" != "$shared_commit" ]]; then
  echo "Required rime-base-shared-support commit is unavailable: $shared_commit" >&2
  exit 1
fi

mkdir -p "$staging/rime-deps" "$staging/SharedSupport"
tar -xjf ".deps/$rime_archive" -C "$staging/rime-deps"
cp -R "$staging/rime-deps/share/opencc" "$staging/SharedSupport/"
git -C "$shared_repo" archive "$resolved" default.yaml key_bindings.yaml punctuation.yaml symbols.yaml |
  tar -xf - -C "$staging/SharedSupport"
cp Resources/SharedSupport/hamster.yaml "$staging/SharedSupport/"
(
  cd "$staging/SharedSupport"
  zip -qr ../SharedSupport.zip ./*
)
mv -f "$staging/SharedSupport.zip" Resources/SharedSupport/SharedSupport.zip
cp ".deps/$wanxiang_archive" Resources/SharedSupport/"$wanxiang_archive"
echo "Input schema build completed."
