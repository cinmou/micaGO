#!/usr/bin/env bash
set -euo pipefail

# Update PKGBUILD and .SRCINFO for a published GitHub release version.
# Usage: ./update-pkgbuild.sh <version> [tarball_sha256] [license_sha256]
# If checksums are omitted, downloads SHA256SUMS from the published release and
# computes the local repo LICENSE checksum.

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <version> [tarball_sha256] [license_sha256]" >&2
  exit 1
fi

VERSION="${1#v}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
PKGBUILD="${SCRIPT_DIR}/PKGBUILD"
SRCINFO="${SCRIPT_DIR}/.SRCINFO"

if [[ $# -ge 2 && -n "$2" ]]; then
  TARBALL_SHA="$2"
else
  SUMS_URL="https://github.com/cinmou/micaGO/releases/download/v${VERSION}/SHA256SUMS"
  TARBALL_NAME="micaGO-${VERSION}-Linux.tar.gz"
  TARBALL_SHA="$(curl -fsSL "$SUMS_URL" | awk -v f="$TARBALL_NAME" '$2 == f { print $1; exit }')"
  if [[ -z "$TARBALL_SHA" ]]; then
    echo "Could not find ${TARBALL_NAME} in ${SUMS_URL}" >&2
    exit 1
  fi
fi

if [[ $# -ge 3 && -n "$3" ]]; then
  LICENSE_SHA="$3"
else
  if command -v sha256sum >/dev/null 2>&1; then
    LICENSE_SHA="$(sha256sum "${REPO_ROOT}/LICENSE" | awk '{print $1}')"
  else
    LICENSE_SHA="$(shasum -a 256 "${REPO_ROOT}/LICENSE" | awk '{print $1}')"
  fi
fi

python3 - "$PKGBUILD" "$SRCINFO" "$VERSION" "$TARBALL_SHA" "$LICENSE_SHA" <<'PY'
import pathlib, re, sys

pkgbuild_path, srcinfo_path, version, tarball_sha, license_sha = sys.argv[1:6]

pkgbuild = pathlib.Path(pkgbuild_path).read_text()
pkgbuild = re.sub(r"(?m)^pkgver=.*$", f"pkgver={version}", pkgbuild)
pkgbuild = re.sub(r"(?m)^pkgrel=.*$", "pkgrel=1", pkgbuild)
pkgbuild = re.sub(
    r"sha256sums=\(\n\s+'[0-9a-f]+'\n\s+'[0-9a-f]+'\n\)",
    f"sha256sums=(\n  '{tarball_sha}'\n  '{license_sha}'\n)",
    pkgbuild,
)
pathlib.Path(pkgbuild_path).write_text(pkgbuild)

srcinfo = f"""pkgbase = micago-bin
\tpkgdesc = A self-hosted iMessage bridge client for Linux
\tpkgver = {version}
\tpkgrel = 1
\turl = https://github.com/cinmou/micaGO
\tarch = x86_64
\tlicense = MIT
\tdepends = gtk3
\tdepends = libsecret
\tdepends = libayatana-appindicator
\tdepends = xz
\tprovides = micago
\tconflicts = micago
\toptions = !strip
\tsource = micaGO-{version}-Linux.tar.gz::https://github.com/cinmou/micaGO/releases/download/v{version}/micaGO-{version}-Linux.tar.gz
\tsource = LICENSE-{version}::https://raw.githubusercontent.com/cinmou/micaGO/v{version}/LICENSE
\tsha256sums = {tarball_sha}
\tsha256sums = {license_sha}

pkgname = micago-bin
"""
pathlib.Path(srcinfo_path).write_text(srcinfo)
PY

echo "Updated PKGBUILD and .SRCINFO for v${VERSION}:"
echo "  tarball sha256: ${TARBALL_SHA}"
echo "  license sha256: ${LICENSE_SHA}"
