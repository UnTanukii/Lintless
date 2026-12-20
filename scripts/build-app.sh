#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

APP_NAME="Lintless"
CONFIG="${CONFIG:-release}"
OUT_DIR="build"
APP="$OUT_DIR/$APP_NAME.app"

swift build -c "$CONFIG" --product "$APP_NAME"
swift build -c "$CONFIG" --product LintlessAgent
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Library/LaunchAgents"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
cp "$BIN_DIR/LintlessAgent" "$APP/Contents/MacOS/Lintless History"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/com.lintless.agent.plist "$APP/Contents/Library/LaunchAgents/"
for catalog in Resources/*.xcstrings; do
  xcrun xcstringstool compile "$catalog" --output-directory "$APP/Contents/Resources"
done
if [ -d Resources/AppIcon.icon ]; then
  xcrun actool Resources/AppIcon.icon Resources/Assets.xcassets --compile "$APP/Contents/Resources" --app-icon AppIcon \
    --accent-color AccentColor --platform macosx --minimum-deployment-target 26.0 \
    --output-partial-info-plist "$OUT_DIR/AppIcon-partial.plist" >/dev/null
fi

if [ "$CONFIG" = "release" ]; then
  strip -x "$APP/Contents/MacOS/$APP_NAME" "$APP/Contents/MacOS/Lintless History"
fi

IDENTITY="${SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
  IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
    | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')"
fi
SIGN="${IDENTITY:--}"

codesign --force --options runtime --sign "$SIGN" --identifier com.lintless.agent "$APP/Contents/MacOS/Lintless History"
codesign --force --options runtime --sign "$SIGN" "$APP"
echo "Signed with: ${IDENTITY:-ad-hoc}"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" >/dev/null 2>&1 || true
echo "Built $APP ($(du -sh "$APP" | cut -f1))"
