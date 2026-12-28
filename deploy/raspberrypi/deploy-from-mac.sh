#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# Wanaka Security — Deploy to Raspberry Pi Zero 2 W from macOS
#
# Usage:
#   ./deploy/raspberrypi/deploy-from-mac.sh pi@wanaka.local
#   ./deploy/raspberrypi/deploy-from-mac.sh pi@192.168.1.50 --cross
#
# Modes:
#   Default: SSHs into the Pi and runs update.sh (downloads prebuilt aarch64
#            binary from GitHub Releases — zero compilation on the Pi).
#   --cross: Cross-compiles aarch64-unknown-linux-gnu locally using cargo-zigbuild
#            (or cross), copies the single ~6 MB binary via scp, and restarts systemd.
# =============================================================================

if [ $# -lt 1 ]; then
    echo "Usage: $0 <user@pi-host> [--cross]" >&2
    exit 1
fi

PI_HOST="$1"
MODE="${2:-remote-update}"
TARGET="aarch64-unknown-linux-gnu"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

if [ "$MODE" = "--cross" ]; then
    echo "==> [1/3] Cross-compiling wanaka-security for ${TARGET}..."
    if command -v cargo-zigbuild >/dev/null 2>&1; then
        (cd "${REPO_ROOT}/wanaka_security" && cargo zigbuild --release --target "${TARGET}.2.36")
    elif command -v cross >/dev/null 2>&1; then
        (cd "${REPO_ROOT}/wanaka_security" && cross build --release --target "${TARGET}")
    else
        echo "Error: Install 'cargo-zigbuild' (brew install zig && cargo install cargo-zigbuild) or 'cross' for macOS->Pi cross-compilation." >&2
        exit 1
    fi

    BIN_SRC="${REPO_ROOT}/wanaka_security/target/${TARGET}/release/wanaka-security"
    echo "==> [2/3] Uploading binary ($(du -h "$BIN_SRC" | awk '{print $1}')) to ${PI_HOST}..."
    scp "$BIN_SRC" "${PI_HOST}:/tmp/wanaka-security.new"

    echo "==> [3/3] Installing binary and restarting wanaka-security.service..."
    ssh -t "$PI_HOST" "sudo bash -c '
        set -euo pipefail
        install -m 0755 /tmp/wanaka-security.new /opt/wanaka-security/bin/wanaka-security.new
        mv -f /opt/wanaka-security/bin/wanaka-security.new /opt/wanaka-security/bin/wanaka-security
        rm -f /tmp/wanaka-security.new
        systemctl restart wanaka-security.service
        systemctl is-active wanaka-security.service
    '"
    echo "Deployed to ${PI_HOST}!"
else
    echo "==> Triggering remote prebuilt update on ${PI_HOST}..."
    ssh -t "$PI_HOST" "sudo bash /opt/wanaka-security/repo/deploy/raspberrypi/update.sh"
fi
