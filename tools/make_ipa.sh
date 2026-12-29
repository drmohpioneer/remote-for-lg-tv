#!/bin/bash
# Build the unsigned app file for people without a Mac. Sideloadly signs it with their own Apple ID.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
xcodebuild -project LGRemote.xcodeproj -scheme LGRemote -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$work/build" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO APP_BUNDLE_ID=io.github.tvremote APP_TEAM_ID= build >"$work/log" 2>&1 \
  || { grep 'error:' "$work/log" | head; exit 1; }
mkdir -p "$work/Payload" dist
cp -R "$work/build/Build/Products/Release-iphoneos/LGRemote.app" "$work/Payload/"
# A plain Release build still has local symbols containing the builder's source paths.
binary="$work/Payload/LGRemote.app/LGRemote"
xcrun strip -S -x "$binary"
if LC_ALL=C grep -aFq -e "$HOME/" -e "$work/" "$binary"; then
  echo "Local build paths found in the executable. Packaging stopped." >&2
  exit 1
fi
(cd "$work" && zip -Xqry TVRemote.ipa Payload)
mv "$work/TVRemote.ipa" dist/TVRemote.ipa
echo "dist/TVRemote.ipa  $(du -h dist/TVRemote.ipa | cut -f1)"
