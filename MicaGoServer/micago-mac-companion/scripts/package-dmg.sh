#!/bin/zsh
# Build micaGO Companion.app with a bundled universal Go backend, then create a DMG.
#
# Local ad-hoc signed build:
#   ./scripts/package-dmg.sh
#
# Signed + notarized build:
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
#   NOTARIZE=1 NOTARY_KEYCHAIN_PROFILE="micaGO-notary" ./scripts/package-dmg.sh
#
# CI may instead provide APPLE_ID, APPLE_TEAM_ID, and APPLE_APP_PASSWORD.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
COMPANION_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
SERVER_DIR="$(cd "$COMPANION_DIR/../micago-server" && pwd)"
REPO_ROOT="$(cd "$COMPANION_DIR/../.." && pwd)"
VERSION="${VERSION:-1.0.1}"
CONFIGURATION="${CONFIGURATION:-Release}"
DEFAULT_BUMP_BUILD="1"
if [ "${CI:-}" = "true" ]; then
  DEFAULT_BUMP_BUILD="0"
fi
BUMP_BUILD="${BUMP_BUILD:-$DEFAULT_BUMP_BUILD}"
if [ "$BUMP_BUILD" = "1" ] && [ -f "$REPO_ROOT/scripts/bump-build.py" ]; then
  echo "==> Bumping macOS build number (+1)"
  python3 "$REPO_ROOT/scripts/bump-build.py" mac
fi
GENERATE_APPCAST="${GENERATE_APPCAST:-${NOTARIZE:-0}}"
if [ "$GENERATE_APPCAST" = "1" ] && { [ -z "${SIGN_IDENTITY:-}" ] || [ "${NOTARIZE:-0}" != "1" ]; }; then
  echo "error: public update packages require SIGN_IDENTITY and NOTARIZE=1" >&2
  exit 1
fi
DERIVED_DATA="${DERIVED_DATA:-$COMPANION_DIR/build/DerivedData}"
ARTIFACT_DIR="${ARTIFACT_DIR:-$COMPANION_DIR/build/release}"
BACKEND_DIR="$ARTIFACT_DIR/backend"
APP_PATH="$DERIVED_DATA/Build/Products/$CONFIGURATION/MicaGoCompanion.app"
DMG_PATH="$ARTIFACT_DIR/micaGO-$VERSION-Mac.dmg"
APPCAST_PATH="$ARTIFACT_DIR/appcast.xml"
APPCAST_STAGING_DIR="$ARTIFACT_DIR/appcast-staging"
DMG_STAGING_DIR="$ARTIFACT_DIR/dmg-staging"
DMG_BACKGROUND_PATH="$ARTIFACT_DIR/dmg-background.png"
SWIFT_MODULE_CACHE_DIR="$ARTIFACT_DIR/swift-module-cache"
DMG_VOLUME_NAME="${DMG_VOLUME_NAME:-micaGO}"
DMG_APP_NAME="${DMG_APP_NAME:-micaGO Companion.app}"
DMG_WINDOW_WIDTH="${DMG_WINDOW_WIDTH:-}"
DMG_WINDOW_HEIGHT="${DMG_WINDOW_HEIGHT:-}"

mkdir -p "$BACKEND_DIR" "$ARTIFACT_DIR"

if [ "${GENERATE_APPCAST:-0}" = "1" ] && [ -z "${SIGN_IDENTITY:-}" ]; then
  echo "error: GENERATE_APPCAST=1 requires a Developer ID SIGN_IDENTITY" >&2
  exit 1
fi

COMMIT="$(cd "$SERVER_DIR" && git rev-parse --short HEAD 2>/dev/null || echo unknown)"
if [ -n "$(cd "$SERVER_DIR" && git status --porcelain -- . 2>/dev/null)" ]; then
  COMMIT="${COMMIT}-dirty"
fi
BUILD_TIME="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
LDFLAGS="-s -w -X micagoserver/internal/version.Commit=$COMMIT -X micagoserver/internal/version.BuildTime=$BUILD_TIME"

# The backend links through cgo (go-sqlite3). When macOS is newer than the
# selected Xcode, xcrun pairs Xcode's older linker with the Command Line Tools'
# newer SDK and the link fails ("unknown architecture arm64e.x1"). The Command
# Line Tools linker always matches its own SDK, so the Go step prefers it.
GO_DEVELOPER_DIR="${GO_DEVELOPER_DIR:-}"
if [ -z "$GO_DEVELOPER_DIR" ] && [ -x /Library/Developer/CommandLineTools/usr/bin/clang ]; then
  GO_DEVELOPER_DIR=/Library/Developer/CommandLineTools
fi

echo "==> Building universal Go backend ($VERSION)"
(
  cd "$SERVER_DIR"
  export GOCACHE="${GOCACHE:-$SERVER_DIR/.gocache}"
  if [ -n "$GO_DEVELOPER_DIR" ]; then
    export DEVELOPER_DIR="$GO_DEVELOPER_DIR"
  fi
  # cgo's C objects otherwise target the build host's macOS (a backend built on
  # macOS 27 declared minos 27.0) and refuse to launch on older systems. Match
  # the Companion's deployment target.
  BACKEND_MIN_MACOS="${BACKEND_MIN_MACOS:-13.0}"
  export MACOSX_DEPLOYMENT_TARGET="$BACKEND_MIN_MACOS"
  export CGO_CFLAGS="${CGO_CFLAGS:--O2} -mmacosx-version-min=$BACKEND_MIN_MACOS"
  export CGO_LDFLAGS="${CGO_LDFLAGS:--O2} -mmacosx-version-min=$BACKEND_MIN_MACOS"
  GOOS=darwin GOARCH=arm64 go build -trimpath -ldflags "$LDFLAGS" -o "$BACKEND_DIR/micago-arm64" ./cmd/micago
  GOOS=darwin GOARCH=amd64 go build -trimpath -ldflags "$LDFLAGS" -o "$BACKEND_DIR/micago-amd64" ./cmd/micago
)
lipo -create -output "$BACKEND_DIR/micago" "$BACKEND_DIR/micago-arm64" "$BACKEND_DIR/micago-amd64"
chmod +x "$BACKEND_DIR/micago"
"$BACKEND_DIR/micago" --version
echo "Backend minimum macOS (per arch): $(vtool -show-build "$BACKEND_DIR/micago" | awk '/minos/ {printf "%s ", $2}')"

echo "==> Building micaGO Companion.app"
XCODE_SIGNING_ARGS=()
if [ -z "${SIGN_IDENTITY:-}" ]; then
  XCODE_SIGNING_ARGS=(
    CODE_SIGNING_ALLOWED=NO
    CODE_SIGNING_REQUIRED=NO
    CODE_SIGN_IDENTITY=-
  )
else
  XCODE_SIGNING_ARGS=(
    CODE_SIGN_STYLE=Manual
    CODE_SIGN_IDENTITY="$SIGN_IDENTITY"
  )
  if [ -n "${APPLE_TEAM_ID:-}" ]; then
    XCODE_SIGNING_ARGS+=(DEVELOPMENT_TEAM="$APPLE_TEAM_ID")
  fi
fi
# Without a generic destination xcodebuild builds only the host architecture,
# which shipped an arm64-only app (and an arm64-only Sparkle appcast entry).
xcodebuild \
  -project "$COMPANION_DIR/MicaGoCompanion.xcodeproj" \
  -scheme MicaGoCompanion \
  -configuration "$CONFIGURATION" \
  -destination "generic/platform=macOS" \
  -derivedDataPath "$DERIVED_DATA" \
  "${XCODE_SIGNING_ARGS[@]}" \
  build

if [ ! -d "$APP_PATH" ]; then
  echo "error: app not found at $APP_PATH" >&2
  exit 1
fi
APP_EXECUTABLE="$(plutil -extract CFBundleExecutable raw -o - "$APP_PATH/Contents/Info.plist")"
echo "Server UI architectures: $(lipo -archs "$APP_PATH/Contents/MacOS/$APP_EXECUTABLE")"

echo "==> Installing bundled backend"
mkdir -p "$APP_PATH/Contents/MacOS"
cp "$BACKEND_DIR/micago" "$APP_PATH/Contents/MacOS/micago-server"
chmod +x "$APP_PATH/Contents/MacOS/micago-server"

if [ -n "${SIGN_IDENTITY:-}" ]; then
  echo "==> Signing bundled executables and app"
  CODESIGN_TIMESTAMP_ARGS=(--timestamp)
  if [ "${SIGN_TIMESTAMP:-1}" = "0" ]; then
    CODESIGN_TIMESTAMP_ARGS=(--timestamp=none)
  fi
  codesign --force --options runtime "${CODESIGN_TIMESTAMP_ARGS[@]}" --entitlements "$COMPANION_DIR/MicaGoCompanion/Automation.entitlements" --sign "$SIGN_IDENTITY" "$APP_PATH/Contents/MacOS/micago-server"
  if [ -f "$APP_PATH/Contents/MacOS/micago-imcore-helper" ]; then
    codesign --force --options runtime "${CODESIGN_TIMESTAMP_ARGS[@]}" --sign "$SIGN_IDENTITY" "$APP_PATH/Contents/MacOS/micago-imcore-helper"
  fi
  SPARKLE_FRAMEWORK="$APP_PATH/Contents/Frameworks/Sparkle.framework"
  if [ -d "$SPARKLE_FRAMEWORK" ]; then
    echo "==> Re-signing Sparkle components for Developer ID distribution"
    SPARKLE_VERSION="$SPARKLE_FRAMEWORK/Versions/Current"
    codesign --force --options runtime "${CODESIGN_TIMESTAMP_ARGS[@]}" \
      --preserve-metadata=identifier,entitlements \
      --sign "$SIGN_IDENTITY" "$SPARKLE_VERSION/XPCServices/Downloader.xpc"
    codesign --force --options runtime "${CODESIGN_TIMESTAMP_ARGS[@]}" \
      --preserve-metadata=identifier,entitlements \
      --sign "$SIGN_IDENTITY" "$SPARKLE_VERSION/XPCServices/Installer.xpc"
    codesign --force --options runtime "${CODESIGN_TIMESTAMP_ARGS[@]}" \
      --preserve-metadata=identifier,entitlements \
      --sign "$SIGN_IDENTITY" "$SPARKLE_VERSION/Updater.app"
    codesign --force --options runtime "${CODESIGN_TIMESTAMP_ARGS[@]}" \
      --preserve-metadata=identifier,entitlements \
      --sign "$SIGN_IDENTITY" "$SPARKLE_VERSION/Autoupdate"
    codesign --force --options runtime "${CODESIGN_TIMESTAMP_ARGS[@]}" \
      --preserve-metadata=identifier,entitlements \
      --sign "$SIGN_IDENTITY" "$SPARKLE_FRAMEWORK"
  fi
  codesign --force --options runtime "${CODESIGN_TIMESTAMP_ARGS[@]}" --entitlements "$COMPANION_DIR/MicaGoCompanion/Automation.entitlements" --sign "$SIGN_IDENTITY" "$APP_PATH"
  codesign --verify --deep --strict --verbose=2 "$APP_PATH"
else
  echo "==> SIGN_IDENTITY not set; ad-hoc signing bundled executables and app for local testing"
  codesign --force --entitlements "$COMPANION_DIR/MicaGoCompanion/Automation.entitlements" --sign - "$APP_PATH/Contents/MacOS/micago-server"
  if [ -f "$APP_PATH/Contents/MacOS/micago-imcore-helper" ]; then
    codesign --force --sign - "$APP_PATH/Contents/MacOS/micago-imcore-helper"
  fi
  SPARKLE_FRAMEWORK="$APP_PATH/Contents/Frameworks/Sparkle.framework"
  if [ -d "$SPARKLE_FRAMEWORK" ]; then
    SPARKLE_VERSION="$SPARKLE_FRAMEWORK/Versions/Current"
    codesign --force --preserve-metadata=identifier,entitlements --sign - "$SPARKLE_VERSION/XPCServices/Downloader.xpc"
    codesign --force --preserve-metadata=identifier,entitlements --sign - "$SPARKLE_VERSION/XPCServices/Installer.xpc"
    codesign --force --preserve-metadata=identifier,entitlements --sign - "$SPARKLE_VERSION/Updater.app"
    codesign --force --preserve-metadata=identifier,entitlements --sign - "$SPARKLE_VERSION/Autoupdate"
    codesign --force --preserve-metadata=identifier,entitlements --sign - "$SPARKLE_FRAMEWORK"
  fi
  codesign --force --entitlements "$COMPANION_DIR/MicaGoCompanion/Automation.entitlements" --sign - "$APP_PATH"
  codesign --verify --deep --strict --verbose=2 "$APP_PATH"
fi

echo "==> Creating DMG"
if ! command -v create-dmg >/dev/null 2>&1; then
  echo "error: create-dmg is required. Install it with: brew install create-dmg" >&2
  exit 1
fi

rm -f "$DMG_PATH"
rm -rf "$DMG_STAGING_DIR"
mkdir -p "$DMG_STAGING_DIR"

ditto "$APP_PATH" "$DMG_STAGING_DIR/$DMG_APP_NAME"
mkdir -p "$SWIFT_MODULE_CACHE_DIR"
CLANG_MODULE_CACHE_PATH="$SWIFT_MODULE_CACHE_DIR" \
  swift "$SCRIPT_DIR/make-dmg-background.swift" "$DMG_BACKGROUND_PATH"

# Finder layout uses points. Retina PNGs have twice as many pixels at 144
# DPI; interpreting pixels as points doubles the window and misplaces icons.
if [ -z "$DMG_WINDOW_WIDTH" ]; then
  DMG_WINDOW_WIDTH="$(sips -g pixelWidth -g dpiWidth "$DMG_BACKGROUND_PATH" 2>/dev/null | awk '/pixelWidth/ {pixels=$2} /dpiWidth/ {dpi=$2} END {if (dpi > 0) printf "%.0f", pixels * 72 / dpi; else print pixels}')"
fi
if [ -z "$DMG_WINDOW_HEIGHT" ]; then
  DMG_WINDOW_HEIGHT="$(sips -g pixelHeight -g dpiHeight "$DMG_BACKGROUND_PATH" 2>/dev/null | awk '/pixelHeight/ {pixels=$2} /dpiHeight/ {dpi=$2} END {if (dpi > 0) printf "%.0f", pixels * 72 / dpi; else print pixels}')"
fi
DMG_WINDOW_WIDTH="${DMG_WINDOW_WIDTH:-660}"
DMG_WINDOW_HEIGHT="${DMG_WINDOW_HEIGHT:-420}"
# Match the arrow's 216-point top-origin center in make-dmg-background.swift.
APP_ICON_X=$((DMG_WINDOW_WIDTH * 180 / 660))
APP_ICON_Y=$((DMG_WINDOW_HEIGHT * 216 / 420))
APPLICATIONS_ICON_X=$((DMG_WINDOW_WIDTH * 480 / 660))
APPLICATIONS_ICON_Y="$APP_ICON_Y"
echo "Finder layout: ${DMG_WINDOW_WIDTH}x${DMG_WINDOW_HEIGHT} points; icons at ${APP_ICON_X},${APP_ICON_Y} and ${APPLICATIONS_ICON_X},${APPLICATIONS_ICON_Y}"

create-dmg \
  --volname "$DMG_VOLUME_NAME" \
  --background "$DMG_BACKGROUND_PATH" \
  --window-pos 100 100 \
  --window-size "$DMG_WINDOW_WIDTH" "$DMG_WINDOW_HEIGHT" \
  --icon-size 96 \
  --icon "$DMG_APP_NAME" "$APP_ICON_X" "$APP_ICON_Y" \
  --hide-extension "$DMG_APP_NAME" \
  --app-drop-link "$APPLICATIONS_ICON_X" "$APPLICATIONS_ICON_Y" \
  --no-internet-enable \
  --hdiutil-quiet \
  "$DMG_PATH" \
  "$DMG_STAGING_DIR"

rm -rf "$DMG_STAGING_DIR"

if [ -n "${SIGN_IDENTITY:-}" ]; then
  codesign --force "${CODESIGN_TIMESTAMP_ARGS[@]}" --sign "$SIGN_IDENTITY" "$DMG_PATH"
  codesign --verify --strict --verbose=2 "$DMG_PATH"
fi

if [ "${NOTARIZE:-0}" = "1" ]; then
  echo "==> Notarizing DMG"
  if [ -n "${NOTARY_KEYCHAIN_PROFILE:-}" ]; then
    xcrun notarytool submit "$DMG_PATH" \
      --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" \
      --wait
  else
    : "${APPLE_ID:?APPLE_ID is required when NOTARIZE=1 without NOTARY_KEYCHAIN_PROFILE}"
    : "${APPLE_TEAM_ID:?APPLE_TEAM_ID is required when NOTARIZE=1 without NOTARY_KEYCHAIN_PROFILE}"
    : "${APPLE_APP_PASSWORD:?APPLE_APP_PASSWORD is required when NOTARIZE=1 without NOTARY_KEYCHAIN_PROFILE}"
    xcrun notarytool submit "$DMG_PATH" \
      --apple-id "$APPLE_ID" \
      --team-id "$APPLE_TEAM_ID" \
      --password "$APPLE_APP_PASSWORD" \
      --wait
  fi
  xcrun stapler staple "$DMG_PATH"
  xcrun stapler validate "$DMG_PATH"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG_PATH"
fi

if [ "${GENERATE_APPCAST:-0}" = "1" ]; then
  GENERATE_APPCAST_TOOL="$DERIVED_DATA/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast"
  if [ ! -x "$GENERATE_APPCAST_TOOL" ]; then
    echo "error: Sparkle generate_appcast tool not found at $GENERATE_APPCAST_TOOL" >&2
    exit 1
  fi

  echo "==> Generating signed Sparkle appcast"
  rm -rf "$APPCAST_STAGING_DIR"
  mkdir -p "$APPCAST_STAGING_DIR"
  cp "$DMG_PATH" "$APPCAST_STAGING_DIR/"

  APPCAST_ARGS=(
    --download-url-prefix "https://github.com/cinmou/MicaGo/releases/download/v$VERSION/"
    --link "https://github.com/cinmou/MicaGo/releases/latest"
    --maximum-versions 1
    --maximum-deltas 0
    -o "$APPCAST_STAGING_DIR/appcast.xml"
    "$APPCAST_STAGING_DIR"
  )
  if [ -n "${SPARKLE_PRIVATE_KEY:-}" ]; then
    print -rn -- "$SPARKLE_PRIVATE_KEY" | "$GENERATE_APPCAST_TOOL" --ed-key-file - "${APPCAST_ARGS[@]}"
  else
    "$GENERATE_APPCAST_TOOL" "${APPCAST_ARGS[@]}"
  fi
  xcrun swift "$SCRIPT_DIR/validate-update.swift" "$APPCAST_STAGING_DIR/appcast.xml" "$DMG_PATH" "$APP_PATH/Contents/Info.plist" "$VERSION"
  cp "$APPCAST_STAGING_DIR/appcast.xml" "$APPCAST_PATH"
  rm -rf "$APPCAST_STAGING_DIR"
  echo "Appcast: $APPCAST_PATH"
fi

echo "DMG: $DMG_PATH"
