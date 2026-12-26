#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# Wanaka Security — Deploy to Raspberry Pi from macOS
#
# Usage:
#   ./deploy/raspberrypi/deploy-from-mac.sh pi@wanaka.local
#   ./deploy/raspberrypi/deploy-from-mac.sh pi@192.168.1.50 --nix-copy
#
# Modes:
#   Default:     SSHs into the Pi and runs /opt/wanaka-security/repo/deploy/raspberrypi/update.sh
#                (Pi pulls from git and builds with IHP Cachix binary caches).
#   --nix-copy:  Builds packages.aarch64-linux.<target> off-device via a configured
#                Linux Nix builder (e.g. Determinate Nix Linux builder / OrbStack),
#                copies the Nix closure to the Pi via `nix copy`, updates the symlink,
#                runs migrations, and restarts systemd — zero compilation on the Pi!
# =============================================================================

if [ $# -lt 1 ]; then
    echo "Usage: $0 <user@pi-host> [--nix-copy]" >&2
    exit 1
fi

PI_HOST="$1"
MODE="${2:-remote-update}"
NIX_TARGET="${WANAKA_NIX_TARGET:-unoptimized-prod-server}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

if [ "$MODE" = "--nix-copy" ]; then
    NIX_BIN="$(command -v nix || echo /nix/var/nix/profiles/default/bin/nix)"
    echo "==> [1/3] Building aarch64-linux#${NIX_TARGET} off-device..."
    STORE_PATH="$("$NIX_BIN" build "path:${REPO_ROOT}/wanaka_security#packages.aarch64-linux.${NIX_TARGET}" \
        --impure \
        --accept-flake-config \
        --no-link \
        --print-out-paths)"

    echo "==> [2/3] Copying Nix closure to ${PI_HOST}..."
    "$NIX_BIN" copy --to "ssh://${PI_HOST}" "$STORE_PATH"

    echo "==> [3/3] Updating git repo (static assets + migrations), switching server link, and restarting..."
    ssh -t "$PI_HOST" "sudo bash -c '
        set -euo pipefail
        source /etc/wanaka-security/wanaka.env
        sudo -u wanaka git -C /opt/wanaka-security/repo pull --ff-only origin main
        for mig in /opt/wanaka-security/repo/wanaka_security/Application/Migration/*.sql; do
            [ -f \"\$mig\" ] || continue
            base=\$(basename \"\$mig\")
            already=\$(psql \"\$DATABASE_URL\" -tA -c \"SELECT 1 FROM wanaka_applied_migrations WHERE filename='\''\${base}'\'';\")
            if [ \"\$already\" != \"1\" ]; then
                echo \"Applying migration: \${base}\"
                psql \"\$DATABASE_URL\" -v ON_ERROR_STOP=1 -f \"\$mig\"
                psql \"\$DATABASE_URL\" -v ON_ERROR_STOP=1 -c \"INSERT INTO wanaka_applied_migrations (filename) VALUES ('\''\${base}'\'');\"
            fi
        done
        ln -sfn \"${STORE_PATH}\" /opt/wanaka-security/current-server
        cp /opt/wanaka-security/repo/deploy/raspberrypi/wanaka-security.service /etc/systemd/system/wanaka-security.service
        systemctl daemon-reload
        systemctl restart wanaka-security.service
        systemctl is-active wanaka-security.service
    '"
    echo "Deployed ${STORE_PATH} to ${PI_HOST}!"
else
    echo "==> Triggering remote update on ${PI_HOST}..."
    ssh -t "$PI_HOST" "sudo WANAKA_NIX_TARGET=${NIX_TARGET} bash /opt/wanaka-security/repo/deploy/raspberrypi/update.sh"
fi
