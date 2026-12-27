# AGENTS.md

Instructions and engineering standards for all AI agents working in the **Wanaka Security** repository.

## 1. Mission & System Context

Wanaka Security (`wanaka_security/`) is an on-premise home automation and security server written in **Haskell IHP**, backed by **PostgreSQL**, and connected to **ESP32-C6** hardware sensors via **Mosquitto MQTT**. It targets deployment on a **Raspberry Pi (ARM64, Pi 4/5)**.

Key domain responsibilities:
1. Receive sensor telemetry and alarm events over **Mosquitto MQTT** (`alert`, `fail`, `info`, `warn`), persist active sensor alerts/warnings/failures (`sensor_events`), handle 3-hour multi-sensor **Auto Configuration** (`discover`/`register`) on `info`, coordinate **Arm/Disarm sensor confirmation ACKs** (`arm`/`disarm`/`ack`, 10-minute default timeout via `WANAKA_ARM_TIMEOUT_SECONDS`) on `info`, and publish Siren **`fire`/`silence`** commands on `info`.
2. Persist and query **tenants** (with RBAC roles), **profiles**, **activities** (arm/disarm state plus `activity_zones` / `activity_sensors` snapshots), **messages**, **sensor_events**, **zones**, **sensors** (with physical hardware `sensor_id` UUIDs and `name`), and **zone-sensor relations** in **PostgreSQL**.
3. Serve both a **JWT-authenticated REST API** under `/api/wanaka/*` and an **RBAC session-authenticated Web UI** (`/`, `/login`, `/zones`, `/users`, `/arm/*`, `/disarm`, `/dashboard/live`, `/events/*`).
4. Evaluate incoming `alert` MQTT events against current system armed state (`ARMED`, `STAY`, `AWAY`, `CUSTOM` vs `DISARMED`) — firing Siren sensors and showing Red on the Dashboard when armed & monitored (or `SMOKE`), or showing Yellow when disarmed/unmonitored — plus Red `fail` and Yellow `warn` Dashboard notices.

## 2. Hard Architectural Invariants

- **Framework:** Haskell **IHP** managed via Nix Flakes (`flake.nix`) and `devenv`. Do not introduce Stack or Cabal-only workflows alongside `flake.nix` without explicit approval.
- **Database:** **PostgreSQL only** (IHP does not support SQLite3). `Application/Schema.sql` is the single source of truth for schema definitions.
- **Messaging:** **Mosquitto MQTT** via `net-mqtt`. Do not replace MQTT with HTTP polling for ESP32-C6 sensor ingestion.
- **Sensor Firmware:** ESP32-C6 firmware lives in `wanaka_sensor/` and is built with **C / ESP-IDF** targeting `esp32c6`.
- **Generated code:** Never hand-edit files in `build/Generated/`. Always modify `Application/Schema.sql` and run `build-generated-code`.
- **API backward compatibility:** Preserve existing `/api/wanaka/*` endpoints and JSON payload keys unless the user explicitly approves a breaking API change.

## 3. Domain Model Map (IHP PostgreSQL Schema)

| Table | Primary Key | Key Columns & Relationships |
|---|---|---|
| `tenants` | `id UUID` | `username TEXT UNIQUE NOT NULL`, `password_hash TEXT NOT NULL`, `role tenant_role NOT NULL` (`role_` in Haskell), `status TEXT NOT NULL`, `created_at TIMESTAMPTZ` |
| `profiles` | `id UUID` | `tenant_id UUID UNIQUE REFERENCES tenants(id) ON DELETE CASCADE`, `cell_phone`, `email`, `first_name`, `last_name`, `phone`, `gender`, `address`, `city` |
| `activities` | `id UUID` | `content activity_content NOT NULL`, `tenant_id UUID REFERENCES tenants(id) ON DELETE SET NULL`, `created_at TIMESTAMPTZ` |
| `activity_zones` | `id UUID` | `activity_id UUID REFERENCES activities(id) ON DELETE CASCADE`, `zone_id UUID REFERENCES zones(id) ON DELETE CASCADE`, `UNIQUE (activity_id, zone_id)` |
| `activity_sensors` | `id UUID` | `activity_id UUID REFERENCES activities(id) ON DELETE CASCADE`, `sensor_id UUID REFERENCES sensors(id) ON DELETE CASCADE`, `UNIQUE (activity_id, sensor_id)` |
| `messages` | `id UUID` | `content TEXT NOT NULL`, `message_type message_type NOT NULL`, `created_at TIMESTAMPTZ` |
| `system_status` | `id UUID` | `status TEXT NOT NULL`, `created_at TIMESTAMPTZ` |
| `zones` | `id UUID` | `name TEXT NOT NULL`, `state zone_state NOT NULL`, `arm_stay BOOLEAN NOT NULL`, `arm_away BOOLEAN NOT NULL`, `created_at TIMESTAMPTZ` |
| `sensors` | `id UUID` | `sensor_id UUID UNIQUE NOT NULL` (physical hardware UUID), `name TEXT NOT NULL`, `sensor_type sensor_type NOT NULL`, `location TEXT NOT NULL`, `status sensor_status NOT NULL`, `arm_stay BOOLEAN NOT NULL`, `arm_away BOOLEAN NOT NULL`, `created_at TIMESTAMPTZ` |
| `zone_sensors` (relations) | `id UUID` | `zone_id UUID REFERENCES zones(id) ON DELETE CASCADE`, `sensor_id UUID REFERENCES sensors(id) ON DELETE CASCADE`, `UNIQUE (zone_id, sensor_id)` |
| `sensor_events` | `id UUID` | `sensor_id UUID REFERENCES sensors(id) ON DELETE SET NULL`, `hardware_sensor_id UUID`, `sensor_name`, `sensor_location`, `event_topic sensor_event_topic`, `severity sensor_event_severity`, `content TEXT`, `siren_fired BOOLEAN`, `acknowledged BOOLEAN`, `acknowledged_at TIMESTAMPTZ`, `created_at TIMESTAMPTZ` |

PostgreSQL enums (in `Application/Schema.sql` -> JSON API / UI values):
- `tenant_role`: `'role_admin'`, `'role_operator'`, `'role_viewer'` (`ADMIN`, `OPERATOR`, `VIEWER`)
- `activity_content`: `'activity_armed'`, `'activity_stay'`, `'activity_away'`, `'activity_custom'`, `'activity_disarmed'` (`ARMED`, `STAY`, `AWAY`, `CUSTOM`, `DISARMED`)
- `message_type`: `'message_info'`, `'message_fail'`, `'message_warn'`, `'message_alert'` (`INFO`, `ERROR` for `FAIL`, `WARN`, `ALERT`)
- `zone_state`: `'zone_enabled'`, `'zone_disabled'` (`ENABLED`, `DISABLED`)
- `sensor_type`: `'sensor_door'`, `'sensor_window'`, `'sensor_motion'`, `'sensor_smoke'`, `'sensor_siren'` (`DOOR`, `WINDOW`, `MOTION`, `SMOKE`, `SIREN`)
- `sensor_status`: `'sensor_active'`, `'sensor_inactive'`, `'sensor_triggered'`, `'sensor_malfunctioning'` (`ACTIVE`, `INACTIVE`, `TRIGGERED`, `MALFUNCTIONING`)
- `sensor_event_topic`: `'event_alert'`, `'event_warn'`, `'event_fail'`
- `sensor_event_severity`: `'severity_critical'` (red), `'severity_warning'` (yellow)

## 4. Security Checklist for Every Change

- Never commit real credentials, tokens, or `.db` files with production secrets.
- Always load `WANAKA_JWT_SECRET`, `MQTT_BROKER_URI`, `WANAKA_ADMIN_USER`, `WANAKA_ADMIN_PASSWORD`, and `WANAKA_ARM_TIMEOUT_SECONDS` from environment variables.
- Always hash tenant passwords using IHP's password hashing helpers (`hashPassword` / `verifyPassword`); never store plaintext passwords.
- Reject malformed UUIDs and malformed JSON payloads cleanly with HTTP `400 Bad Request` (no partial `read` calls).
- Enforce JWT authentication on all non-public `/api/wanaka/*` endpoints and session + RBAC guards on all Web UI routes.

## 5. Development & Verification Workflow

Before completing any code change in `wanaka_security/`:

1. If `Application/Schema.sql` changed, add a timestamped migration (`Application/Migration/$(date +%s)-<description>.sql` — always use raw `date +%s`, never hand-picked/rounded numbers) and regenerate types:
   ```bash
   cd wanaka_security && nix develop --impure --command build-generated-code
   ```
2. Prefer IHP `QueryBuilder` or `sqlQueryTyped [typedSql| ... |]` / `sqlExecTyped [typedSql| ... |]` over raw untyped `sqlQuery`. Use `hoogle search "..."` inside `nix develop` to check API signatures.
3. Run the canonical full project build & test check (spins up a temporary PostgreSQL database automatically):
   ```bash
   cd wanaka_security && nix flake check --impure
   ```
4. If MQTT logic changed, verify reconnect/error handling so a disconnected Mosquitto broker never terminates the web server.
5. Keep `README.md`, `wanaka_security/README.md`, `CLAUDE.md`, and `AGENTS.md` in sync whenever routes, environment variables, schema tables, or MQTT topics change.
