# Raspberry Pi Deployment Guide (Raspberry Pi OS 64-bit)

This guide sets up **Wanaka Security** on a **Raspberry Pi 4 or 5** running **Raspberry Pi OS 64-bit (`aarch64`)** for home LAN access (`http://<pi-ip>:8000` or `http://<hostname>.local:8000`) with native **PostgreSQL**, **Mosquitto MQTT** (`:1883`), **Determinate Nix**, and **systemd**.

---

## Prerequisites

- **Raspberry Pi 4 or 5** (4 GB+ RAM recommended; if using 2 GB RAM, enable a 2–4 GB swapfile before the first build)
- **Raspberry Pi OS Lite (64-bit)** or **Desktop (64-bit)** (verify `uname -m` prints `aarch64`)
- SSH access to the Pi (`ssh pi@<pi-ip>` or `ssh pi@wanaka.local`)
- Internet access on the Pi during installation (to download apt packages and prebuilt IHP/GHC binaries from Cachix)

---

## 1. First-Time Installation (on the Raspberry Pi)

SSH into your Raspberry Pi and run:

```bash
git clone https://github.com/mtirao/wanaka_security_system.git /tmp/wanaka-bootstrap
sudo bash /tmp/wanaka-bootstrap/deploy/raspberrypi/install.sh
rm -rf /tmp/wanaka-bootstrap
```

### What `install.sh` does automatically
1. Installs **PostgreSQL**, **Mosquitto** (`mosquitto-clients`), **Avahi** (`.local` mDNS), `git`, `curl`, and `openssl`.
2. Creates a dedicated non-root system user `wanaka` and clones the repo to `/opt/wanaka-security/repo`.
3. Configures Mosquitto (`/etc/mosquitto/conf.d/wanaka.conf`) to listen on LAN port `1883` so ESP32-C6 devices on your Wi-Fi can connect.
4. Generates `/etc/wanaka-security/wanaka.env` (`chmod 640`) with freshly randomized:
   - PostgreSQL password
   - `WANAKA_JWT_SECRET`
   - `IHP_SESSION_SECRET`
   - Initial `WANAKA_ADMIN_PASSWORD` (printed at the end of installation!)
5. Initializes the `wanaka_security` PostgreSQL database (`uuid-ossp`, `Application/Schema.sql`, and migration tracking table `wanaka_applied_migrations`).
6. Installs **Determinate Nix** (if missing) and configures `/etc/nix/nix.custom.conf`.
7. Downloads the **prebuilt `aarch64-linux` runtime closure** from the rolling `rpi-latest` GitHub Release (compiled automatically on GitHub Actions `ubuntu-24.04-arm` in [`.github/workflows/build-rpi.yml`](../../.github/workflows/build-rpi.yml)), verifies its SHA-256 checksum, and imports it into `/nix/store` in **~15–30 seconds** with **zero GHC compilation on the Pi** (pass `WANAKA_BUILD_LOCAL=1` to force building locally on the Pi instead).
8. Installs and starts `wanaka-security.service` via `systemd` (auto-starts on reboot).

---

## 2. Verify Services & Sign In

On the Pi, verify all three services are running:

```bash
sudo systemctl status postgresql mosquitto wanaka-security --no-pager
```

Tail live backend + MQTT logs:

```bash
sudo journalctl -u wanaka-security -f
```

From any phone/laptop on your home Wi-Fi, open:
- `http://<pi-ip>:8000` (or `http://<hostname>.local:8000`)

Sign in with the initial `admin` credentials printed at the end of `install.sh` (also stored in `/etc/wanaka-security/wanaka.env`), then:
1. Go to **Users & Access (`/users`)** to create Operator/Viewer accounts or reset your Admin password.
2. Go to **Zones & Sensors (`/zones`)** to create zones and click **Auto Configuration** to pair your ESP32-C6 sensors.

---

## 3. Connect Your ESP32-C6 Sensors

Point your ESP32-C6 MQTT client to your Raspberry Pi's LAN IP (set a DHCP reservation in your router so the Pi's IP never changes):

- **Broker Host:** `<pi-ip>` (e.g., `192.168.1.50`) or `<hostname>.local`
- **Port:** `1883`
- **Topics:**
  - Subscribe to `info` (receives `discover`, `arm`, `disarm`, and Siren `fire`/`silence`)
  - Publish to `info` (`register` with echoed `requestId`; `ack` with echoed `requestId`)
  - Publish to `alert`, `warn`, `fail` (`{"id":"<sensor-uuid>","message":"..."}`)

Test MQTT from another machine on your LAN:
```bash
mosquitto_pub -h <pi-ip> -p 1883 -t warn -m '{"id":"550e8400-e29b-41d4-a716-446655440000","message":"Pi LAN test warning"}'
```
Within 3 seconds, the yellow warning notice should appear live on the Dashboard!

---

## 4. Deploying Future Updates

### Option A — Fast Prebuilt Update (Default, ~15–30 seconds on Pi)
After pushing new commits to `main`, wait for the **Build Raspberry Pi (`aarch64-linux`) Release** GitHub Actions workflow to finish publishing `rpi-latest`, then run:
```bash
# Run on your Mac:
./deploy/raspberrypi/deploy-from-mac.sh pi@wanaka.local
```
*(Or directly on the Pi: `sudo bash /opt/wanaka-security/repo/deploy/raspberrypi/update.sh`.)*

The Pi pulls the repo, applies any new SQL migrations in `Application/Migration/*.sql`, downloads and imports the prebuilt `aarch64-linux` closure with zero compilation, and restarts `wanaka-security.service`. Pass `WANAKA_BUILD_LOCAL=1` if you ever want the Pi to compile locally instead.

### Option B — Zero-Compile Push Deploy from Mac (`--nix-copy`)
If you have an `aarch64-linux` Nix builder enabled on your Apple Silicon Mac (e.g., Determinate Nix Linux Builder or OrbStack):
```bash
./deploy/raspberrypi/deploy-from-mac.sh pi@wanaka.local --nix-copy
```
This builds `packages.aarch64-linux.unoptimized-prod-server` on your Mac, copies the closure over SSH to the Pi via `nix copy`, runs any pending migrations, switches `/opt/wanaka-security/current-server`, and restarts systemd with zero compilation on the Pi.

---

## 5. Optional: Touchscreen / Wall Display Kiosk Mode (Firefox)

To automatically open Wanaka Security fullscreen in **Firefox Kiosk Mode** after every reboot (with Desktop Autologin, no screen blanking, crash-recovery disabled, and optional hidden mouse cursor for touchscreens):

```bash
# With hidden mouse cursor (Wayland + X11):
sudo bash /opt/wanaka-security/repo/deploy/raspberrypi/setup-kiosk.sh --hide-cursor

# Or keep the mouse cursor visible:
sudo bash /opt/wanaka-security/repo/deploy/raspberrypi/setup-kiosk.sh

# Disable kiosk autostart later:
sudo bash /opt/wanaka-security/repo/deploy/raspberrypi/setup-kiosk.sh --disable
```

Press `Alt+F4` (or `Ctrl+Q`) to exit kiosk mode, or run `pkill firefox` over SSH.

---

## 6. Recommended Production Hardening (Home LAN)

1. **Static IP for the Pi:** Assign a DHCP reservation for the Raspberry Pi in your home router so ESP32-C6 sensors always reach the same IP.
2. **Mosquitto Username/Password:** Follow the commented steps in `/etc/mosquitto/conf.d/wanaka.conf` to disable anonymous MQTT access and create credentials for your ESP32-C6 devices + `wanaka`.
3. **Firewall (`ufw`):** Restrict inbound traffic to your local LAN subnet:
   ```bash
   sudo apt install -y ufw
   sudo ufw allow from 192.168.0.0/16 to any port 22 proto tcp
   sudo ufw allow from 192.168.0.0/16 to any port 8000 proto tcp
   sudo ufw allow from 192.168.0.0/16 to any port 1883 proto tcp
   sudo ufw enable
   ```
4. **PostgreSQL Backups:** Back up your zones, sensors, and users anytime:
   ```bash
   sudo -u postgres pg_dump wanaka_security > ~/wanaka_backup_$(date +%F).sql
   ```
