#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# Wanaka Security — Raspberry Pi Zero 2 W (64-bit OS Lite) Automated Installer
#
# Installs Mosquitto MQTT (LAN :1883) and Avahi (mDNS), sets up /var/lib/wanaka-security
# for SQLite WAL persistence, fetches the prebuilt aarch64 Rust binary (no Nix or
# PostgreSQL required!), generates /etc/wanaka-security/wanaka.env, and enables
# wanaka-security.service.
#
# Usage (on the Raspberry Pi):
#   sudo bash deploy/raspberrypi/install.sh
#
# Optional overrides:
#   WANAKA_REPO_URL=https://github.com/mtirao/wanaka_security_system.git
#   WANAKA_BRANCH=main
#   WANAKA_PORT=8000
#   WANAKA_BUILD_LOCAL=1   # compile locally with cargo instead of fetching prebuilt
# =============================================================================

if [ "$(id -u)" -ne 0 ]; then
    echo "Please run this installer with sudo: sudo bash $0" >&2
    exit 1
fi

ARCH="$(uname -m)"
if [ "$ARCH" != "aarch64" ] && [ "$ARCH" != "x86_64" ]; then
    echo "Error: Unsupported architecture '${ARCH}'. Raspberry Pi OS 64-bit (aarch64) is required." >&2
    exit 1
fi

APP_USER="wanaka"
INSTALL_ROOT="/opt/wanaka-security"
REPO_DIR="${INSTALL_ROOT}/repo"
BIN_PATH="${INSTALL_ROOT}/bin/wanaka-security"
DATA_DIR="/var/lib/wanaka-security"
ENV_DIR="/etc/wanaka-security"
ENV_FILE="${ENV_DIR}/wanaka.env"
SERVICE_DEST="/etc/systemd/system/wanaka-security.service"

REPO_URL="${WANAKA_REPO_URL:-https://github.com/mtirao/wanaka_security_system.git}"
BRANCH="${WANAKA_BRANCH:-main}"
APP_PORT="${WANAKA_PORT:-8000}"

echo "==> [1/6] Installing lightweight system packages (Mosquitto, Avahi, Git, Curl)..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y \
    mosquitto \
    mosquitto-clients \
    avahi-daemon \
    git \
    curl \
    openssl \
    ca-certificates

systemctl enable --now mosquitto avahi-daemon

echo "==> [2/6] Creating '${APP_USER}' system user & directories..."
if ! id -u "$APP_USER" >/dev/null 2>&1; then
    useradd --system --home-dir "$INSTALL_ROOT" --create-home --shell /usr/sbin/nologin "$APP_USER"
fi
mkdir -p "$INSTALL_ROOT/bin" "$DATA_DIR" "$ENV_DIR"
chown -R "${APP_USER}:${APP_USER}" "$INSTALL_ROOT" "$DATA_DIR"

echo "==> [3/6] Fetching Wanaka Security repository (${BRANCH})..."
if [ -d "${REPO_DIR}/.git" ]; then
    sudo -u "$APP_USER" git -C "$REPO_DIR" fetch origin "$BRANCH"
    sudo -u "$APP_USER" git -C "$REPO_DIR" checkout "$BRANCH"
    sudo -u "$APP_USER" git -C "$REPO_DIR" pull --ff-only origin "$BRANCH"
else
    rm -rf "$REPO_DIR"
    sudo -u "$APP_USER" git clone --depth 1 --branch "$BRANCH" "$REPO_URL" "$REPO_DIR"
fi

echo "==> [4/6] Configuring Mosquitto MQTT broker on LAN (port 1883)..."
if [ ! -f /etc/mosquitto/conf.d/wanaka.conf ]; then
    cp "${REPO_DIR}/deploy/raspberrypi/mosquitto-wanaka.conf" /etc/mosquitto/conf.d/wanaka.conf
    systemctl restart mosquitto
    echo "    Installed /etc/mosquitto/conf.d/wanaka.conf"
else
    echo "    Keeping existing /etc/mosquitto/conf.d/wanaka.conf"
fi

echo "==> [5/6] Generating runtime environment (${ENV_FILE}) & installing binary..."
if [ ! -f "$ENV_FILE" ]; then
    JWT_SECRET="$(openssl rand -hex 32)"
    ADMIN_PASS="$(openssl rand -base64 16 | tr -dc 'A-Za-z0-9' | head -c 16)"

    cat > "$ENV_FILE" <<EOF
BIND_ADDR=0.0.0.0
PORT=${APP_PORT}
DATABASE_URL=sqlite://${DATA_DIR}/wanaka.db?mode=rwc
MQTT_BROKER_URI=mqtt://localhost:1883
WANAKA_JWT_SECRET=${JWT_SECRET}
WANAKA_ADMIN_USER=admin
WANAKA_ADMIN_PASSWORD=${ADMIN_PASS}
WANAKA_ARM_TIMEOUT_SECONDS=600
RUST_LOG=wanaka_security=info,tower_http=info
EOF
    chown root:"$APP_USER" "$ENV_FILE"
    chmod 640 "$ENV_FILE"
    echo "    Generated ${ENV_FILE}"
    GENERATED_ADMIN_PASS="$ADMIN_PASS"
else
    echo "    Keeping existing ${ENV_FILE}"
    GENERATED_ADMIN_PASS=""
fi

if [ "${WANAKA_BUILD_LOCAL:-0}" != "1" ] && [ "$ARCH" = "aarch64" ]; then
    if bash "${REPO_DIR}/deploy/raspberrypi/fetch-prebuilt.sh" "$BIN_PATH"; then
        echo "    Installed prebuilt aarch64-linux binary from GitHub Releases."
    else
        echo "Error: Could not download prebuilt aarch64 release. Set WANAKA_BUILD_LOCAL=1 if Rust is installed locally." >&2
        exit 1
    fi
else
    echo "    Building Rust release binary locally (not recommended on 512 MB Pi Zero 2 W without swap)..."
    (cd "${REPO_DIR}/wanaka_security" && cargo build --release)
    install -m 0755 "${REPO_DIR}/wanaka_security/target/release/wanaka-security" "$BIN_PATH"
fi

echo "==> [6/6] Installing and starting wanaka-security.service..."
cp "${REPO_DIR}/deploy/raspberrypi/wanaka-security.service" "$SERVICE_DEST"
systemctl daemon-reload
systemctl enable wanaka-security.service
systemctl restart wanaka-security.service

sleep 2
systemctl --no-pager --full status wanaka-security.service || true

PI_IP="$(hostname -I | awk '{print $1}')"
HOST_SHORT="$(hostname -s)"

echo ""
echo "============================================================================="
echo " Wanaka Security (Rust + SQLite) is running on your Raspberry Pi Zero 2 W!"
echo "============================================================================="
echo "  API Endpoint:   http://${PI_IP}:${APP_PORT}  (or http://${HOST_SHORT}.local:${APP_PORT})"
echo "  Health Check:   http://${PI_IP}:${APP_PORT}/health"
echo "  MQTT Broker:    mqtt://${PI_IP}:1883         (or mqtt://${HOST_SHORT}.local:1883)"
echo "  SQLite DB:      ${DATA_DIR}/wanaka.db"
echo "  Env config:     ${ENV_FILE}"
echo "  Live logs:      sudo journalctl -u wanaka-security -f"
if [ -n "$GENERATED_ADMIN_PASS" ]; then
    echo ""
    echo "  Initial Admin Login (saved in ${ENV_FILE}):"
    echo "    Username:     admin"
    echo "    Password:     ${GENERATED_ADMIN_PASS}"
    echo "  (Connect from the Wanaka Security iOS/macOS/Android app and change password.)"
fi
echo "============================================================================="
