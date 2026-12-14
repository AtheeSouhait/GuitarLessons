#!/bin/bash
# Submit the signed candidate once. A retry can resume with the submission ID.
set -euo pipefail
cd "$(dirname "$0")/../build/signed"
image="${1:?Pass the versioned DMG filename}"
profile="${NOTARY_PROFILE:?Set your notarytool Keychain profile name}"
[[ "$image" =~ ^Guitar-Lessons-[0-9.]+-arm64\.dmg$ ]] || exit 2
codesign --verify --strict "$image"
codesign -dvv "$image" 2>&1 | grep -F 'Authority=Developer ID Application:'
if [[ -z "${SUBMISSION_ID:-}" ]]; then
    shasum -a 256 -c "$image.sha256"
    xcrun notarytool submit "$image" --keychain-profile "$profile" --output-format json > "$image.submission.json"
    SUBMISSION_ID=$(plutil -extract id raw "$image.submission.json")
fi
echo "Apple submission $SUBMISSION_ID"
xcrun notarytool wait "$SUBMISSION_ID" --keychain-profile "$profile" --timeout 30m
xcrun notarytool info "$SUBMISSION_ID" --keychain-profile "$profile" --output-format json > "$image.result.json"
if [[ "$(plutil -extract status raw "$image.result.json")" != Accepted ]];then
    xcrun notarytool log "$SUBMISSION_ID" --keychain-profile "$profile" "$image.issues.json"
    exit 1
fi
xcrun stapler staple "$image"
xcrun stapler validate "$image"
codesign --verify --strict "$image"
spctl --assess --type open --context context:primary-signature -vv "$image"
hdiutil verify -quiet "$image"
shasum -a 256 "$image" > "$image.sha256.tmp"
mv "$image.sha256.tmp" "$image.sha256"
shasum -a 256 -c "$image.sha256"
echo "Verified the final notarized download"
