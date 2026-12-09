#!/usr/bin/env bash
# App-size gate (ARCHITECTURE §7.3). Measures an unsigned Release .app (binary + resources + appex)
# and fails above the budget: 32MB uncompressed, a conservative proxy for < 40MB download.
#
#   scripts/check-size.sh path/to/Aftie.app [budget-MB]
#   scripts/check-size.sh                      # builds Release for generic iOS first (macOS + Xcode)
set -euo pipefail
BUDGET_MB="${2:-32}"
APP="${1:-}"

if [ -z "$APP" ]; then
  ROOT="$(cd "$(dirname "$0")/.." && pwd)"
  (cd "$ROOT/ios" && xcodebuild build -project Aftie.xcodeproj -scheme Aftie -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath build-release CODE_SIGNING_ALLOWED=NO -quiet)
  APP="$(find "$ROOT/ios/build-release/Build/Products/Release-iphoneos" -maxdepth 1 -name 'Aftie.app' | head -1)"
fi
[ -d "$APP" ] || { echo "size check: no .app at '$APP'"; exit 1; }

KB=$(du -sk "$APP" | cut -f1)
BUDGET_KB=$((BUDGET_MB * 1024))
echo "size check: $(basename "$APP") is ${KB} KB uncompressed (budget ${BUDGET_KB} KB)"
echo "largest files:"
find "$APP" -type f -exec du -k {} + | sort -rn | head -10 | sed "s|$APP/||" | awk '{printf "  %8d KB  %s\n", $1, $2}'
if [ "$KB" -gt "$BUDGET_KB" ]; then
  echo "SIZE CHECK FAILED: over budget by $((KB - BUDGET_KB)) KB"
  exit 1
fi
echo "size check: ok ($((BUDGET_KB - KB)) KB headroom)"
