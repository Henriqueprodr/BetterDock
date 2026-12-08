#!/usr/bin/env bash
# Run BetterDock against throwaway demo data without touching your real setup.
#
#   scripts/demo.sh            build if needed, then launch "BetterDock Demo"
#   scripts/demo.sh --quit     quit the demo copy
#
# The demo is a copy of dist/BetterDock.app with its own bundle id
# (io.github.henriqueprodr.betterdock.demo), so it has separate preferences, and it
# runs with BETTERDOCK_DATA_DIR pointing at a fresh copy of demo/data. Quit your own
# BetterDock first: two docks would fight over the system Dock.
set -euo pipefail
cd "$(dirname "$0")/.."

demo_id=io.github.henriqueprodr.betterdock.demo
root="${BETTERDOCK_DEMO_ROOT:-${TMPDIR:-/tmp}/betterdock-demo}"
app="$root/BetterDock Demo.app"

if [[ "${1:-}" == "--quit" ]]; then
  osascript -e "tell application id \"$demo_id\" to quit" >/dev/null 2>&1 || true
  exit 0
fi

[[ -d dist/BetterDock.app ]] || scripts/build.sh

osascript -e "tell application id \"$demo_id\" to quit" >/dev/null 2>&1 || true
rm -rf "$root"
mkdir -p "$root"
ditto dist/BetterDock.app "$app"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $demo_id" "$app/Contents/Info.plist"
rm -f "$app/Contents/Resources/GoogleOAuthClient.json"
codesign --force --sign - --preserve-metadata=entitlements,flags,runtime "$app" >/dev/null

# Fresh preferences and data every run.
defaults delete "$demo_id" >/dev/null 2>&1 || true
[[ -f demo/defaults.plist ]] && defaults import "$demo_id" demo/defaults.plist
ditto demo/data "$root/data"

open -n --env BETTERDOCK_DATA_DIR="$root/data" "$app"
echo "Launched $app (data: $root/data)"
echo "Control it with: \"$app/Contents/MacOS/BetterDock\" ctl help"
