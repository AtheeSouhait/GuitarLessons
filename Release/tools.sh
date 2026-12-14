#!/bin/bash
# Prepare reproducible Apple silicon tools. Use the Mac developer tools, npm and uv.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/release-tools
cd build/release-tools
uv python install 3.12.13 --install-dir "$PWD/py" --no-bin
uv pip install --link-mode=copy --target "$PWD/pypkg" --python "$PWD/py/cpython-3.12.13-macos-aarch64-none/bin/python3.12" -r ../../Release/python-requirements.txt
file=node-v22.24.0-darwin-arm64.tar.gz
test -f "$file" || curl -fsSL --retry 2 "https://nodejs.org/dist/v22.24.0/$file" -o "$file"
echo "3c50870c74752340f1413be9b5005f1b1d71dbbe8e1a890a9425568614a75b5b  $file" | shasum -a 256 -c -
mkdir -p node
tar xfz "$file" -C node --strip-components=1 "${file%.tar.gz}/bin/node" "${file%.tar.gz}/LICENSE"
bash ../../Release/media.sh
