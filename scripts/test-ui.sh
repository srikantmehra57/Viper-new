#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bash scripts/prepare-fonts.sh
python3 scripts/generate-ui-test-project.py
xcodebuild -project .build/ui-tests/ViperUITests.xcodeproj -scheme ViperUITests \
    -destination 'platform=macOS' -derivedDataPath .build/ui-derived \
    -parallel-testing-enabled NO test "$@"
