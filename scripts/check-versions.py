#!/usr/bin/env python3
"""Reject release metadata drift before packaging any platform."""
import re
from pathlib import Path

root = Path(__file__).resolve().parents[1]


def values(path, pattern):
    matches = re.findall(pattern, (root / path).read_text())
    if not matches:
        raise SystemExit(f"No version found in {path}")
    return set(matches)


pubspec = values("MicaGoFlutterClient/pubspec.yaml", r"(?m)^version:\s*(\S+)").pop()
version, flutter_build = pubspec.split("+")
sources = {
    "MicaGoServer/micago-server/internal/version/version.go": r'var Version = "v([^"]+)"',
    "MicaGoFlutterClient/lib/core/network/device_identity.dart": r"kAppVersion = '([^']+)'",
    "MicaGoServer/micago-mac-companion/MicaGoCompanion.xcodeproj/project.pbxproj": r"MARKETING_VERSION = ([^;]+);",
    "MicaGoServer/micago-mac-companion/scripts/package-dmg.sh": r'VERSION="\$\{VERSION:-([^}]+)\}"',
    "MicaGoWindowsClient/Directory.Build.props": r"<MicaGoVersion>([^<]+)</MicaGoVersion>",
}
for path, pattern in sources.items():
    actual = values(path, pattern)
    if actual != {version}:
        raise SystemExit(f"{path}: expected {version}, got {sorted(actual)}")

# Build numbers evolve independently per platform, while staying internally
# consistent within each platform (Flutter, macOS server+companion, Windows).
flutter_identity = "MicaGoFlutterClient/lib/core/network/device_identity.dart"
if values(flutter_identity, r"kAppBuildNumber = (\d+);") != {flutter_build}:
    raise SystemExit(f"{flutter_identity}: expected Flutter build {flutter_build}")

mac_project = "MicaGoServer/micago-mac-companion/MicaGoCompanion.xcodeproj/project.pbxproj"
mac_builds = values(mac_project, r"CURRENT_PROJECT_VERSION = (\d+);")
if len(mac_builds) != 1:
    raise SystemExit(f"{mac_project}: inconsistent build numbers {sorted(mac_builds)}")
mac_build = mac_builds.pop()
go_version = "MicaGoServer/micago-server/internal/version/version.go"
if values(go_version, r"var BuildNumber = (\d+)") != {mac_build}:
    raise SystemExit(f"{go_version}: expected macOS build {mac_build}")

win_props = "MicaGoWindowsClient/Directory.Build.props"
win_builds = values(win_props, r"<MicaGoBuildNumber>(\d+)</MicaGoBuildNumber>")
if len(win_builds) != 1:
    raise SystemExit(f"{win_props}: inconsistent build numbers {sorted(win_builds)}")
win_build = win_builds.pop()

codename = values(
    "MicaGoServer/micago-server/internal/version/version.go",
    r'var Codename = "([^"]+)"',
).pop()
codename_sources = {
    ".github/workflows/release.yml": r'--title "micaGO \$GITHUB_REF_NAME ([A-Za-z0-9_-]+)"',
    "MicaGoFlutterClient/lib/core/l10n/app_localizations.dart": r"settings\.versionFooter': 'v\{version\} ([A-Za-z0-9_-]+)'",
    "MicaGoFlutterClient/lib/features/settings/settings_screen.dart": r"'v\$kAppVersionDisplay ([A-Za-z0-9_-]+)'",
    "MicaGoServer/micago-mac-companion/MicaGoCompanion/Views/AboutView.swift": r'return "v\\\(cleanVersion\)[^"]* ([A-Za-z0-9_-]+)"',
    "MicaGoWindowsClient/src/micaGO.App/Services/LocalizationService.cs": r'values\["version"\] = "v\{0\} ([A-Za-z0-9_-]+)"',
}
for path, pattern in codename_sources.items():
    actual = values(path, pattern)
    if actual != {codename}:
        raise SystemExit(f"{path}: expected codename {codename}, got {sorted(actual)}")
print(
    f"Versions agree: {version} ({codename}; "
    f"builds flutter={flutter_build}, mac={mac_build}, windows={win_build})"
)
