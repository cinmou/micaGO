#!/usr/bin/env bash
# Build Flutter release artifacts (Android APKs or Linux bundle) with automatic
# Flutter build+1 on local builds. Set BUMP_BUILD=0 (or CI=true) to skip bumping.
#
# Examples:
#   ./MicaGoFlutterClient/scripts/build-release.sh android
#   ./MicaGoFlutterClient/scripts/build-release.sh android --debug
#   ./MicaGoFlutterClient/scripts/build-release.sh linux
#   BUMP_BUILD=0 ./MicaGoFlutterClient/scripts/build-release.sh android
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
FLUTTER_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO_ROOT="$(cd "$FLUTTER_DIR/.." && pwd)"

TARGET="${1:-}"
MODE="${2:---release}"

if [[ "$TARGET" != "android" && "$TARGET" != "linux" ]]; then
  echo "Usage: $0 <android|linux> [--release|--debug]" >&2
  exit 1
fi

if [[ "$MODE" != "--release" && "$MODE" != "--debug" ]]; then
  echo "Unsupported mode: $MODE (expected --release or --debug)" >&2
  exit 1
fi

DEFAULT_BUMP="1"
if [[ "${CI:-}" == "true" ]]; then
  DEFAULT_BUMP="0"
fi
BUMP_BUILD="${BUMP_BUILD:-$DEFAULT_BUMP}"

if [[ "$BUMP_BUILD" == "1" ]]; then
  python3 "$REPO_ROOT/scripts/bump-build.py" flutter
fi

cd "$FLUTTER_DIR"
flutter pub get

if [[ "$TARGET" == "android" ]]; then
  if [[ "$MODE" == "--debug" ]]; then
    flutter build apk --debug
  else
    flutter build apk --release \
      --split-per-abi \
      --target-platform android-arm64,android-arm \
      --split-debug-info=build/app/outputs/symbols
  fi
else
  if [[ "$MODE" == "--debug" ]]; then
    flutter build linux --debug
  else
    flutter build linux --release
  fi
fi
