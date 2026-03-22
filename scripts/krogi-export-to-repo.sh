#!/usr/bin/env bash
# Regenerate exports/krogi-calibration-bundle/generated/*.json for Krogi handoff.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
touch /tmp/gus-krogi-export-requested
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' \
  -only-testing:GusTests/KrogiCalibrationExportTests/testExportKrogiBundleToExportsDirectory \
  test
echo "Done. Output: $ROOT/exports/krogi-calibration-bundle/generated/"
