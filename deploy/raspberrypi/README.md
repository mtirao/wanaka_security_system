# Raspberry Pi Zero 2 W Deployment Guide

Deploy the **Wanaka Security** headless Rust + SQLite backend and **Mosquitto MQTT** broker on a **Raspberry Pi Zero 2 W** (512 MB RAM, 64-bit Raspberry Pi OS Lite `aarch64`).

Because the UI now runs natively on separate **Apple (iOS/iPadOS/macOS)** and **Android** devices, the Pi Zero 2 W runs headless with **no PostgreSQL**, **no Nix**, and **no desktop/browser** — typically using **< 35 MB RAM total** for Mosquitto + `wanaka-security`.

## Prerequisites

- Raspberry Pi Zero 2 W (or Pi 3/4/5) flashed with **Raspberry Pi OS Lite (64-bit)** via Raspberry Pi Imager (enable SSH + Wi-Fi during imaging, set hostname e.g. `wanaka`).
- SSH access to the Pi (`ssh pi@wanaka.local`).

## 1. One-Command Automated Install (On the Pi)

```bash
git clone https://github.com/mtirao/wanaka_security_system.git
cd wanaka_security_system
sudo bash deploy/raspberrypi/install.sh
```

What `install.sh` does:
1. Installs `mosquitto`, `mosquitto-clients`, `avahi-daemon`, `git`, `curl`, `openssl`.
2. Creates the unprivileged `wanaka` system user and `/var/lib/wanaka-security` (SQLite WAL data directory).
3. Installs `/etc/mosquitto/conf.d/wanaka.conf` listening on LAN port `1883`.
4. Generates `/etc/wanaka-security/wanaka.env` (`chmod 640`) with random `WANAKA_JWT_SECRET` and initial `admin` password.
5. Downloads the prebuilt `aarch64-linux` Rust binary from the rolling `rpi-latest` GitHub Release (verified with SHA-256 — **zero compilation on the Pi**).
6. Installs and starts `wanaka-security.service` (`systemd`, capped at `MemoryMax=128M`, automatic restart). Embedded SQLite migrations run automatically on startup.

## 2. Fast Updates

### Option A — Update directly on the Pi (prebuilt GitHub Release)

```bash
sudo bash /opt/wanaka-security/repo/deploy/raspberrypi/update.sh
```

### Option B — Push from macOS (prebuilt or local cross-compile)

```bash
# Trigger remote prebuilt update over SSH:
./deploy/raspberrypi/deploy-from-mac.sh pi@wanaka.local

# Or cross-compile locally on macOS (requires cargo-zigbuild or cross) and scp the binary:
./deploy/raspberrypi/deploy-from-mac.sh pi@wanaka.local --cross
```

## 3. Verifying & Monitoring

```bash
# Check service status & memory footprint
systemctl status wanaka-security mosquitto

# Health check (LAN)
curl http://wanaka.local:8000/health

# Live logs
sudo journalctl -u wanaka-security -f

# Backup SQLite database safely (WAL-aware)
sqlite3 /var/lib/wanaka-security/wanaka.db ".backup /tmp/wanaka-backup.db"
```

## 4. Remote Access for Apple & Android Apps

To access your Pi Zero 2 W from outside your home Wi-Fi without opening router ports, install **Tailscale** or a **Cloudflare Tunnel** on the Pi and point the Wanaka Security Apple/Android app's **Server URL** to your Tailscale MagicDNS URL (e.g. `http://wanaka:8000`) or HTTPS reverse-proxy domain.
