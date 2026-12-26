#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# Wanaka Security — Raspberry Pi OS (64-bit) Automated Installer
#
# Installs PostgreSQL, Mosquitto MQTT (LAN :1883), Determinate Nix (with IHP
# Cachix caches), initializes the PostgreSQL database, builds the IHP server,
# generates /etc/wanaka-security/wanaka.env, and enables wanaka-security.service.
#
# Usage (on the Raspberry Pi):
#   sudo bash deploy/raspberrypi/install.sh
#
# Optional overrides:
#   WANAKA_REPO_URL=https://github.com/mtirao/wanaka_security_system.git
#   WANAKA_BRANCH=main
#   WANAKA_NIX_TARGET=unoptimized-prod-server   # or optimized-prod-server
#   WANAKA_PORT=8000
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
SERVER_LINK="${INSTALL_ROOT}/current-server"
ENV_DIR="/etc/wanaka-security"
ENV_FILE="${ENV_DIR}/wanaka.env"
SERVICE_DEST="/etc/systemd/system/wanaka-security.service"

REPO_URL="${WANAKA_REPO_URL:-https://github.com/mtirao/wanaka_security_system.git}"
BRANCH="${WANAKA_BRANCH:-main}"
NIX_TARGET="${WANAKA_NIX_TARGET:-unoptimized-prod-server}"
APP_PORT="${WANAKA_PORT:-8000}"
CALLING_USER="${SUDO_USER:-root}"

echo "==> [1/7] Installing system packages (PostgreSQL, Mosquitto, Avahi, Git, Curl)..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y \
    postgresql \
    postgresql-contrib \
    mosquitto \
    mosquitto-clients \
    avahi-daemon \
    git \
    curl \
    openssl \
    ca-certificates

systemctl enable --now postgresql mosquitto avahi-daemon

# Warn if total RAM + swap is tight for GHC linking on Pi 4
TOTAL_MEM_MB="$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)"
TOTAL_SWAP_MB="$(awk '/SwapTotal/ {print int($2/1024)}' /proc/meminfo)"
if [ $((TOTAL_MEM_MB + TOTAL_SWAP_MB)) -lt 3500 ]; then
    echo "Warning: Detected ${TOTAL_MEM_MB} MB RAM + ${TOTAL_SWAP_MB} MB swap."
    echo "         If Nix/GHC runs out of memory during build, add a 2-4 GB swapfile first or build off-device."
fi

echo "==> [2/7] Creating '${APP_USER}' system user & directories..."
if ! id -u "$APP_USER" >/dev/null 2>&1; then
    useradd --system --home-dir "$INSTALL_ROOT" --create-home --shell /usr/sbin/nologin "$APP_USER"
fi
mkdir -p "$INSTALL_ROOT" "$ENV_DIR"
chown -R "${APP_USER}:${APP_USER}" "$INSTALL_ROOT"

echo "==> [3/7] Fetching Wanaka Security repository (${BRANCH})..."
if [ -d "${REPO_DIR}/.git" ]; then
    sudo -u "$APP_USER" git -C "$REPO_DIR" fetch origin "$BRANCH"
    sudo -u "$APP_USER" git -C "$REPO_DIR" checkout "$BRANCH"
    sudo -u "$APP_USER" git -C "$REPO_DIR" pull --ff-only origin "$BRANCH"
else
    rm -rf "$REPO_DIR"
    sudo -u "$APP_USER" git clone --branch "$BRANCH" "$REPO_URL" "$REPO_DIR"
fi

echo "==> [4/7] Configuring Mosquitto MQTT broker on LAN (port 1883)..."
if [ ! -f /etc/mosquitto/conf.d/wanaka.conf ]; then
    cp "${REPO_DIR}/deploy/raspberrypi/mosquitto-wanaka.conf" /etc/mosquitto/conf.d/wanaka.conf
    systemctl restart mosquitto
    echo "    Installed /etc/mosquitto/conf.d/wanaka.conf"
else
    echo "    Keeping existing /etc/mosquitto/conf.d/wanaka.conf"
fi

echo "==> [5/7] Setting up PostgreSQL database and secrets (${ENV_FILE})..."
if [ ! -f "$ENV_FILE" ]; then
    DB_PASS="$(openssl rand -hex 24)"
    JWT_SECRET="$(openssl rand -hex 32)"
    SESSION_SECRET="$(openssl rand -base64 48 | tr -d '\n')"
    ADMIN_PASS="$(openssl rand -base64 16 | tr -dc 'A-Za-z0-9' | head -c 16)"
    HOST_SHORT="$(hostname -s)"

    cat > "$ENV_FILE" <<EOF
PORT=${APP_PORT}
IHP_BASEURL=http://${HOST_SHORT}.local:${APP_PORT}
IHP_ENV=Development
DATABASE_URL=postgresql://${APP_USER}:${DB_PASS}@127.0.0.1:5432/wanaka_security
MQTT_BROKER_URI=mqtt://localhost:1883
WANAKA_JWT_SECRET=${JWT_SECRET}
IHP_SESSION_SECRET=${SESSION_SECRET}
WANAKA_ADMIN_USER=admin
WANAKA_ADMIN_PASSWORD=${ADMIN_PASS}
WANAKA_ARM_TIMEOUT_SECONDS=600
EOF
    chown root:"$APP_USER" "$ENV_FILE"
    chmod 640 "$ENV_FILE"
    echo "    Generated ${ENV_FILE}"
    GENERATED_ADMIN_PASS="$ADMIN_PASS"
else
    echo "    Keeping existing ${ENV_FILE}"
    GENERATED_ADMIN_PASS=""
fi

# Read DB password from existing or newly generated ENV_FILE
# shellcheck disable=SC1090
source "$ENV_FILE"
DB_NAME="wanaka_security"
DB_PASS_FROM_URL="$(echo "$DATABASE_URL" | sed -E 's|^postgresql://[^:]+:([^@]+)@.*|\1|')"

if ! sudo -u postgres psql -tAc "SELECT 1 FROM pg_roles WHERE rolname='${APP_USER}'" | grep -q 1; then
    sudo -u postgres psql -v ON_ERROR_STOP=1 -c "CREATE ROLE ${APP_USER} WITH LOGIN PASSWORD '${DB_PASS_FROM_URL}';"
else
    sudo -u postgres psql -v ON_ERROR_STOP=1 -c "ALTER ROLE ${APP_USER} WITH PASSWORD '${DB_PASS_FROM_URL}';"
fi

if ! sudo -u postgres psql -lqt | cut -d '|' -f 1 | grep -qw "$DB_NAME"; then
    sudo -u postgres createdb -O "$APP_USER" "$DB_NAME"
fi

sudo -u postgres psql -d "$DB_NAME" -v ON_ERROR_STOP=1 -c 'CREATE EXTENSION IF NOT EXISTS "uuid-ossp";'
sudo -u postgres psql -d "$DB_NAME" -v ON_ERROR_STOP=1 -c "CREATE TABLE IF NOT EXISTS wanaka_applied_migrations (filename TEXT PRIMARY KEY, applied_at TIMESTAMPTZ DEFAULT NOW() NOT NULL);"
sudo -u postgres psql -d "$DB_NAME" -v ON_ERROR_STOP=1 -c "ALTER TABLE wanaka_applied_migrations OWNER TO ${APP_USER};"

EXISTING_ZONES="$(psql "$DATABASE_URL" -tA -c "SELECT coalesce(to_regclass('public.zones')::text, '');")"
if [ -z "$EXISTING_ZONES" ]; then
    echo "    Applying initial Application/Schema.sql..."
    psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f "${REPO_DIR}/wanaka_security/Application/Schema.sql"
    # Mark existing migration files as already represented by Schema.sql
    for mig in "${REPO_DIR}"/wanaka_security/Application/Migration/*.sql; do
        [ -f "$mig" ] || continue
        base="$(basename "$mig")"
        psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -c "INSERT INTO wanaka_applied_migrations (filename) VALUES ('${base}') ON CONFLICT DO NOTHING;"
    done
else
    echo "    Database already initialized; applying any pending SQL migrations..."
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
fi

echo "==> [6/7] Installing Determinate Nix (if needed) and building Wanaka Security..."
if [ ! -x /nix/var/nix/profiles/default/bin/nix ] && ! command -v nix >/dev/null 2>&1; then
    curl --proto '=https' --tlsv1.2 -sSf -L https://install.determinate.systems/nix | sh -s -- install --no-confirm
fi

NIX_BIN="$(command -v nix || echo /nix/var/nix/profiles/default/bin/nix)"

# Ensure trusted-users includes root and calling user so IHP Cachix binary caches are used
mkdir -p /etc/nix
if [ ! -f /etc/nix/nix.custom.conf ] || ! grep -q "digitallyinduced.cachix.org" /etc/nix/nix.custom.conf; then
    cat >> /etc/nix/nix.custom.conf <<EOF

# Wanaka Security / IHP binary caches (avoid compiling GHC & IHP on Raspberry Pi)
trusted-users = root ${CALLING_USER} ${APP_USER}
extra-substituters = https://devenv.cachix.org https://cachix.cachix.org https://digitallyinduced.cachix.org https://cache.digitallyinduced.com/public
extra-trusted-public-keys = devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr6cv/Hm9XgU50cw= cachix.cachix.org-1:eWNHQldwUO7G2VkjpnjDbWwy4KQ/HNxht7H4SSoMckM= digitallyinduced.cachix.org-1:y+wQvrnxQ+PdEsCt91rmvv39qRCYzEgGQaldK26hCKE= public:kR6JCoqAIMaO4s+EdDGh+jsHEHnoLq4ZLJPMCo0hcIQ=
EOF
    systemctl restart nix-daemon || true
fi

if [ "${WANAKA_BUILD_LOCAL:-0}" != "1" ] && [ "$ARCH" = "aarch64" ]; then
    if bash "${REPO_DIR}/deploy/raspberrypi/fetch-prebuilt.sh" "$SERVER_LINK"; then
        echo "    Installed prebuilt aarch64-linux binary from GitHub Releases (skipped local GHC compile)."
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

echo "==> [7/7] Installing and starting wanaka-security.service..."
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
echo " Wanaka Security is installed and running on your Raspberry Pi!"
echo "============================================================================="
echo "  Web UI (LAN):   http://${PI_IP}:${APP_PORT}  (or http://${HOST_SHORT}.local:${APP_PORT})"
echo "  MQTT Broker:    mqtt://${PI_IP}:1883         (or mqtt://${HOST_SHORT}.local:1883)"
echo "  Env config:     ${ENV_FILE}"
echo "  Live logs:      sudo journalctl -u wanaka-security -f"
if [ -n "$GENERATED_ADMIN_PASS" ]; then
    echo ""
    echo "  Initial Admin Login (saved in ${ENV_FILE}):"
    echo "    Username:     admin"
    echo "    Password:     ${GENERATED_ADMIN_PASS}"
    echo "  (Please sign in and change/manage users at /users.)"
fi
echo "============================================================================="
