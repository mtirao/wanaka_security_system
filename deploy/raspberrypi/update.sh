#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# Wanaka Security — Fast Update Script (run on the Raspberry Pi)
#
# Pulls latest code from git, applies any new SQL migrations, rebuilds the
# IHP server via Nix (reusing cached dependencies), and restarts systemd.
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
SERVER_LINK="${INSTALL_ROOT}/current-server"
ENV_FILE="/etc/wanaka-security/wanaka.env"
BRANCH="${WANAKA_BRANCH:-main}"
NIX_TARGET="${WANAKA_NIX_TARGET:-unoptimized-prod-server}"
NIX_BIN="$(command -v nix || echo /nix/var/nix/profiles/default/bin/nix)"

if [ ! -f "$ENV_FILE" ]; then
    echo "Error: ${ENV_FILE} not found. Run install.sh first." >&2
    exit 1
fi

# shellcheck disable=SC1090
source "$ENV_FILE"

echo "==> [1/4] Pulling latest '${BRANCH}'..."
sudo -u "$APP_USER" git -C "$REPO_DIR" fetch origin "$BRANCH"
sudo -u "$APP_USER" git -C "$REPO_DIR" checkout "$BRANCH"
sudo -u "$APP_USER" git -C "$REPO_DIR" pull --ff-only origin "$BRANCH"

echo "==> [2/4] Applying any pending PostgreSQL migrations..."
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -c "CREATE TABLE IF NOT EXISTS wanaka_applied_migrations (filename TEXT PRIMARY KEY, applied_at TIMESTAMPTZ DEFAULT NOW() NOT NULL);"
for mig in "${REPO_DIR}"/wanaka_security/Application/Migration/*.sql; do
    [ -f "$mig" ] || continue
    base="$(basename "$mig")"
    already="$(psql "$DATABASE_URL" -tA -c "SELECT 1 FROM wanaka_applied_migrations WHERE filename='${base}';")"
    if [ "$already" != "1" ]; then
        echo "    Applying migration: ${base}"
        psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f "$mig"
        psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -c "INSERT INTO wanaka_applied_migrations (filename) VALUES ('${base}');"
    fi
done

ARCH="$(uname -m)"
echo "==> [3/4] Installing Wanaka Security server binary..."
if [ "${WANAKA_BUILD_LOCAL:-0}" != "1" ] && [ "$ARCH" = "aarch64" ]; then
    if bash "${REPO_DIR}/deploy/raspberrypi/fetch-prebuilt.sh" "$SERVER_LINK"; then
        echo "    Updated to prebuilt aarch64-linux binary from GitHub Releases."
    else
        if [ "${WANAKA_PREBUILT_ONLY:-0}" = "1" ]; then
            echo "Error: Could not download prebuilt release and WANAKA_PREBUILT_ONLY=1 is set." >&2
            exit 1
        fi
        echo "    Prebuilt release unavailable; falling back to local Nix build (${NIX_TARGET})..."
        "$NIX_BIN" build "path:${REPO_DIR}/wanaka_security#${NIX_TARGET}" \
            --impure \
            --accept-flake-config \
            --out-link "$SERVER_LINK"
    fi
else
    echo "    Building path:${REPO_DIR}/wanaka_security#${NIX_TARGET} locally..."
    "$NIX_BIN" build "path:${REPO_DIR}/wanaka_security#${NIX_TARGET}" \
        --impure \
        --accept-flake-config \
        --out-link "$SERVER_LINK"
fi

echo "==> [4/4] Updating systemd unit and restarting service..."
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
