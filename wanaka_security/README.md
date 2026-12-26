# wanaka_security

Haskell **IHP** backend for the **Wanaka Security** home automation and alarm system. Deployed on a **Raspberry Pi (ARM64)**, it exposes a JWT-authenticated JSON API (`/api/wanaka/*`), persists state in **PostgreSQL**, and subscribes to a **Mosquitto MQTT** broker to ingest events from **ESP32-C6** sensors.

## Features

- **Web Dashboard & RBAC** — Session-authenticated Web UI (`/`, `/zones`, `/users`, `/login`) with role-based access control (`ADMIN`, `OPERATOR`, `VIEWER`), seeded initial admin bootstrap, and dark/light theme support.
- **Alarm State & MQTT Confirmation Flow** — Arm (`STAY` preset, `AWAY` preset, or `CUSTOM` zone/sensor selection) or `DISARM` the system. Publishes commands to all involved sensors over MQTT `info`, displays a live confirmation spinner and per-sensor progress via `GET /arm/status` (up to 10 minutes), and continues finalizing with a Dashboard error banner if any sensor fails or times out.
- **ESP32-C6 Sensor Integration & Auto Configuration via Mosquitto MQTT** — Background `net-mqtt` client subscribes to `alert`, `fail`, `info`, and `warn`, triggers alert handling when armed, and supports 3-hour multi-sensor **Auto Configuration** (`discover`/`register`) with `requestId` validation.
- **Zone & Sensor Topology** — Manage physical zones (`ENABLED`/`DISABLED`, `STAY`/`AWAY` presets), sensors (`DOOR`, `WINDOW`, `MOTION`, `SMOKE`, `SIREN` with physical hardware `sensor_id` UUID, `name`, `location`, and status), and zone-to-sensor relations.
- **Multi-Tenant REST API & Profiles** — Backward-compatible `/api/wanaka/*` JSON API with Basic-auth login issuing HS256 JWT tokens and per-user profile management.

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
| `WANAKA_ADMIN_USER` | `admin` | Initial seeded Administrator username (Web UI) |
| `WANAKA_ADMIN_PASSWORD` | `admin123` (change in `/users`!) | Initial seeded Administrator password (Web UI) |
| `WANAKA_ARM_TIMEOUT_SECONDS` | `600` (10 minutes) | Max wait time for ESP32-C6 arm/disarm confirmations before completing with a dashboard error |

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
./start       # Production-like local server (http://localhost:8000)
./start-dev   # IHP Dev Server with live reload (:8000) + IHP Dev Tool / IDE (http://localhost:8001)
```

What `./start` and `./start-dev` do automatically:
- Uses `PORT` (default `8000`), `IHP_IDE_PORT` (default `8001` for `./start-dev`), and `MQTT_BROKER_URI` (default `mqtt://localhost:1883`).
- Both `./start` and `./start-dev` share the **exact same** local PostgreSQL database (`postgresql://localhost:5432/wanaka_security_ihp`, or `DATABASE_URL` if set), automatically initializing/migrating it from `Application/Schema.sql` (and `./start-dev` overrides `devenv`'s internal `DATABASE_URL`/`PG*` vars so the IHP IDE reads/writes the same DB).
- `./start` builds and launches `RunProdServer` via Nix (`path:.#unoptimized-prod-server`, cached after the first build).
- `./start-dev` launches IHP's `RunDevServer` inside `nix develop` with hot reloading and the web-based **IHP Dev Tool / IDE** at `http://localhost:8001`.

### Testing MQTT Ingestion Locally

Subscribe to `info` to observe outbound Auto Configuration, Arm/Disarm, and Siren `fire`/`silence` commands:

```bash
mosquitto_sub -h localhost -p 1883 -t info -v
```

Publish test sensor events (`alert`, `warn`, `fail`) from an emulated ESP32-C6 sensor:

```bash
mosquitto_pub -h localhost -p 1883 -t alert -m '{"id":"550e8400-e29b-41d4-a716-446655440000","message":"Front door opened"}'
mosquitto_pub -h localhost -p 1883 -t warn  -m '{"id":"550e8400-e29b-41d4-a716-446655440000","message":"Battery low (12%)"}'
mosquitto_pub -h localhost -p 1883 -t fail  -m '{"id":"550e8400-e29b-41d4-a716-446655440000","message":"Tamper switch fault"}'
```

## Web UI Routes

Session-authenticated browser UI with Role-Based Access Control (`ADMIN`, `OPERATOR`, `VIEWER`):

| Method | Path | Access | Description |
|---|---|---|---|
| `GET` / `POST` | `/login` | Public | Sign-in form and cookie session creation |
| `POST` | `/logout` | Authenticated | Sign out and clear session |
| `GET` | `/` | All roles | Security Dashboard (armed status, live MQTT confirmation spinner/alerts, event log) |
| `GET` | `/arm/status` | All roles | JSON polling endpoint for pending/completed MQTT arm/disarm confirmations |
| `GET` | `/dashboard/live` | All roles | Lightweight 3-second JSON polling endpoint for live MQTT sensor alerts, warnings & failures |
| `POST` | `/arm/stay`, `/arm/away`, `/arm/custom`, `/disarm` | Operator, Admin | Publish MQTT arm/disarm command to involved sensors and track confirmations (Disarm also silences active Sirens) |
| `POST` | `/arm/dismiss-alert` | Operator, Admin | Dismiss completed/error arming summary banner on the Dashboard |
| `POST` | `/events/:id/acknowledge`, `/events/clear-all` | Operator, Admin | Acknowledge one or clear all active red/yellow sensor alerts, warnings, and failures |
| `GET` | `/zones` | All roles | Zones & Sensors topology management page |
| `POST` | `/zones/create`, `/zones/:id/toggle-state`, `/zones/:id/presets`, `/zones/:id/attach-sensor`, `/zones/:id/detach-sensor/:sensorId` | Operator, Admin | Manage zones, STAY/AWAY presets, and zone-sensor links |
| `POST` | `/sensors/create`, `/sensors/auto-configure`, `/sensors/:id/presets` | Operator, Admin | Register sensors manually, broadcast 3-hour MQTT Auto Configuration, or update presets |
| `GET` | `/users` | Admin only | User & role administration |
| `POST` | `/users/create`, `/users/:id/role`, `/users/:id/toggle`, `/users/:id/password` | Admin only | Create users, change roles, enable/disable accounts, or reset passwords |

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
| `POST` | `/api/wanaka/sensor` | Bearer JWT | Register a sensor (`type`, `location`, `status`; optional `sensorId`, `name`) |
| `GET` | `/api/wanaka/relation` | Bearer JWT | List zone-sensor mappings |
| `POST` | `/api/wanaka/relation` | Bearer JWT | Link a `zone` UUID and `sensor` UUID |

## MQTT Contract (ESP32-C6 <-> Backend)

The backend subscribes to the following Mosquitto topics:

| Topic | Mapped `MessageType` | Behavior |
|---|---|---|
| `alert` | `ALERT` | Parses `{"id":"<sensor-uuid>","message":"..."}`. When armed & monitored (or `SMOKE`): shows fired sensor in **red**, marks `TRIGGERED`, and publishes `"fire"` to `SIREN` sensors on `info`. When disarmed (or unmonitored): shows fired sensor in **yellow** without firing Siren. |
| `fail` | `FAIL` (`ERROR` in JSON) | Parses `{"id":"<sensor-uuid>","message":"..."}`, marks sensor `MALFUNCTIONING`, and displays the failure message in **red** on the Dashboard |
| `warn` | `WARN` | Parses `{"id":"<sensor-uuid>","message":"..."}` and displays the warning message in **yellow** alongside fired sensors on the Dashboard |
| `info` | `INFO` | Stored in `messages`; carries **Auto Configuration** (`discover`/`register`), **Arm/Disarm** (`arm`/`disarm`/`ack`), and **Siren** (`fire`/`silence`) JSON protocols |

### Sensor Alert, Warning & Failure Protocol (`alert`, `warn`, `fail` -> Siren on `info`)

ESP32-C6 sensors report triggers, warnings, and failures using their physical `sensor_id` UUID:
```json
{
  "id": "550e8400-e29b-41d4-a716-446655440000",
  "message": "Front door forced open"
}
```
*(Aliases `"sensorId"` for `"id"` and `"msg"` / `"content"` for `"message"` are also accepted.)*

When an armed monitored sensor (or 24/7 `SMOKE` sensor) fires on `alert`, the backend publishes a **fire** command to `info` targeting active `SIREN` sensor(s):
```json
{
  "action": "fire",
  "sirens": ["550e8400-e29b-41d4-a716-446655440099"],
  "triggeredBy": "550e8400-e29b-41d4-a716-446655440000",
  "sensorName": "Front Door Contact",
  "location": "Front Entrance",
  "message": "Front door forced open",
  "timestamp": 1798315000
}
```
When the system is **Disarmed**, active fired alert notices are cleared, `TRIGGERED` sensors reset to `ACTIVE`, and a `"silence"` command (`{"action":"silence","sirens":[...],"timestamp":...}`) is published to `info` if a Siren was activated.

### Sensor Auto Configuration Protocol (Topic: `info`)

1. Clicking **Auto Configuration** on `/zones` publishes a discovery broadcast to `info`, where `timestamp` is the **expiration Unix timestamp (`now + 3 hours`)** until which the `requestId` remains valid for **multiple** sensors:
   ```json
   {
     "action": "discover",
     "requestId": "c3f1c8d4-1b2a-4c3d-8e5f-112233445566",
     "timestamp": 1798314500
   }
   ```
2. Each ESP32-C6 sensor listening on `info` responds by publishing its metadata to `info`, echoing back the **exact same `requestId`** (multiple sensors can register under the same `requestId` until the 3-hour `timestamp` expires):
   ```json
   {
     "action": "register",
     "requestId": "c3f1c8d4-1b2a-4c3d-8e5f-112233445566",
     "id": "550e8400-e29b-41d4-a716-446655440000",
     "name": "Front Door Contact",
     "type": "DOOR",
     "location": "Front Entrance"
   }
   ```
   Supported `type` values: `DOOR`, `WINDOW`, `MOTION`, `SMOKE`, `SIREN`. Responses with a missing, mismatched, or expired `requestId` are ignored and logged as `WARN`. Valid responses upsert the sensor by its hardware `id` UUID with smart `STAY`/`AWAY` defaults.

Emulate an ESP32-C6 response locally (replace `<REQUEST_ID>` with the UUID shown after clicking **Auto Configuration**):
```bash
mosquitto_pub -h localhost -p 1883 -t info -m '{"action":"register","requestId":"<REQUEST_ID>","id":"550e8400-e29b-41d4-a716-446655440000","name":"Front Door Contact","type":"DOOR","location":"Front Entrance"}'
```

### Arm / Disarm Confirmation Protocol (Topic: `info`)

1. When arming (`STAY`, `AWAY`, `CUSTOM`) or disarming, the backend publishes a command to `info` targeting all physical sensor UUIDs involved in the selected zones/sensors, shows a live spinner & per-sensor confirmation tracker on the Dashboard (`GET /arm/status`), and waits up to **10 minutes** (`WANAKA_ARM_TIMEOUT_SECONDS`, default `600`):
   ```json
   {
     "action": "arm",
     "mode": "STAY",
     "requestId": "c3f1c8d4-1b2a-4c3d-8e5f-112233445566",
     "sensors": ["550e8400-e29b-41d4-a716-446655440000"],
     "timestamp": 1798309000
   }
   ```
   *(For Disarm: `"action": "disarm"`, `"mode": "DISARMED"`.)*
2. Each targeted ESP32-C6 sensor confirms processing on `info`:
   ```json
   {
     "action": "ack",
     "requestId": "c3f1c8d4-1b2a-4c3d-8e5f-112233445566",
     "id": "550e8400-e29b-41d4-a716-446655440000",
     "status": "ok"
   }
   ```
   *(Or `"status": "error", "error": "reason"` on device failure.)*
3. If all sensors confirm, the action completes cleanly. If any sensor fails or does not confirm before the 10-minute timeout, the system **still completes the arm/disarm action**, logs an `ERROR` event, and shows a dismissible error banner on the Dashboard naming the unresponsive sensor(s).

## Raspberry Pi Deployment Notes

See the complete step-by-step Raspberry Pi OS (64-bit) deployment kit in [`deploy/raspberrypi/README.md`](../deploy/raspberrypi/README.md) (`install.sh`, `update.sh`, `deploy-from-mac.sh`, `wanaka-security.service`, and `mosquitto-wanaka.conf`).

- **Recommended Hardware:** Raspberry Pi 4 or 5 running 64-bit Raspberry Pi OS (`aarch64-linux`, 4 GB+ RAM).
- **Binary Caches & Off-Device Builds:** `install.sh` configures IHP's Cachix binary caches so GHC/IHP are downloaded prebuilt (never compiled on the Pi); you can also push-deploy zero-compile closures from macOS with `./deploy/raspberrypi/deploy-from-mac.sh pi@wanaka.local --nix-copy`.
- **Services on the Pi:** `postgresql`, `mosquitto` (LAN port `1883`), and `wanaka-security` run as managed `systemd` services.
- **Legacy Reference:** Sample `.http` request files are preserved under `requests/` (migrated from `src/services/request/`).
