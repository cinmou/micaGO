#!/usr/bin/env python3
"""Increment platform build numbers independently and keep per-platform files in sync.

Usage:
  python3 scripts/bump-build.py flutter
  python3 scripts/bump-build.py mac
  python3 scripts/bump-build.py windows
  python3 scripts/bump-build.py flutter mac
  python3 scripts/bump-build.py all
  python3 scripts/bump-build.py --dry-run windows
"""
import argparse
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VALID_TARGETS = ("flutter", "mac", "windows")


def replace_exact(rel_path: str, pattern: str, repl_fn, expected_min: int = 1, dry_run: bool = False) -> tuple[int, int]:
    path = ROOT / rel_path
    text = path.read_text(encoding="utf-8")
    matches = list(re.finditer(pattern, text, flags=re.MULTILINE))
    if len(matches) < expected_min:
        raise SystemExit(f"{rel_path}: pattern not found: {pattern}")
    old_values = {int(m.group(1)) for m in matches}
    if len(old_values) != 1:
        raise SystemExit(f"{rel_path}: inconsistent build numbers {sorted(old_values)}")
    old_val = old_values.pop()
    new_val = old_val + 1
    updated = re.sub(pattern, lambda m: repl_fn(m, new_val), text, flags=re.MULTILINE)
    if not dry_run:
        path.write_text(updated, encoding="utf-8")
    return old_val, new_val


def bump_flutter(dry_run: bool) -> tuple[int, int]:
    old_p, new_p = replace_exact(
        "MicaGoFlutterClient/pubspec.yaml",
        r"^version:\s*[^\s+]+\+(\d+)\s*$",
        lambda m, n: re.sub(r"\+\d+", f"+{n}", m.group(0)),
        dry_run=dry_run,
    )
    old_d, new_d = replace_exact(
        "MicaGoFlutterClient/lib/core/network/device_identity.dart",
        r"const int kAppBuildNumber = (\d+);",
        lambda _m, n: f"const int kAppBuildNumber = {n};",
        dry_run=dry_run,
    )
    if old_p != old_d or new_p != new_d:
        raise SystemExit(f"Flutter build mismatch: pubspec={old_p}, device_identity={old_d}")
    return old_p, new_p


def bump_mac(dry_run: bool) -> tuple[int, int]:
    old_x, new_x = replace_exact(
        "MicaGoServer/micago-mac-companion/MicaGoCompanion.xcodeproj/project.pbxproj",
        r"CURRENT_PROJECT_VERSION = (\d+);",
        lambda _m, n: f"CURRENT_PROJECT_VERSION = {n};",
        expected_min=2,
        dry_run=dry_run,
    )
    old_g, new_g = replace_exact(
        "MicaGoServer/micago-server/internal/version/version.go",
        r"var BuildNumber = (\d+)",
        lambda _m, n: f"var BuildNumber = {n}",
        dry_run=dry_run,
    )
    if old_x != old_g or new_x != new_g:
        raise SystemExit(f"macOS build mismatch: pbxproj={old_x}, version.go={old_g}")
    return old_x, new_x


def bump_windows(dry_run: bool) -> tuple[int, int]:
    return replace_exact(
        "MicaGoWindowsClient/Directory.Build.props",
        r"<MicaGoBuildNumber>(\d+)</MicaGoBuildNumber>",
        lambda _m, n: f"<MicaGoBuildNumber>{n}</MicaGoBuildNumber>",
        dry_run=dry_run,
    )


def main() -> None:
    parser = argparse.ArgumentParser(description="Bump micaGO platform build number(s) by +1.")
    parser.add_argument(
        "targets",
        nargs="+",
        choices=(*VALID_TARGETS, "all"),
        help="Platform(s) to bump.",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Show the build bump without modifying files.",
    )
    args = parser.parse_args()

    selected: list[str] = []
    for t in args.targets:
        if t == "all":
            for v in VALID_TARGETS:
                if v not in selected:
                    selected.append(v)
        elif t not in selected:
            selected.append(t)

    handlers = {
        "flutter": bump_flutter,
        "mac": bump_mac,
        "windows": bump_windows,
    }
    prefix = "[dry-run] " if args.dry_run else ""
    for target in selected:
        old_val, new_val = handlers[target](args.dry_run)
        print(f"{prefix}{target}: build {old_val} -> {new_val}")

    if not args.dry_run:
        subprocess.run([sys.executable, str(ROOT / "scripts/check-versions.py")], check=True)


if __name__ == "__main__":
    main()
