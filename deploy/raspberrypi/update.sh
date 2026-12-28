#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# Wanaka Security — Fast Update Script (run on the Raspberry Pi Zero 2 W)
#
# Pulls latest deployment metadata, fetches the latest prebuilt aarch64 Rust
# binary, updates the systemd unit, and restarts wanaka-security.service.
# Embedded SQLite migrations run automatically on startup.
#
# Usage:
#   sudo bash /opt/wanaka-security/repo/deploy/raspberrypi/update.sh
# =============================================================================

if [ "$(id -u)" -ne 0 ]; then
    echo "Please run with sudo: sudo bash $0" >&2
    exit 1
fi

APP_USER="wanaka"
INSTALL_ROOT="/opt/wanaka-security"
REPO_DIR="${INSTALL_ROOT}/repo"
BIN_PATH="${INSTALL_ROOT}/bin/wanaka-security"
ENV_FILE="/etc/wanaka-security/wanaka.env"
BRANCH="${WANAKA_BRANCH:-main}"

if [ ! -f "$ENV_FILE" ]; then
    echo "Error: ${ENV_FILE} not found. Run install.sh first." >&2
    exit 1
fi

echo "==> [1/3] Pulling latest '${BRANCH}'..."
sudo -u "$APP_USER" git -C "$REPO_DIR" fetch origin "$BRANCH"
sudo -u "$APP_USER" git -C "$REPO_DIR" checkout "$BRANCH"
sudo -u "$APP_USER" git -C "$REPO_DIR" pull --ff-only origin "$BRANCH"

ARCH="$(uname -m)"
echo "==> [2/3] Updating Wanaka Security Rust binary..."
if [ "${WANAKA_BUILD_LOCAL:-0}" != "1" ] && [ "$ARCH" = "aarch64" ]; then
    bash "${REPO_DIR}/deploy/raspberrypi/fetch-prebuilt.sh" "$BIN_PATH"
else
    (cd "${REPO_DIR}/wanaka_security" && cargo build --release)
    install -m 0755 "${REPO_DIR}/wanaka_security/target/release/wanaka-security" "${BIN_PATH}.new"
    mv -f "${BIN_PATH}.new" "$BIN_PATH"
fi

echo "==> [3/3] Updating systemd unit and restarting service..."
cp "${REPO_DIR}/deploy/raspberrypi/wanaka-security.service" /etc/systemd/system/wanaka-security.service
systemctl daemon-reload
systemctl restart wanaka-security.service

sleep 2
if systemctl is-active --quiet wanaka-security.service; then
    echo "Update complete — wanaka-security.service is active."
else
    echo "Error: wanaka-security.service failed to start. Recent logs:" >&2
    journalctl -u wanaka-security -n 40 --no-pager >&2
    exit 1
fi
