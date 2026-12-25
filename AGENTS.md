# AGENTS.md

Instructions and engineering standards for all AI agents working in the **Wanaka Security** repository.

## 1. Mission & System Context

Wanaka Security (`wanaka_security/`) is an on-premise home automation and security server written in **Haskell IHP**, backed by **PostgreSQL**, and connected to **ESP32-C6** hardware sensors via **Mosquitto MQTT**. It targets deployment on a **Raspberry Pi (ARM64, Pi 4/5)**.

Key domain responsibilities:
1. Receive sensor telemetry and alarm events over **Mosquitto MQTT** (`alert`, `fail`, `info`, `warn`).
2. Persist and query **tenants**, **profiles**, **activities** (arm/disarm state), **messages**, **zones**, **sensors**, and **zone-sensor relations** in **PostgreSQL**.
3. Serve a **JWT-authenticated REST API** under `/api/wanaka/*` (and optional IHP web dashboard views).
4. Evaluate incoming `alert` MQTT events against current system armed state (`ARMED`, `STAY`, `AWAY`, `CUSTOM` vs `DISARMED`).

## 2. Hard Architectural Invariants

- **Framework:** Haskell **IHP** managed via Nix Flakes (`flake.nix`) and `devenv`. Do not introduce Stack or Cabal-only workflows alongside `flake.nix` without explicit approval.
- **Database:** **PostgreSQL only** (IHP does not support SQLite3). `Application/Schema.sql` is the single source of truth for schema definitions.
- **Messaging:** **Mosquitto MQTT** via `net-mqtt`. Do not replace MQTT with HTTP polling for ESP32-C6 sensor ingestion.
- **Generated code:** Never hand-edit files in `build/Generated/`. Always modify `Application/Schema.sql` and run `build-generated-code`.
- **API backward compatibility:** Preserve existing `/api/wanaka/*` endpoints and JSON payload keys unless the user explicitly approves a breaking API change.

## 3. Domain Model Map (Legacy SQLite -> IHP PostgreSQL)

| Table | Primary Key | Key Columns & Relationships |
|---|---|---|
| `tenants` | `id UUID` | `username TEXT UNIQUE NOT NULL`, `password_hash TEXT NOT NULL`, `status TEXT NOT NULL`, `created_at TIMESTAMPTZ` |
| `profiles` | `id UUID` | `tenant_id UUID UNIQUE REFERENCES tenants(id) ON DELETE CASCADE`, `cell_phone`, `email`, `first_name`, `last_name`, `phone`, `gender`, `address`, `city` |
| `activities` | `id UUID` | `content activity_content NOT NULL`, `tenant_id UUID REFERENCES tenants(id)`, `created_at TIMESTAMPTZ` |
| `messages` | `id UUID` | `content TEXT NOT NULL`, `message_type message_type NOT NULL`, `created_at TIMESTAMPTZ` |
| `system_status` | `id UUID` | `status TEXT NOT NULL`, `created_at TIMESTAMPTZ` |
| `zones` | `id UUID` | `name TEXT NOT NULL`, `state zone_state NOT NULL` |
| `sensors` | `id UUID` | `sensor_type sensor_type NOT NULL`, `location TEXT NOT NULL`, `status sensor_status NOT NULL` |
| `zone_sensors` (relations) | `id UUID` | `zone_id UUID REFERENCES zones(id) ON DELETE CASCADE`, `sensor_id UUID REFERENCES sensors(id) ON DELETE CASCADE`, `UNIQUE (zone_id, sensor_id)` |

PostgreSQL enums:
- `activity_content`: `'ARMED'`, `'STAY'`, `'AWAY'`, `'CUSTOM'`, `'DISARMED'`
- `message_type`: `'INFO'`, `'FAIL'`, `'WARN'`, `'ALERT'` (serialized as `"ERROR"` for `FAIL` in JSON API)
- `zone_state`: `'ENABLED'`, `'DISABLED'`
- `sensor_type`: `'DOOR'`, `'WINDOW'`, `'MOTION'`, `'SMOKE'`
- `sensor_status`: `'ACTIVE'`, `'INACTIVE'`, `'TRIGGERED'`, `'MALFUNCTIONING'`

## 4. Security Checklist for Every Change

- Never commit real credentials, tokens, or `.db` files with production secrets.
- Always load `WANAKA_JWT_SECRET` and `MQTT_BROKER_URI` from environment variables.
- Always hash tenant passwords using IHP's password hashing helpers (`hashPassword` / `verifyPassword`); never store plaintext passwords.
- Reject malformed UUIDs and malformed JSON payloads cleanly with HTTP `400 Bad Request` (no partial `read` calls).
- Enforce JWT authentication on all non-public `/api/wanaka/*` endpoints.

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
