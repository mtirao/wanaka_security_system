#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# Wanaka Security — Fetch Prebuilt Raspberry Pi (aarch64-linux) Closure
#
# Downloads the prebuilt minimal runtime Nix binary cache from GitHub Releases
# (built on GitHub Actions ubuntu-24.04-arm), verifies SHA-256 checksums,
# imports it into /nix/store with zero compilation, and updates the GC root
# symlink at /opt/wanaka-security/current-server.
# =============================================================================

SERVER_LINK="${1:-/opt/wanaka-security/current-server}"
REPO_SLUG="${WANAKA_REPO_SLUG:-mtirao/wanaka_security_system}"
RELEASE_TAG="${WANAKA_RELEASE_TAG:-rpi-latest}"
BASE_URL="https://github.com/${REPO_SLUG}/releases/download/${RELEASE_TAG}"

NIX_BIN="$(command -v nix || echo /nix/var/nix/profiles/default/bin/nix)"
NIX_STORE_BIN="$(command -v nix-store || echo /nix/var/nix/profiles/default/bin/nix-store)"

TMP_DIR="$(mktemp -d /tmp/wanaka-rpi-fetch.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "    Checking prebuilt release '${RELEASE_TAG}' from ${REPO_SLUG}..."
curl -fsSL "${BASE_URL}/rpi-store-path.txt" -o "${TMP_DIR}/rpi-store-path.txt"
curl -fsSL "${BASE_URL}/sha256sums.txt" -o "${TMP_DIR}/sha256sums.txt"

STORE_PATH="$(tr -d '[:space:]' < "${TMP_DIR}/rpi-store-path.txt")"
if [ -z "$STORE_PATH" ] || [[ "$STORE_PATH" != /nix/store/* ]]; then
    echo "    Invalid store path in rpi-store-path.txt: '${STORE_PATH}'" >&2
    exit 1
fi

if [ -e "$STORE_PATH" ]; then
    echo "    Prebuilt store path already present locally: ${STORE_PATH}"
else
    echo "    Downloading prebuilt aarch64-linux runtime closure (no compilation needed)..."
    curl -fL --progress-bar "${BASE_URL}/wanaka-security-rpi-aarch64.tar" -o "${TMP_DIR}/wanaka-security-rpi-aarch64.tar"

    echo "    Verifying SHA-256 checksum..."
    (cd "$TMP_DIR" && sha256sum -c sha256sums.txt)

    echo "    Importing Nix runtime closure into /nix/store..."
    mkdir -p "${TMP_DIR}/cache"
    tar -xf "${TMP_DIR}/wanaka-security-rpi-aarch64.tar" -C "${TMP_DIR}/cache"
    "$NIX_BIN" copy --no-check-sigs --from "file://${TMP_DIR}/cache" "$STORE_PATH"
fi

echo "    Registering GC root symlink at ${SERVER_LINK} -> ${STORE_PATH}"
"$NIX_STORE_BIN" --add-root "$SERVER_LINK" --indirect -r "$STORE_PATH" >/dev/null
echo "    Prebuilt server ready: ${STORE_PATH}"
