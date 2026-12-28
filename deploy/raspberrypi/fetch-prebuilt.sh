#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# Wanaka Security — Fetch Prebuilt Raspberry Pi Zero 2 W (aarch64-linux) Binary
#
# Downloads the prebuilt Rust release tarball from GitHub Releases (built on
# GitHub Actions ubuntu-24.04-arm), verifies SHA-256 checksums, and installs
# the single binary atomically to /opt/wanaka-security/bin/wanaka-security.
# =============================================================================

TARGET_BIN="${1:-/opt/wanaka-security/bin/wanaka-security}"
REPO_SLUG="${WANAKA_REPO_SLUG:-mtirao/wanaka_security_system}"
RELEASE_TAG="${WANAKA_RELEASE_TAG:-rpi-latest}"
BASE_URL="https://github.com/${REPO_SLUG}/releases/download/${RELEASE_TAG}"

TMP_DIR="$(mktemp -d /tmp/wanaka-rpi-fetch.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "    Checking prebuilt release '${RELEASE_TAG}' from ${REPO_SLUG}..."
curl -fsSL "${BASE_URL}/sha256sums.txt" -o "${TMP_DIR}/sha256sums.txt"
curl -fL --progress-bar "${BASE_URL}/wanaka-security-rpi-aarch64.tar.gz" -o "${TMP_DIR}/wanaka-security-rpi-aarch64.tar.gz"

echo "    Verifying SHA-256 checksum..."
(cd "$TMP_DIR" && sha256sum -c sha256sums.txt)

echo "    Extracting binary..."
tar -xzf "${TMP_DIR}/wanaka-security-rpi-aarch64.tar.gz" -C "$TMP_DIR"

mkdir -p "$(dirname "$TARGET_BIN")"
install -m 0755 "${TMP_DIR}/wanaka-security" "${TARGET_BIN}.new"
mv -f "${TARGET_BIN}.new" "$TARGET_BIN"
echo "    Prebuilt binary installed at ${TARGET_BIN}"
