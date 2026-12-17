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
version, build = pubspec.split("+")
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
project = "MicaGoServer/micago-mac-companion/MicaGoCompanion.xcodeproj/project.pbxproj"
if values(project, r"CURRENT_PROJECT_VERSION = ([^;]+);") != {build}:
    raise SystemExit(f"{project}: build number must match {build}")
build_sources = {
    "MicaGoServer/micago-server/internal/version/version.go": r"var BuildNumber = (\d+)",
    "MicaGoFlutterClient/lib/core/network/device_identity.dart": r"kAppBuildNumber = (\d+);",
    "MicaGoWindowsClient/Directory.Build.props": r"<MicaGoBuildNumber>(\d+)</MicaGoBuildNumber>",
}
for path, pattern in build_sources.items():
    actual = values(path, pattern)
    if actual != {build}:
        raise SystemExit(f"{path}: expected build {build}, got {sorted(actual)}")
codename = values(
    "MicaGoServer/micago-server/internal/version/version.go",
    r'var Codename = "([^"]+)"',
).pop()
codename_sources = {
    ".github/workflows/release.yml": r'--title "micaGO \$GITHUB_REF_NAME ([A-Za-z0-9_-]+)"',
    "MicaGoFlutterClient/lib/core/l10n/app_localizations.dart": r"settings\.versionFooter': 'v\{version\} ([A-Za-z0-9_-]+)'",
    "MicaGoFlutterClient/lib/features/settings/settings_screen.dart": r"'v\$kAppVersionDisplay ([A-Za-z0-9_-]+)'",
    "MicaGoServer/micago-mac-companion/MicaGoCompanion/ContentView.swift": r'return "v\\\(cleanVersion\)[^"]* ([A-Za-z0-9_-]+)"',
    "MicaGoWindowsClient/src/micaGO.App/Services/LocalizationService.cs": r'values\["version"\] = "v\{0\} ([A-Za-z0-9_-]+)"',
}
for path, pattern in codename_sources.items():
    actual = values(path, pattern)
    if actual != {codename}:
        raise SystemExit(f"{path}: expected codename {codename}, got {sorted(actual)}")
print(f"Versions agree: {version}+{build} ({codename})")
