#!/usr/bin/env bash
# Build BetterDock.app (Release, universal arm64 + x86_64) into dist/.
#
#   scripts/build.sh              build dist/BetterDock.app
#   scripts/build.sh --debug      Debug configuration instead of Release
#   scripts/build.sh --install    also copy it to /Applications (quits a running BetterDock first)
#   scripts/build.sh --zip        also write dist/BetterDock-<version>.zip and its SHA-256
#
# Signing: ad hoc by default (Config/Signing.xcconfig). To sign with your own team, create
# Config/Signing.local.xcconfig (see the .example next to it) or set CODESIGN_IDENTITY.
set -euo pipefail
cd "$(dirname "$0")/.."

config=Release install=0 zip=0
for arg in "$@"; do
  case "$arg" in
    --debug) config=Debug ;;
    --install) install=1 ;;
    --zip) zip=1 ;;
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
    *) echo "unknown option: $arg" >&2; exit 64 ;;
  esac
done

die() { echo "error: $*" >&2; exit 1; }

command -v xcodebuild >/dev/null || die "Xcode is required (xcode-select --install is not enough; install Xcode 26 or later)."
xcode_major=$(xcodebuild -version | awk '/^Xcode/ {split($2, v, "."); print v[1]}')
[[ "${xcode_major:-0}" -ge 26 ]] || die "Xcode 26 or later is required (found $(xcodebuild -version | head -1))."

extra=()
[[ -n "${CODESIGN_IDENTITY:-}" ]] && extra+=("CODE_SIGN_IDENTITY=$CODESIGN_IDENTITY")
# A zip is for sharing: never bundle a local Google OAuth client secret into it.
[[ $zip -eq 1 ]] && extra+=("BUNDLE_LOCAL_OAUTH_CLIENT=NO")

xcodebuild -project Docky.xcodeproj -scheme Docky -configuration "$config" -destination 'generic/platform=macOS' \
  -derivedDataPath build/dist ONLY_ACTIVE_ARCH=NO ARCHS="arm64 x86_64" \
  "${extra[@]+"${extra[@]}"}" build | grep -E "^(error|warning: .*BetterDock|\*\*)" || true
[[ ${PIPESTATUS[0]} -eq 0 ]] || die "xcodebuild failed (re-run without the filter for details: see build/dist/Logs)."

app="build/dist/Build/Products/$config/BetterDock.app"
[[ -d "$app" ]] || die "build finished but $app is missing."

mkdir -p dist
rm -rf dist/BetterDock.app
ditto "$app" dist/BetterDock.app
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" dist/BetterDock.app/Contents/Info.plist)
echo "Built dist/BetterDock.app $version ($(lipo -archs dist/BetterDock.app/Contents/MacOS/BetterDock))"

if [[ $zip -eq 1 ]]; then
  [[ ! -e dist/BetterDock.app/Contents/Resources/GoogleOAuthClient.json ]] || die "refusing to zip a build that bundles Config/Local/GoogleOAuthClient.json."
  out="dist/BetterDock-$version.zip"
  rm -f "$out"
  ditto -c -k --keepParent dist/BetterDock.app "$out"
  (cd dist && shasum -a 256 "$(basename "$out")" | tee "$(basename "$out").sha256")
fi

if [[ $install -eq 1 ]]; then
  osascript -e 'tell application id "io.github.henriqueprodr.betterdock" to quit' >/dev/null 2>&1 || true
  sleep 1
  rm -rf /Applications/BetterDock.app
  ditto dist/BetterDock.app /Applications/BetterDock.app
  echo "Installed /Applications/BetterDock.app"
fi
