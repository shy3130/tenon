#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
set -euo pipefail
cd "$(dirname "$0")/.."
macros="$(xcode-select -p)/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
if [[ -f "$macros" ]]; then
  swift test --disable-xctest --enable-swift-testing -Xswiftc -load-plugin-library -Xswiftc "$macros"
else
  swift test --disable-xctest --enable-swift-testing
fi
swift build --product AnchorProbe
python3 Scripts/test-images.py "$(swift build --show-bin-path)/AnchorProbe"
