# AGENTS.md

Instructions and engineering standards for all AI agents working in the **Wanaka Security** repository.

## 1. Mission & System Context

Wanaka Security is a split-architecture on-premise home automation and security system:
- **Backend (`wanaka_security/`):** Headless **Rust (`axum` + `tokio`) + SQLite (`sqlx` WAL) + Mosquitto MQTT (`rumqttc`)** service targeting a **Raspberry Pi Zero 2 W** (64-bit ARM64, 512 MB RAM).
- **UI Clients (No Web Application):** Native **Apple** (Universal SwiftUI: iOS, iPadOS, macOS) and **Android** (Jetpack Compose Material 3: phone & tablet) applications running on separate devices and connecting via a user-configured Server URL over HTTP JSON + WebSocket/SSE.
- **Edge Sensors (`wanaka_sensor/`):** **ESP32-C6** firmware (C / ESP-IDF) communicating with the backend via Mosquitto MQTT.

Key backend responsibilities:
1. Receive sensor telemetry and alarm events over **Mosquitto MQTT** (`alert`, `fail`, `info`, `warn`), persist active sensor alerts/warnings/failures (`sensor_events`), handle 3-hour multi-sensor **Auto Configuration** (`discover`/`register`) on `info`, coordinate **Arm/Disarm sensor confirmation ACKs** (`arm`/`disarm`/`ack`, 10-minute default timeout via `WANAKA_ARM_TIMEOUT_SECONDS`) on `info`, and publish Siren **`fire`/`silence`** commands on `info`.
2. Persist **tenants** (RBAC roles), **profiles**, **activities** (`activity_zones` / `activity_sensors` snapshots), **messages**, **sensor_events**, **zones**, **sensors** (with physical hardware `sensor_id` UUIDs and `name`), and **zone-sensor relations** in **SQLite (WAL mode)**.
3. Serve a **JWT + RBAC REST API** under `/api/wanaka/*` and push real-time events over **SSE** (`/api/wanaka/events/stream`) and **WebSocket** (`/api/wanaka/ws`).
4. Evaluate incoming `alert` MQTT events against armed state (`ARMED`, `STAY`, `AWAY`, `CUSTOM` vs `DISARMED`) — firing Siren sensors and marking `CRITICAL` when armed & monitored (or 24/7 `SMOKE`), or `WARNING` when disarmed/unmonitored — plus `CRITICAL` `fail` (`MALFUNCTIONING`) and `WARNING` `warn` events.

## 2. Hard Architectural Invariants

- **Backend Stack:** **Rust (`axum` + `sqlx`/SQLite + `rumqttc`)** in `wanaka_security/`. Keep runtime RAM and binary size suitable for a **Raspberry Pi Zero 2 W (512 MB RAM)** — do not reintroduce PostgreSQL, Nix runtime dependencies on the Pi, or a server-rendered Web UI.
- **Database:** Embedded **SQLite** in WAL mode with `PRAGMA foreign_keys = ON`. `wanaka_security/migrations/` is the single source of truth; migrations are embedded via `sqlx::migrate!()`.
- **Messaging:** **Mosquitto MQTT** via `rumqttc`. Do not replace MQTT with HTTP polling for ESP32-C6 sensor ingestion.
- **Sensor Firmware:** Production ESP32-C6 firmware lives in `wanaka_sensor/` (C / ESP-IDF targeting `esp32c6`). Preserve 100% compatibility with its MQTT JSON contract.
- **Native UIs:** Apple (SwiftUI) and Android (Jetpack Compose Material 3) only — no web frontend. Follow `.agents/skills/ui-designer/SKILL.md` for Wanaka cross-platform design consistency.
- **Archived Legacy Code:** `legacy_ihp/` (Haskell IHP + PostgreSQL) and `legacy_scotty/` (Scotty + SQLite3) are read-only historical references.
- **API backward compatibility:** Preserve existing `/api/wanaka/*` endpoints and JSON payload keys unless the user explicitly approves a breaking change.

## 3. Domain Model Map (SQLite Schema)

| Table | Primary Key | Key Columns & Relationships |
|---|---|---|
| `tenants` | `id TEXT (UUID)` | `username TEXT UNIQUE`, `password_hash TEXT`, `role TEXT` (`ADMIN`/`OPERATOR`/`VIEWER`), `status TEXT` (`enabled`/`disabled`), `created_at TEXT` |
| `profiles` | `id TEXT (UUID)` | `tenant_id TEXT UNIQUE FK -> tenants(id) ON DELETE CASCADE`, `cell_phone`, `email`, `first_name`, `last_name`, `phone`, `gender`, `address`, `city` |
| `activities` | `id TEXT (UUID)` | `content TEXT` (`ARMED`/`STAY`/`AWAY`/`CUSTOM`/`DISARMED`), `tenant_id TEXT FK -> tenants(id) ON DELETE SET NULL`, `created_at TEXT` |
| `activity_zones` | `id TEXT (UUID)` | `activity_id FK`, `zone_id FK`, `UNIQUE (activity_id, zone_id)` |
| `activity_sensors` | `id TEXT (UUID)` | `activity_id FK`, `sensor_id FK`, `UNIQUE (activity_id, sensor_id)` |
| `messages` | `id TEXT (UUID)` | `content TEXT`, `message_type TEXT` (`INFO`/`FAIL`/`WARN`/`ALERT`; JSON wire format maps `FAIL` -> `"ERROR"`), `created_at TEXT` |
| `system_status` | `id TEXT (UUID)` | `status TEXT`, `created_at TEXT` |
| `zones` | `id TEXT (UUID)` | `name TEXT`, `state TEXT` (`ENABLED`/`DISABLED`), `arm_stay INTEGER`, `arm_away INTEGER`, `created_at TEXT` |
| `sensors` | `id TEXT (UUID)` | `sensor_id TEXT UNIQUE` (hardware UUID), `name TEXT`, `sensor_type TEXT` (`DOOR`/`WINDOW`/`MOTION`/`SMOKE`/`SIREN`), `location TEXT`, `status TEXT` (`ACTIVE`/`INACTIVE`/`TRIGGERED`/`MALFUNCTIONING`), `arm_stay INTEGER`, `arm_away INTEGER`, `created_at TEXT` |
| `zone_sensors` | `id TEXT (UUID)` | `zone_id FK`, `sensor_id FK`, `UNIQUE (zone_id, sensor_id)` |
| `sensor_events` | `id TEXT (UUID)` | `sensor_id FK`, `hardware_sensor_id`, `sensor_name`, `sensor_location`, `event_topic` (`ALERT`/`WARN`/`FAIL`), `severity` (`CRITICAL`/`WARNING`), `content`, `siren_fired`, `acknowledged`, `acknowledged_at`, `created_at` |

## 4. Security Checklist for Every Change

- Never commit real credentials, tokens, `.db` files, or `wanaka_sensor/sdkconfig`.
- Load `WANAKA_JWT_SECRET`, `DATABASE_URL`, `MQTT_BROKER_URI`, `WANAKA_ADMIN_USER`, `WANAKA_ADMIN_PASSWORD`, and `WANAKA_ARM_TIMEOUT_SECONDS` from environment variables.
- Hash all tenant passwords with Argon2id (never store plaintext passwords).
- Reject malformed UUIDs and malformed JSON cleanly with HTTP `400 Bad Request`.
- Enforce Bearer JWT + RBAC (`AuthTenant`, `OperatorTenant`, `AdminTenant`) and verify `status == "enabled"` on every protected `/api/wanaka/*` route (including `/events/stream` and `/ws`).

## 5. Development & Verification Workflow

Before completing any code change in `wanaka_security/`:

1. Add a new numbered migration in `wanaka_security/migrations/` whenever the SQLite schema changes.
2. Run clippy and the full test suite:
   ```bash
   cd wanaka_security && cargo clippy --all-targets -- -D warnings && cargo test
   ```
3. Verify MQTT reconnect/error handling so a disconnected Mosquitto broker never terminates the HTTP/WS server.
4. Keep `README.md`, `wanaka_security/README.md`, `deploy/raspberrypi/README.md`, `CLAUDE.md`, and `AGENTS.md` in sync whenever routes, env vars, schema tables, or deployment workflows change.

Before completing any code change in `wanaka_sensor/`:

1. Activate ESP-IDF (`source ~/.espressif/tools/activate_idf_v6.1.1.sh` or `source ~/esp/esp-idf/export.sh`) and run `idf.py build`.
2. Keep `wanaka_endpoints` transport-agnostic (`LOCAL_GPIO`, `ZIGBEE_DEVICE`, `THREAD_CHILD`) and ensure both Zigbee and Thread configs compile cleanly without warnings (`-Wall -Werror`).
