#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mode="${1:-development}"
if [ "$mode" = --distribution ]; then
    dest="build/distribution/Guitar Lessons.app"
    if [ -e "$dest" ]; then
        echo "Use a fresh build/distribution directory." >&2
        exit 1
    fi
elif [ "$mode" = development ]; then
    runtime="$HOME/Library/Application Support/GuitarLessons/runtime"
    if [ ! -x "$runtime/bin/python" ]; then
        uv venv --python 3.12 "$runtime"
    fi
    uv pip install --python "$runtime/bin/python" "pyguitarpro==0.11" "numpy==2.5.5" "yt-dlp[default]==2026.12.6"
    command -v ffmpeg >/dev/null
    command -v ffprobe >/dev/null
    command -v deno >/dev/null
    dest="build/Guitar Lessons.app"
else
    echo "Usage: $0 [--distribution]" >&2
    exit 1
fi
mkdir -p "$dest/Contents/MacOS" "$dest/Contents/Resources" build/AppIcon.iconset
bundle="$dest/Contents/Resources"
cp LICENSE NOTICE Website/{privacy,terms,community}.md "$bundle/"
cp Tools/{lesson,coach,youtube,rhythm,astra,usage,tab_hints,tab_library,analysis_time,passages}.py "$bundle/"
# Remove the previous edition from incremental development builds.
rm -f "$bundle/Tabs.sqlite" "$bundle/Library licenses.txt" "$dest/Contents/MacOS/TabLibrary"
(cd Tools/Catalog && npm ci --ignore-scripts --no-fund --no-audit)
parser="Tools/Catalog/node_modules/@coderline/alphatab"
mkdir -p "$bundle/Catalog"
cp Tools/Catalog/{scan,fallback}.py "$parser/dist/alphaTab.core.min.mjs" "$parser/LICENSE" "$bundle/Catalog/"
sed "s|@coderline/alphatab|./alphaTab.core.min.mjs|" Tools/Catalog/analyze.mjs > "$bundle/Catalog/analyze.mjs"
command -v node >/dev/null
guitar="${GUITAR_SF2:-../guitarStudio/GuitarStudio/Resources/guitar.sf2}"
if [ ! -r "$guitar" ]; then
    echo "Set GUITAR_SF2 to a readable guitar SoundFont (.sf2) with instrument 0." >&2
    exit 1
fi
cp "$guitar" "$bundle/guitar.sf2"
mkdir -p "$bundle/Network"
cp Network/{package.json,package-lock.json,main.js,peer.js,score.js,library.js} "$bundle/Network/"
(cd "$bundle/Network" && npm ci --omit=dev --ignore-scripts --no-bin-links --no-fund --no-audit)
# npm ships native helpers for many platforms. Keep only the current Mac's builds.
arch=$(uname -m)
if [ "$arch" = x86_64 ]; then arch=x64; fi
for dir in "$bundle"/Network/node_modules/*/prebuilds/*; do
    if [ -d "$dir" ] && [ "${dir##*/}" != "darwin-$arch" ]; then rm -rf "$dir"; fi
done
swift Tools/Icon.swift build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$bundle/AppIcon.icns"
cat > "$dest/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.eranshir.GuitarLessons</string>
<key>CFBundleName</key><string>Guitar Lessons</string>
<key>CFBundleExecutable</key><string>GuitarLessons</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.17</string>
<key>CFBundleVersion</key><string>20</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
model="${BASIC_PITCH_MODEL:-../guitarStudio/GuitarStudio/Resources/Models/nmp.mlpackage}"
if [ -d "$model" ]; then
    xcrun coremlcompiler compile "$model" "$bundle"
fi
# Keep the two Mach-O deployment targets consistent with LSMinimumSystemVersion.
target="$(uname -m)-apple-macosx14.0"
swiftc -target "$target" -O Tools/Detection/*.swift -o "$bundle/pitch"
codesign --force --sign - "$bundle/pitch"
swiftc -target "$target" -O -parse-as-library -swift-version 5 App/*.swift -o "$dest/Contents/MacOS/GuitarLessons"
codesign --force --sign - "$dest"
codesign --verify --deep --strict "$dest"
echo "Built $dest"
