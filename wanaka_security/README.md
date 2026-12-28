# wanaka_security (Rust + SQLite Backend)

Headless home automation and security backend written in **Rust** (`axum` + `tokio` + `sqlx`/SQLite + `rumqttc`), engineered for a **Raspberry Pi Zero 2 W** (512 MB RAM, 64-bit ARM64). It exposes a JWT + RBAC JSON REST API (`/api/wanaka/*`), pushes real-time events over **SSE** and **WebSocket** to native **Apple** and **Android** clients, and bridges **ESP32-C6** edge sensors over **Mosquitto MQTT**.

## Highlights

- **Ultra-Low Footprint for Pi Zero 2 W:** Single compiled binary with bundled SQLite (WAL mode, `foreign_keys = ON`, automatic embedded migrations on startup) and OWASP-tuned Argon2id (19 MiB). No external database server required.
- **Full ESP32-C6 MQTT Protocol:** Supervised `rumqttc` client with exponential-backoff reconnect handling `alert`/`warn`/`fail` sensor events, Siren `fire`/`silence`, 3-hour multi-sensor Auto Configuration (`discover`/`register`), and 10-minute Arm/Disarm ACK confirmation (`arm`/`disarm`/`ack`).
- **Real-Time Client Push:** Authenticated **Server-Sent Events** (`GET /api/wanaka/events/stream`) and **WebSocket** (`GET /api/wanaka/ws`) streams broadcast dashboard updates, sensor triggers, siren state changes, arm ACK progress, and newly discovered sensors instantly.
- **Role-Based Access Control (RBAC):** `ADMIN`, `OPERATOR`, and `VIEWER` roles enforced on all `/api/wanaka/*` endpoints with Bearer HS256 JWT tokens.

## Environment Variables

| Variable | Default | Description |
|---|---|---|
| `BIND_ADDR` | `0.0.0.0` | TCP interface to bind |
| `PORT` | `8000` | HTTP / WS / SSE listen port |
| `DATABASE_URL` | `sqlite://data/wanaka.db?mode=rwc` | SQLite file URI (directory created automatically) |
| `MQTT_BROKER_URI` | `mqtt://localhost:1883` | Mosquitto MQTT broker URI (supports `mqtt://user:pass@host:port`) |
| `WANAKA_JWT_SECRET` | Dev-only fallback (set in prod!) | HMAC-SHA256 signing secret for JWT tokens |
| `WANAKA_ADMIN_USER` | `admin` | Initial seeded Admin username |
| `WANAKA_ADMIN_PASSWORD` | `admin123` (override in prod!) | Initial seeded Admin password |
| `WANAKA_ARM_TIMEOUT_SECONDS` | `600` | Max seconds to wait for ESP32-C6 arm/disarm ACKs before completing with errors |
| `WANAKA_DISCOVERY_WINDOW_SECONDS` | `10800` (3 hours) | Validity window for Auto Configuration `requestId` |
| `WANAKA_MQTT_ENABLED` | `true` | Set to `false` to run HTTP API without connecting to Mosquitto |
| `RUST_LOG` | `wanaka_security=info,tower_http=info` | Tracing filter |

## Local Development

```bash
cd wanaka_security

# Run unit & integration tests (uses in-memory SQLite + mock MQTT)
cargo test

# Lint with strict warnings
cargo clippy --all-targets -- -D warnings

# Run locally (creates ./data/wanaka.db and connects to mqtt://localhost:1883)
cargo run
```

## REST & Real-Time API Reference

All routes are mounted under `/api/wanaka` (plus `GET /health`). Protected endpoints require `Authorization: Bearer <jwt>` (stream endpoints also accept `?token=<jwt>`).

### Health & Authentication

| Method | Path | Access | Description |
|---|---|---|---|
| `GET` | `/health`, `/api/wanaka/health` | Public | Liveness & `mqttConnected` status |
| `POST` | `/api/wanaka/accounts/tenant` | Public | Legacy signup (`{"user","password"}`, creates `VIEWER`, returns `204`) |
| `POST` | `/api/wanaka/accounts/login` | Public | Login via HTTP Basic Auth **or** JSON `{"username","password"}`; returns `accesstoken`, `tokentype`, `refreshtoken`, and `user` |
| `GET` | `/api/wanaka/accounts/me` | Authenticated | Current user + profile |
| `POST` | `/api/wanaka/accounts/password` | Authenticated | Change own password (`currentPassword`, `newPassword`) |

### Dashboard, Arm/Disarm & Live Stream

| Method | Path | Access | Description |
|---|---|---|---|
| `GET` | `/api/wanaka/dashboard` | All roles | Hydrated snapshot (armed state/zones/sensors, arm ACK tracker, active alerts/warnings/failures, siren state, STAY/AWAY previews, discovery session, MQTT status) |
| `GET` | `/api/wanaka/events/stream` | All roles | Server-Sent Events (SSE) live update stream |
| `GET` | `/api/wanaka/ws` | All roles | WebSocket live update stream |
| `GET` | `/api/wanaka/arm/status` | All roles | Current MQTT arm/disarm confirmation status & per-sensor progress |
| `POST` | `/api/wanaka/arm/stay` | Operator, Admin | Arm STAY preset over MQTT with ACK tracking |
| `POST` | `/api/wanaka/arm/away` | Operator, Admin | Arm AWAY preset over MQTT with ACK tracking |
| `POST` | `/api/wanaka/arm/custom` | Operator, Admin | Arm custom `{"zoneIds":[...],"sensorIds":[...]}` over MQTT |
| `POST` | `/api/wanaka/disarm` | Operator, Admin | Silence active sirens, publish MQTT disarm, clear alerts |
| `POST` | `/api/wanaka/arm/dismiss` | All roles | Dismiss completed/error arm status banner |
| `GET` | `/api/wanaka/events` | All roles | List sensor events (`?includeAcknowledged=false&limit=50`) |
| `POST` | `/api/wanaka/events/{id}/acknowledge` | Operator, Admin | Acknowledge single sensor event & restore sensor status if clear |
| `POST` | `/api/wanaka/events/clear-all` | Operator, Admin | Acknowledge all active notices & reset triggered/malfunctioning sensors |

### Zones, Sensors & Auto Configuration

| Method | Path | Access | Description |
|---|---|---|---|
| `GET` / `POST` | `/api/wanaka/zone` | Read: All / Write: Operator+ | List or create zones (`name`, `state`, `armStay`, `armAway`) |
| `PATCH` / `DELETE` | `/api/wanaka/zone/{id}` | Operator, Admin | Update zone name/state/presets or delete zone |
| `POST` / `DELETE` | `/api/wanaka/zone/{id}/sensors/{sensorId}` | Operator, Admin | Attach or detach sensor from zone |
| `GET` / `POST` | `/api/wanaka/sensor` | Read: All / Write: Operator+ | List or register sensors (`type`, `location`, `status`, optional `sensorId`, `name`, `armStay`, `armAway`, `zoneIds`) |
| `GET` | `/api/wanaka/sensor/zone/{zoneId}` | All roles | List sensors in a zone |
| `PATCH` / `DELETE` | `/api/wanaka/sensor/{id}` | Operator, Admin | Update sensor metadata/status/presets or delete sensor |
| `GET` / `POST` | `/api/wanaka/sensor/auto-configure` | Read: All / Write: Operator+ | Inspect or start 3-hour MQTT `discover` broadcast on `info` |
| `GET` / `POST` | `/api/wanaka/relation` | Read: All / Write: Operator+ | Legacy zone-sensor links |

### Profiles, Activities, Messages & Users

| Method | Path | Access | Description |
|---|---|---|---|
| `GET` / `POST` / `PUT` | `/api/wanaka/profile` | Authenticated | Manage authenticated user's profile |
| `GET` / `POST` | `/api/wanaka/activity` | Read: All / Write: Operator+ | Legacy activity list / set state |
| `GET` / `DELETE` | `/api/wanaka/activity/{id}` | Read: All / Write: Operator+ | Legacy get / delete activity |
| `GET` / `POST` | `/api/wanaka/message` | Read: All / Write: Operator+ | Audit log (`?limit=&offset=&type=`) |
| `GET` | `/api/wanaka/message/{id}` | All roles | Get message by UUID |
| `GET` / `POST` | `/api/wanaka/users` | Admin only | List or create users (`username`, `password`, `role`) |
| `PATCH` | `/api/wanaka/users/{id}/role` | Admin only | Change user role (protects last active Admin) |
| `PATCH` | `/api/wanaka/users/{id}/status` | Admin only | Enable/disable user (protects self & last active Admin) |
| `POST` | `/api/wanaka/users/{id}/password` | Admin only | Reset user password |

## MQTT Contract (ESP32-C6 <-> Backend)

100% compatible with `wanaka_sensor/`:
- **`alert`**: `{"id":"<sensor-uuid>","message":"..."}` -> Critical (red) + Siren `fire` on `info` when armed & monitored (or 24/7 `SMOKE`); Warning (yellow) without Siren when disarmed/unmonitored.
- **`warn`**: `{"id":"<sensor-uuid>","message":"..."}` -> Warning (yellow) notice.
- **`fail`**: `{"id":"<sensor-uuid>","message":"..."}` -> Critical (red) notice + marks sensor `MALFUNCTIONING`.
- **`info`**: Carries 3-hour Auto Configuration (`discover` -> `register`), Arm/Disarm commands & ACKs (`arm`/`disarm` -> `ack`), and Siren `fire`/`silence`.
