#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# Wanaka Security — Raspberry Pi Firefox Kiosk Setup
#
# Configures Firefox (or firefox-esr) to auto-launch in fullscreen kiosk mode
# pointing to Wanaka Security after every reboot, waiting until the backend
# responds before opening the browser.
#
# Usage:
#   sudo bash deploy/raspberrypi/setup-kiosk.sh
#   sudo bash deploy/raspberrypi/setup-kiosk.sh --hide-cursor
#   sudo bash deploy/raspberrypi/setup-kiosk.sh --url http://localhost:8000 --hide-cursor
#   sudo bash deploy/raspberrypi/setup-kiosk.sh --disable
#
# Options:
#   --url <URL>       Dashboard URL to open (default: http://localhost:8000)
#   --user <USER>     Desktop user account (default: $SUDO_USER)
#   --hide-cursor     Hide the mouse cursor in kiosk mode (Wayland + X11)
#   --disable         Remove the kiosk autostart entry and launcher
#   -h, --help        Show this help message
# =============================================================================

if [ "$(id -u)" -ne 0 ]; then
    echo "Please run with sudo: sudo bash $0 $*" >&2
    exit 1
fi

KIOSK_URL="http://localhost:8000"
DESKTOP_USER="${SUDO_USER:-}"
HIDE_CURSOR=0
DISABLE_KIOSK=0

while [ $# -gt 0 ]; do
    case "$1" in
        --url)
            KIOSK_URL="${2:-}"
            shift 2
            ;;
        --user)
            DESKTOP_USER="${2:-}"
            shift 2
            ;;
        --hide-cursor)
            HIDE_CURSOR=1
            shift
            ;;
        --disable|--uninstall)
            DISABLE_KIOSK=1
            shift
            ;;
        -h|--help)
            sed -n '4,24p' "$0"
            exit 0
            ;;
        *)
            echo "Unknown option: $1 (use --help for usage)" >&2
            exit 1
            ;;
    esac
done

if [ -z "$DESKTOP_USER" ] || [ "$DESKTOP_USER" = "root" ]; then
    echo "Error: Specify the Raspberry Pi desktop user with --user <username> (e.g. --user pi)." >&2
    exit 1
fi

DESKTOP_HOME="$(getent passwd "$DESKTOP_USER" | cut -d: -f6)"
if [ -z "$DESKTOP_HOME" ] || [ ! -d "$DESKTOP_HOME" ]; then
    echo "Error: Home directory for user '${DESKTOP_USER}' not found." >&2
    exit 1
fi

AUTOSTART_DIR="${DESKTOP_HOME}/.config/autostart"
DESKTOP_FILE="${AUTOSTART_DIR}/wanaka-kiosk.desktop"
LAUNCHER="/usr/local/bin/wanaka-kiosk.sh"
PROFILE_DIR="${DESKTOP_HOME}/.config/wanaka-kiosk-firefox"

if [ "$DISABLE_KIOSK" -eq 1 ]; then
    echo "==> Disabling Wanaka Security Firefox Kiosk for '${DESKTOP_USER}'..."
    rm -f "$DESKTOP_FILE" "$LAUNCHER"
    echo "Removed ${DESKTOP_FILE} and ${LAUNCHER}."
    echo "Note: Firefox profile preserved at ${PROFILE_DIR} (delete manually if desired)."
    exit 0
fi

# Detect Firefox binary (install firefox if neither firefox nor firefox-esr is present)
FIREFOX_BIN=""
if command -v firefox >/dev/null 2>&1; then
    FIREFOX_BIN="$(command -v firefox)"
elif command -v firefox-esr >/dev/null 2>&1; then
    FIREFOX_BIN="$(command -v firefox-esr)"
else
    echo "==> Firefox not found; installing firefox via apt..."
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -y
    apt-get install -y firefox || apt-get install -y firefox-esr
    FIREFOX_BIN="$(command -v firefox || command -v firefox-esr || true)"
fi

if [ -z "$FIREFOX_BIN" ]; then
    echo "Error: Could not find or install firefox / firefox-esr." >&2
    exit 1
fi

echo "==> Configuring dedicated Firefox kiosk profile at ${PROFILE_DIR}..."
mkdir -p "${PROFILE_DIR}/chrome"

# Prevent "Restore Session" prompt after power outage + enable custom cursor CSS
cat > "${PROFILE_DIR}/user.js" <<'EOF'
user_pref("browser.sessionstore.resume_from_crash", false);
user_pref("browser.tabs.warnOnClose", false);
user_pref("browser.shell.checkDefaultBrowser", false);
user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);
user_pref("browser.startup.homepage_override.mstone", "ignore");
EOF

if [ "$HIDE_CURSOR" -eq 1 ]; then
    echo "==> Enabling mouse cursor hiding (Wayland + X11)..."
    # Works universally on Wayland (labwc / wayfire) AND X11 inside Firefox
    cat > "${PROFILE_DIR}/chrome/userContent.css" <<'EOF'
* { cursor: none !important; }
EOF
    cat > "${PROFILE_DIR}/chrome/userChrome.css" <<'EOF'
* { cursor: none !important; }
EOF
    # Also install unclutter for X11 sessions (hides cursor on the desktop before Firefox opens)
    if ! command -v unclutter >/dev/null 2>&1; then
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -y
        apt-get install -y unclutter || true
    fi
else
    rm -f "${PROFILE_DIR}/chrome/userContent.css" "${PROFILE_DIR}/chrome/userChrome.css"
fi

chown -R "${DESKTOP_USER}:${DESKTOP_USER}" "$PROFILE_DIR"

echo "==> Installing launcher script at ${LAUNCHER}..."
cat > "$LAUNCHER" <<EOF
#!/usr/bin/env bash
set -euo pipefail

URL="\${1:-${KIOSK_URL}}"
PROFILE_DIR="${PROFILE_DIR}"
HIDE_CURSOR="${HIDE_CURSOR}"

# Hide X11 desktop cursor when running under X11 (Wayland cursor hiding is handled via Firefox CSS)
if [ "\$HIDE_CURSOR" = "1" ] && [ -z "\${WAYLAND_DISPLAY:-}" ] && command -v unclutter >/dev/null 2>&1; then
    unclutter -idle 0.5 -root >/dev/null 2>&1 &
fi

# Wait up to 90s for Wanaka Security to become reachable after reboot
for _ in \$(seq 1 90); do
    if curl -sSf -o /dev/null "\${URL}/login" 2>/dev/null; then
        break
    fi
    sleep 1
done

exec "${FIREFOX_BIN}" --kiosk --no-remote --profile "\$PROFILE_DIR" "\$URL"
EOF
chmod +x "$LAUNCHER"

echo "==> Installing XDG desktop autostart entry at ${DESKTOP_FILE}..."
mkdir -p "$AUTOSTART_DIR"
cat > "$DESKTOP_FILE" <<EOF
[Desktop Entry]
Type=Application
Name=Wanaka Security Kiosk
Comment=Launch Wanaka Security Dashboard in Firefox Kiosk Mode
Exec=${LAUNCHER} ${KIOSK_URL}
X-GNOME-Autostart-enabled=true
EOF
chown -R "${DESKTOP_USER}:${DESKTOP_USER}" "$AUTOSTART_DIR"

# Enable Desktop Autologin & disable screen blanking non-interactively if raspi-config is available
if command -v raspi-config >/dev/null 2>&1; then
    echo "==> Enabling Desktop Autologin and disabling screen blanking via raspi-config..."
    raspi-config nonint do_boot_behaviour B4 || true
    raspi-config nonint do_blanking 1 || true
fi

echo ""
echo "============================================================================="
echo " Wanaka Security Firefox Kiosk Mode configured!"
echo "============================================================================="
echo "  User:          ${DESKTOP_USER}"
echo "  Browser:       ${FIREFOX_BIN}"
echo "  URL:           ${KIOSK_URL}"
echo "  Hide cursor:   $([ "$HIDE_CURSOR" -eq 1 ] && echo "enabled (Wayland + X11)" || echo "disabled")"
echo "  Autostart:     ${DESKTOP_FILE}"
echo ""
echo "  Reboot to test: sudo reboot"
echo "  Exit kiosk:     Alt+F4 (or Ctrl+Q), or 'pkill firefox' over SSH"
echo "  Disable kiosk:  sudo bash $0 --user ${DESKTOP_USER} --disable"
echo "============================================================================="
