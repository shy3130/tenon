#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
set -euo pipefail
cd "$(dirname "$0")/.."
config="${1:-release}"
if [[ "$config" != release && "$config" != debug ]]; then
  echo "Usage: Scripts/build.sh release|debug" >&2
  exit 2
fi
# Keep the publisher's signing identity consistent across updates. Never fall
# back to an ad hoc signature when an explicit identity is unavailable.
identity="${TENON_SIGN_IDENTITY:--}"
timestamp=--timestamp
if [[ "$identity" == "-" ]]; then timestamp=--timestamp=none; fi
signing=(--force --sign "$identity" --options runtime "$timestamp")

swift build -c "$config" --product Tenon
swift build -c "$config" --product TenonCheck
binaries="$(swift build -c "$config" --show-bin-path)"
root="dist/$config/Tenon.app"
mkdir -p "$root/Contents/MacOS" "$root/Contents/Resources" "$root/Contents/Helpers"
install -m 755 "$binaries/TenonCheck" "$root/Contents/Helpers/tenon-check"
codesign "${signing[@]}" "$root/Contents/Helpers/tenon-check"
install -m 644 Resources/tenon.zsh "$root/Contents/Resources/"
install -m 755 "$binaries/Tenon" "$root/Contents/MacOS/Tenon"
install -m 644 Resources/Info.plist "$root/Contents/Info.plist"
if [[ -n "${TENON_UPDATE_FEED_URL:-}" ]]; then
  # Release metadata is embedded before signing. A normal local build has no feed.
  plutil -insert TenonUpdateFeedURL -string "$TENON_UPDATE_FEED_URL" "$root/Contents/Info.plist"
fi
install -m 644 LICENSE NOTICE COMMERCIAL.md "$root/Contents/Resources/"
plutil -lint "$root/Contents/Info.plist"
swift Scripts/Icon.swift .build/Tenon.iconset
iconfile="$(plutil -extract CFBundleIconFile raw -o - "$root/Contents/Info.plist")"
iconutil --convert icns --output "$root/Contents/Resources/$iconfile" .build/Tenon.iconset
codesign "${signing[@]}" "$root"
codesign --verify --deep --strict --verbose=2 "$root"
echo "$PWD/$root"
