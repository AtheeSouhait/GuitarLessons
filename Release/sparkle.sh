#!/bin/bash
# Fetch the pinned upstream release. Always verify the archive before extracting it.
set -euo pipefail
cd "$(dirname "$0")/.."
version=2.11.0
sha=34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e
dir=build/update
archive="$dir/Sparkle-$version.tar.xz"
mkdir -p "$dir"
if [[ ! -f "$archive" ]]; then
  curl --fail --location --retry 3 --proto '=https' --proto-redir '=https' \
    "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" -o "$archive.part"
  echo "$sha  $archive.part" | shasum -a 256 -c -
  mv "$archive.part" "$archive"
fi
echo "$sha  $archive" | shasum -a 256 -c -
mkdir -p "$dir/sdk"
tar -xJf "$archive" -C "$dir/sdk" Sparkle.framework bin LICENSE
codesign --verify --deep --strict "$dir/sdk/Sparkle.framework"
