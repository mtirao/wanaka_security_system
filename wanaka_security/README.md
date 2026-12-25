# wanaka_security

Haskell **IHP** backend for the **Wanaka Security** home automation and alarm system. Deployed on a **Raspberry Pi (ARM64)**, it exposes a JWT-authenticated JSON API (`/api/wanaka/*`), persists state in **PostgreSQL**, and subscribes to a **Mosquitto MQTT** broker to ingest events from **ESP32-C6** sensors.

## Features

- **Alarm State & Activity Tracking** — Arm (`ARMED`, `STAY`, `AWAY`, `CUSTOM`) or disarm (`DISARMED`) the security system and inspect alarm state history.
- **ESP32-C6 Sensor Integration via Mosquitto MQTT** — Background `net-mqtt` client subscribes to `alert`, `fail`, `info`, and `warn` topics, persists messages to PostgreSQL, and triggers alert handling when the system is armed.
- **Zone & Sensor Topology** — Manage physical zones (`ENABLED`/`DISABLED`), sensors (`DOOR`, `WINDOW`, `MOTION`, `SMOKE` with `ACTIVE`/`INACTIVE`/`TRIGGERED`/`MALFUNCTIONING` status), and zone-to-sensor relations.
- **Multi-Tenant Auth & Profiles** — Tenant registration, Basic-auth login issuing HS256 JWT tokens, and per-user profile management.

## Tech Stack

- **Framework:** Haskell IHP (Nix Flake + `devenv`)
- **Database:** PostgreSQL (`Application/Schema.sql`, UUID primary keys, PostgreSQL `ENUM` types)
- **MQTT Client:** `net-mqtt` connecting to Eclipse Mosquitto
- **Authentication:** `jose-jwt` (HS256 Bearer JWT) + salted password hashing
- **Target Hardware:** Raspberry Pi 4/5 (64-bit Linux `aarch64-linux`) + ESP32-C6 sensor nodes

## Environment Variables

| Variable | Default | Description |
|---|---|---|
| `DATABASE_URL` | Managed by IHP/`devenv` | PostgreSQL connection string |
| `PORT` | `8000` (or `3000` if configured) | HTTP server listen port |
| `WANAKA_JWT_SECRET` | Dev-only default (override in prod!) | HMAC-SHA256 signing secret for JWT tokens |
| `MQTT_BROKER_URI` | `mqtt://localhost:1883` | Mosquitto MQTT broker URI |

## Local Development

### Prerequisites

1. **Nix** with flakes enabled (e.g., Determinate Nix).
2. **Mosquitto** running locally on port `1883` (optional if only testing HTTP API; the MQTT subscriber will retry on disconnect):
   ```bash
   # macOS (Homebrew)
   brew install mosquitto
   brew services start mosquitto

   # Raspberry Pi OS / Debian
   sudo apt install mosquitto mosquitto-clients
   sudo systemctl enable --now mosquitto
   ```

### Running the IHP Backend

```bash
cd wanaka_security

# Enter the Nix development shell
nix develop --impure

# Start PostgreSQL + IHP dev server
devenv up
```

### Testing MQTT Ingestion Locally

Publish a test alert from an emulated ESP32-C6 sensor:

```bash
mosquitto_pub -h localhost -p 1883 -t alert -m "Front door opened"
mosquitto_pub -h localhost -p 1883 -t info  -m "ESP32-C6 Living Room online"
```

## REST API Reference

All routes are mounted under `/api/wanaka`. Protected endpoints require `Authorization: Bearer <jwt>`.

### Authentication & Tenants

| Method | Path | Auth | Description |
|---|---|---|---|
| `POST` | `/api/wanaka/accounts/tenant` | Public (bootstrap/admin) | Create a tenant (`{"user", "password"}`) |
| `POST` | `/api/wanaka/accounts/login` | HTTP Basic (`user:pass`) | Authenticate and receive JWT (`accesstoken`, `tokentype`, `refreshtoken`) |

### Profiles

| Method | Path | Auth | Description |
|---|---|---|---|
| `GET` | `/api/wanaka/profile` | Bearer JWT | Get authenticated user's profile |
| `POST` | `/api/wanaka/profile` | Bearer JWT | Create authenticated user's profile |
| `PUT` | `/api/wanaka/profile` | Bearer JWT | Update authenticated user's profile |

### Activities (System Arm/Disarm State)

| Method | Path | Auth | Description |
|---|---|---|---|
| `GET` | `/api/wanaka/activity` | Bearer JWT | List activities ordered by date descending |
| `GET` | `/api/wanaka/activity/:id` | Bearer JWT | Get activity by UUID |
| `POST` | `/api/wanaka/activity` | Bearer JWT | Set active alarm state (`ARMED`, `STAY`, `AWAY`, `CUSTOM`, `DISARMED`) |
| `DELETE` | `/api/wanaka/activity/:id` | Bearer JWT | Delete activity by UUID |

### Messages (Sensor & System Events)

| Method | Path | Auth | Description |
|---|---|---|---|
| `GET` | `/api/wanaka/message` | Bearer JWT | List all messages |
| `GET` | `/api/wanaka/message/:id` | Bearer JWT | Get message by UUID |
| `POST` | `/api/wanaka/message` | Bearer JWT | Record a message (`INFO`, `ERROR`, `WARN`, `ALERT`) |

### Zones, Sensors & Relations

| Method | Path | Auth | Description |
|---|---|---|---|
| `GET` | `/api/wanaka/zone` | Bearer JWT | List all zones |
| `POST` | `/api/wanaka/zone` | Bearer JWT | Create a zone (`name`, `state`: `ENABLED`/`DISABLED`) |
| `GET` | `/api/wanaka/sensor` | Bearer JWT | List all sensors |
| `GET` | `/api/wanaka/sensor/zone/:zoneId` | Bearer JWT | List sensors assigned to a zone |
| `POST` | `/api/wanaka/sensor` | Bearer JWT | Register a sensor (`type`, `location`, `status`) |
| `GET` | `/api/wanaka/relation` | Bearer JWT | List zone-sensor mappings |
| `POST` | `/api/wanaka/relation` | Bearer JWT | Link a `zone` UUID and `sensor` UUID |

## MQTT Contract (ESP32-C6 <-> Backend)

The backend subscribes to the following Mosquitto topics:

| Topic | Mapped `MessageType` | Behavior when System is Armed |
|---|---|---|
| `alert` | `ALERT` | Stored in `messages`; triggers alarm alert logic if system is armed |
| `fail` | `FAIL` (`ERROR` in JSON) | Stored in `messages` |
| `warn` | `WARN` | Stored in `messages` |
| `info` | `INFO` | Stored in `messages` |

## Raspberry Pi Deployment Notes

- **Recommended Hardware:** Raspberry Pi 4 or 5 running 64-bit Raspberry Pi OS / NixOS (`aarch64-linux`, 4 GB+ RAM).
- **Avoid Compiling GHC on the Pi:** Build the production IHP binary off-device using Nix cross-compilation or an `aarch64-linux` CI/remote builder (`nix build`), then deploy the resulting binary/closure alongside `postgresql` and `mosquitto`.
- **Services on the Pi:** Run `postgresql`, `mosquitto`, and `wanaka-security` as managed `systemd` services. Bind Mosquitto to LAN with authentication/TLS before exposing outside a trusted home network.
- **Legacy Reference:** Sample `.http` request files are preserved under `requests/` (migrated from `src/services/request/`).
