#!/bin/bash
# Builds "Claude Accounts.app" into ./build. Needs only the Xcode Command Line Tools.
#   ./build.sh            build
#   ./build.sh install    build, then copy the app into /Applications
set -euo pipefail
cd "$(dirname "$0")"

OUT="build"
APP="$OUT/Claude Accounts.app"
TARGET="$(uname -m)-apple-macos13.0"   # arm64 on Apple silicon, x86_64 on Intel

if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "error: the Xcode Command Line Tools are missing. Run: xcode-select --install" >&2
  exit 1
fi

rm -rf "$OUT"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# The launcher that goes inside every account app.
swiftc -O -target "$TARGET" Sources/Core/Core.swift Sources/Launcher/main.swift \
  -o "$APP/Contents/Resources/launcher"

# The controller app.
swiftc -O -target "$TARGET" -parse-as-library Sources/Core/*.swift Sources/App/*.swift \
  -o "$APP/Contents/MacOS/ClaudeAccounts"

cp Support/Info.plist "$APP/Contents/Info.plist"

# Its own icon: a sunburst with two bot badges, so it is not mistaken for one of the Claude apps.
"$APP/Contents/MacOS/ClaudeAccounts" --make-icon "$APP/Contents/Resources/AppIcon.icns" \
  || echo "note: built without an icon"

# The background helper that can act as default browser and send each account's links to its own browser.
LINKS="$APP/Contents/Helpers/Claude Accounts Links.app"
mkdir -p "$LINKS/Contents/MacOS" "$LINKS/Contents/Resources"
swiftc -O -target "$TARGET" Sources/Core/*.swift Sources/Links/main.swift \
  -o "$LINKS/Contents/MacOS/ClaudeAccountsLinks"
cp Support/Links-Info.plist "$LINKS/Contents/Info.plist"
cp "$APP/Contents/Resources/AppIcon.icns" "$LINKS/Contents/Resources/AppIcon.icns" 2>/dev/null || true

codesign --force -s - "$LINKS"
codesign --force -s - "$APP"

# Making the icon ran the app from this folder, which makes macOS list this copy as an app too.
# Take it off the list again, so the only Claude Accounts macOS knows is the installed one.
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
"$LSREGISTER" -u "$LINKS" >/dev/null 2>&1 || true
"$LSREGISTER" -u "$APP" >/dev/null 2>&1 || true
echo "built: $APP"

if [ "${1:-}" = "install" ]; then
  DEST="/Applications/Claude Accounts.app"
  # Close a running Claude Accounts and its link helper first, each by its own name: this never
  # touches Claude itself. The next link starts the new helper.
  osascript -e 'tell application id "local.claudeaccounts.controller" to quit' >/dev/null 2>&1 || true
  sleep 1
  pkill -x ClaudeAccounts >/dev/null 2>&1 || true
  pkill -x ClaudeAccountsLinks >/dev/null 2>&1 || true
  # Update in place. Deleting the app first makes macOS forget that its link helper is the default
  # browser, and the "own browser per account" setting then switches itself off.
  mkdir -p "$DEST"
  rsync -a --delete "$APP/" "$DEST/"
  touch "$DEST"
  "$LSREGISTER" -f "$DEST" >/dev/null 2>&1 || true
  "$LSREGISTER" -f "$DEST/Contents/Helpers/Claude Accounts Links.app" >/dev/null 2>&1 || true
  echo "installed: $DEST"
fi
