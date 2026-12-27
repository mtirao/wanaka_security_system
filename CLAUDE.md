# CLAUDE.md

This file provides guidance to Claude Code (and compatible AI coding assistants) when working with this repository.

## Project Summary

**Wanaka Security** is a home automation and security backend written in **Haskell** (living in `wanaka_security/`).

- **Target Stack:** **Haskell IHP** + **PostgreSQL** + **Mosquitto MQTT** (`net-mqtt`).
- **Deployment Target:** **Raspberry Pi (ARM64, Pi 4/5)** acting as a local home hub communicating with **ESP32-C6** sensors via Mosquitto MQTT.
- **Migration Context:** Originally a Stack-based **Scotty + SQLite3** service (archived under `legacy_scotty/`). Because IHP exclusively supports PostgreSQL (its schema compiler, `ModelContext`, migrations, and `AutoRefresh` are PostgreSQL-bound), the backend has been migrated to **IHP + PostgreSQL** while preserving the REST API contract (`/api/wanaka/*`) and Mosquitto MQTT integration, and adding an RBAC Web UI.

## Repository Layout

- `wanaka_security/` — Main Haskell IHP project:
  - `flake.nix` — Nix Flake + `devenv` + `ihp` package & Haskell dependency declarations.
  - `start` — Local launcher script (initializes/migrates `wanaka_security_ihp` in local PostgreSQL, builds `path:.#unoptimized-prod-server`, and runs `RunProdServer`).
  - `Application/Schema.sql` — **Single source of truth** for the PostgreSQL schema (enums, tables, UUID PKs, foreign keys). IHP generates `build/Generated/Types.hs` from this file.
  - `Application/Migration/` — Timestamped PostgreSQL migrations (`$(date +%s)-<description>.sql`).
  - `Application/Mqtt/Subscriber.hs` — Background Mosquitto MQTT subscriber (`net-mqtt`), 3-hour multi-sensor Auto Configuration (`discover`/`register`), 10-minute Arm/Disarm command & sensor ACK state machine (`arm`/`disarm`/`ack`), `alert`/`warn`/`fail` sensor event persistence (`sensor_events`), and Siren `fire`/`silence` publishing on `info`.
  - `Application/Security/` — JWT creation/verification (`Auth.hs`), cookie session & RBAC guards (`Session.hs`), initial admin seeding (`Bootstrap.hs`), and STAY/AWAY/CUSTOM arming logic (`Arming.hs`).
  - `Config/Config.hs` — IHP `ConfigBuilder` (port, environment, custom WAI middleware, logging).
  - `Web/Types.hs` — Controller & Action ADTs for all Web UI and REST API endpoints.
  - `Web/Routes.hs` — Explicit routes mapping Web UI (`/`, `/login`, `/zones`, `/users`, `/arm/*`, `/disarm`, `/dashboard/live`, `/events/*`) and `/api/wanaka/*` endpoints to controller actions.
  - `Web/FrontController.hs` — Mounts controllers and configures `initContext`.
  - `Web/Controller/` — Web UI controllers (`Sessions`, `Dashboard`, `Devices`, `Users`) and REST API controllers (`Accounts`, `Profiles`, `Activities`, `Messages`, `Zones`, `Sensors`, `Relations`).
  - `Web/View/` & `static/` — HSX views (`Dashboard`, `Devices`, `Sessions`, `Users`, `Components`, `Layout`), `static/app.css`, and `static/app.js` (including 2-second `/arm/status` polling).
  - `Main.hs` — Application entrypoint seeding the initial Admin user, starting the IHP server, and supervising the background MQTT subscriber thread.
- `wanaka_sensor/` — ESP32-C6 edge sensor firmware built with **C / ESP-IDF** (`CMakeLists.txt`, `sdkconfig.defaults`, `main/main.c`, `main/status_led.c`, `main/idf_component.yml`).
- `wanaka_sensor_swift/` — ESP32-C6 edge sensor firmware experiment built with **Embedded Swift + ESP-IDF** (`CMakeLists.txt`, `sdkconfig.defaults`, `main/Main.swift`, `main/StatusLed.swift`, `main/BridgingHeader.h`, `main/BridgingHelpers.c`, `main/idf_component.yml`).
- `wanaka_sensor_rust/` — ESP32-C6 edge sensor firmware experiment built with pure bare-metal **Rust (`no_std` / `esp-hal`)** (`Cargo.toml`, `.cargo/config.toml`, `build.rs`, `src/main.rs`, `src/status_led.rs`).
- `legacy_scotty/` — Archived pre-migration Scotty + SQLite3 implementation (kept outside `wanaka_security/` so IHP's Nix builder does not scan it).
- `README.md`, `wanaka_security/README.md` — Project, Web UI, MQTT protocol, and API documentation.
- `AGENTS.md` — Universal agent rules, invariants, and verification commands.

## Build & Development Commands

All Haskell/IHP commands run inside the Nix flake environment from `wanaka_security/`:

```bash
cd wanaka_security

# Enter IHP/Nix dev shell
nix develop --impure

# Start PostgreSQL + IHP dev server
nix develop --impure --command devenv up

# Regenerate IHP Haskell types after editing Application/Schema.sql
nix develop --impure --command build-generated-code

# Run full project check (build + integration tests with temporary PostgreSQL)
nix flake check --impure

# Search Hackage/IHP signatures locally via Hoogle
nix develop --impure --command hoogle search "Text -> ByteString"
```

> **Note:** On macOS with Determinate Nix, `nix` is located at `/nix/var/nix/profiles/default/bin/nix`. Always update `Application/Schema.sql` (and add SQL migrations under `Application/Migration/$(date +%s)-<description>.sql` using a raw Unix timestamp — never hand-pick or round revision numbers) rather than editing `build/Generated/Types.hs` directly.

### SQL Queries
- Prefer IHP's `QueryBuilder` (`query @Sensor |> fetch`) or `sqlQueryTyped [typedSql| ... |]` / `sqlExecTyped [typedSql| ... |]` over raw untyped `sqlQuery`, so PostgreSQL types are verified at compile time.

## Architecture & Coding Guidelines

### 1. IHP Conventions
- **Schema first:** Define enums (`CREATE TYPE ... AS ENUM`), tables, UUID primary keys (`id UUID DEFAULT uuid_generate_v4() PRIMARY KEY NOT NULL`), and foreign keys in `Application/Schema.sql`.
- **Never edit `build/Generated/`:** Generated types are overwritten by `build-generated-code`.
- **JSON API compatibility:** Keep `/api/wanaka/*` request/response JSON field names compatible with existing clients (see `wanaka_security/README.md` and `requests/*.http`), including:
  - `ActivityContent`: `"ARMED"`, `"STAY"`, `"AWAY"`, `"CUSTOM"`, `"DISARMED"`
  - `MessageType`: `"INFO"`, `"ERROR"`, `"WARN"`, `"ALERT"`
  - `SensorType`: `"DOOR"`, `"WINDOW"`, `"MOTION"`, `"SMOKE"`, `"SIREN"`
  - `SensorStatus`: `"ACTIVE"`, `"INACTIVE"`, `"TRIGGERED"`, `"MALFUNCTIONING"`
  - `ZoneState`: `"ENABLED"`, `"DISABLED"`
  - `TokenResponse`: `"accesstoken"`, `"tokentype"`, `"refreshtoken"`
- **No partial functions on user input:** Never use `read` on UUIDs or query/path parameters; use IHP typed `Id` parsing or `Data.UUID.fromText` and return `400 Bad Request` on invalid input.

### 2. Security Rules
- **No hardcoded secrets:** Read the JWT signing key from `WANAKA_JWT_SECRET` (fallback only in `Development` mode, never in `Production`). Initial admin credentials can be overridden with `WANAKA_ADMIN_USER` / `WANAKA_ADMIN_PASSWORD`.
- **Hash passwords:** Never store or compare plaintext passwords in `tenants`. Use salted password hashing (IHP's `hashPassword` / `verifyPassword`).
- **Protect API & Web UI routes:** Only `/api/wanaka/accounts/login`, `/api/wanaka/accounts/tenant`, `/login`, and static assets bypass auth. Validate `Authorization: Bearer <token>` for `/api/wanaka/*` and cookie sessions + RBAC (`RoleAdmin`, `RoleOperator`, `RoleViewer`; note `tenants.role` generates Haskell field `role_`) for Web UI routes.

### 3. MQTT & Raspberry Pi Resilience
- Read the Mosquitto broker URI from `MQTT_BROKER_URI` (default `mqtt://localhost:1883`) and arm/disarm ACK timeout from `WANAKA_ARM_TIMEOUT_SECONDS` (default `600`, 10 minutes).
- The `info` topic carries 3-hour multi-sensor Auto Configuration (`discover` -> `register` echoing `requestId`), Arm/Disarm commands & sensor ACKs (`arm`/`disarm` -> `ack` echoing `requestId`), and Siren `fire`/`silence` commands. Incoming `alert`, `warn`, and `fail` JSON payloads (`{"id":"<sensor-uuid>","message":"..."}`) create persisted `sensor_events` shown live on the Dashboard (red for armed `alert` + `fail`, yellow for disarmed/unmonitored `alert` + `warn`).
- The MQTT subscriber runs in a supervised background thread (with reconnect/backoff on broker failure) so a temporary Mosquitto restart on the Raspberry Pi never crashes the IHP HTTP server.
- Handle `SIGINT` / `SIGTERM` cleanly so background threads and DB pools shut down gracefully.
- Keep memory and CPU overhead reasonable for Raspberry Pi 4/5 (`aarch64-linux`). Do not add heavy frontend asset toolchains unless explicitly requested.
