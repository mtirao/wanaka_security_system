# CLAUDE.md

This file provides guidance to Claude Code (and compatible AI coding assistants) when working with this repository.

## Project Summary

**Wanaka Security** is a split-architecture home automation and security system:
- **Headless Backend (`wanaka_security/`):** Written in **Rust** (`axum` + `tokio` + `sqlx`/SQLite + `rumqttc`), deployed on a **Raspberry Pi Zero 2 W** (64-bit ARM64, 512 MB RAM) alongside **Mosquitto MQTT**.
- **Edge Sensors (`wanaka_sensor/`):** **ESP32-C6** firmware (C / ESP-IDF) bridging local GPIO, Zigbee 3.0, or OpenThread sensors over Mosquitto MQTT.
- **Native UIs (No Web UI):** Separate native **Apple** (Universal SwiftUI: iOS, iPadOS, macOS) and **Android** (Jetpack Compose Material 3: phone/tablet) client apps connecting to the backend via a user-configured Server URL over HTTP JSON + WebSocket/SSE.
- **Archived Backends:** `legacy_ihp/` (previous Haskell IHP + PostgreSQL + Web UI) and `legacy_scotty/` (original Scotty + SQLite3 prototype).

## Repository Layout

- `wanaka_security/` — Headless Rust + SQLite backend:
  - `Cargo.toml` — Dependencies (`axum`, `tokio`, `sqlx` SQLite, `rumqttc`, `argon2`, `jsonwebtoken`) and size-optimized release profile (`opt-level = "z"`, LTO, stripped).
  - `migrations/0001_initial.sql` — **Single source of truth** for the SQLite schema (embedded into the binary via `sqlx::migrate!()`).
  - `src/config.rs` — Environment variables (`BIND_ADDR`, `PORT`, `DATABASE_URL`, `MQTT_BROKER_URI`, `WANAKA_JWT_SECRET`, `WANAKA_ADMIN_USER`, `WANAKA_ADMIN_PASSWORD`, `WANAKA_ARM_TIMEOUT_SECONDS`, `WANAKA_DISCOVERY_WINDOW_SECONDS`, `WANAKA_MQTT_ENABLED`).
  - `src/db.rs` — SQLite WAL pool (`foreign_keys = ON`, `synchronous = NORMAL`, `busy_timeout = 5s`, `cache_size = -4000`), automatic migrations, initial Admin bootstrap, and row mappers.
  - `src/auth.rs` — Argon2id password hashing (19 MiB OWASP minimum tuned for Pi Zero 2 W), HS256 JWT sign/verify, HTTP Basic & JSON login helpers, and Axum RBAC extractors (`AuthTenant`, `OperatorTenant`, `AdminTenant`).
  - `src/arming.rs` — `ArmedSnapshot`, STAY/AWAY preset previews, CUSTOM resolution, transactional arm/disarm persistence, and sensor event acknowledgment/clearing.
  - `src/mqtt.rs` — Supervised `rumqttc` subscriber/publisher with exponential backoff, 3-hour multi-sensor Auto Configuration (`discover`/`register`), 10-minute Arm/Disarm confirmation state machine & timeout watchdog (`arm`/`disarm`/`ack`), `alert`/`warn`/`fail` sensor event persistence, and Siren `fire`/`silence` publishing on `info`.
  - `src/api/` — REST & real-time modules (`accounts`, `profiles`, `dashboard`, `realtime` SSE + WebSocket, `zones`, `sensors`, `relations`, `activities`, `messages`, `users`).
  - `tests/integration.rs` — End-to-end tests using in-memory SQLite + `MqttPublisher::mock()`.
- `deploy/raspberrypi/` — Raspberry Pi Zero 2 W deployment kit (`install.sh`, `update.sh`, `fetch-prebuilt.sh`, `deploy-from-mac.sh`, `wanaka-security.service`, `mosquitto-wanaka.conf`, `wanaka.env.example`).
- `wanaka_security_apple/` — Universal SwiftUI app (`iOS 17+`, `iPadOS`, `macOS 14+`) generated from `project.yml` via `xcodegen`, backed by the `Packages/WanakaSecurityKit` Swift 6 package (models, `APIClient`, reconnecting WebSocket `RealtimeClient`, `KeychainSessionStore`).
- `wanaka_security_android/` — Native Android app (Jetpack Compose Material 3, API 26–35, adaptive Phone `NavigationBar` + Tablet `NavigationRail`) with pure Kotlin `:core` module (`Models`, OkHttp `ApiClient`, reconnecting WebSocket `RealtimeClient`).
- `wanaka_sensor/` — Production ESP32-C6 sensor firmware (C / ESP-IDF v5.3+ / v6.1.1).
- `legacy_ihp/` & `legacy_scotty/` — Archived Haskell backends (do not modify unless explicitly requested).

## Build & Verification Commands

### Rust Backend (`wanaka_security/`)

```bash
cd wanaka_security
cargo clippy --all-targets -- -D warnings
cargo test
cargo build --release
```

### ESP32-C6 Firmware (`wanaka_sensor/`)

```bash
source ~/.espressif/tools/activate_idf_v6.1.1.sh
cd wanaka_sensor
idf.py build
```

## Architecture & Coding Guidelines

1. **Schema & Migrations:** Always keep `wanaka_security/migrations/` append-only once released; SQLite runs with `WAL` mode and `PRAGMA foreign_keys = ON`. Store UUIDs as canonical lowercase RFC 4122 `TEXT` and timestamps as UTC RFC 3339 `TEXT`.
2. **API Compatibility & RBAC:**
   - Preserve `/api/wanaka/*` JSON field names (`accesstoken`, `tokentype`, `refreshtoken`, `activityContent`, `messageType`: `"ERROR"` for `FAIL`, `sensorId`, etc.).
   - Enforce RBAC (`VIEWER` read-only, `OPERATOR` arm/disarm/zones/sensors/events, `ADMIN` user management) and check `status == "enabled"` on every authenticated request.
   - Return clean `400 Bad Request` on malformed UUIDs or JSON payloads.
3. **Security Rules:**
   - Never hardcode production secrets or commit `.db` files or `wanaka_sensor/sdkconfig`.
   - Load `WANAKA_JWT_SECRET`, `MQTT_BROKER_URI`, `WANAKA_ADMIN_USER`, and `WANAKA_ADMIN_PASSWORD` from environment variables.
   - Hash passwords using Argon2id inside `spawn_blocking` (never store plaintext passwords).
4. **Pi Zero 2 W & MQTT Resilience:**
   - Keep memory usage minimal (19 MiB Argon2id, max 4 SQLite connections, `-4000` cache size, `MemoryMax=128M` systemd cap).
   - The `rumqttc` worker must reconnect with exponential backoff (1s → 30s) so a Mosquitto restart never terminates the API server.
   - Handle `SIGINT` / `SIGTERM` gracefully.
5. **Cross-Platform UI Design:** Follow `.agents/skills/ui-designer/SKILL.md` for Wanaka visual tokens, sheet chrome, typography, and testing conventions when building the Apple (SwiftUI) and Android (Jetpack Compose Material 3) apps.
