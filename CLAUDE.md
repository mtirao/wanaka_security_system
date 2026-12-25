# CLAUDE.md

This file provides guidance to Claude Code (and compatible AI coding assistants) when working with this repository.

## Project Summary

**Wanaka Security** is a home automation and security backend written in **Haskell** (living in `wanaka_security/`).

- **Target Stack:** **Haskell IHP** + **PostgreSQL** + **Mosquitto MQTT** (`net-mqtt`).
- **Deployment Target:** **Raspberry Pi (ARM64, Pi 4/5)** acting as a local home hub communicating with **ESP32-C6** sensors via Mosquitto MQTT.
- **Migration Context:** Originally a Stack-based **Scotty + SQLite3** service. Because IHP exclusively supports PostgreSQL (its schema compiler, `ModelContext`, migrations, and `AutoRefresh` are PostgreSQL-bound), the database layer is migrated from SQLite3 to PostgreSQL while preserving the REST API contract (`/api/wanaka/*`) and Mosquitto MQTT integration.

## Repository Layout

- `wanaka_security/` — Main Haskell IHP project:
  - `flake.nix` — Nix Flake + `devenv` + `ihp` package & Haskell dependency declarations.
  - `Application/Schema.sql` — **Single source of truth** for the PostgreSQL schema (enums, tables, UUID PKs, foreign keys). IHP generates `build/Generated/Types.hs` from this file.
  - `Application/Mqtt/` — Background Mosquitto MQTT subscriber (`net-mqtt`) and alert handler using IHP's `ModelContext`.
  - `Application/Security/` — JWT creation/verification (`jose-jwt`) and password hashing utilities.
  - `Config/Config.hs` — IHP `ConfigBuilder` (port, environment, custom WAI middleware, logging).
  - `Web/Types.hs` — Controller & Action ADTs for all Web and API endpoints.
  - `Web/Routes.hs` — Explicit routes mapping `/api/wanaka/*` and web routes to controller actions.
  - `Web/FrontController.hs` — Mounts controllers and configures `initContext`.
  - `Web/Controller/` — Controllers for `Accounts`, `Profiles`, `Activities`, `Messages`, `Zones`, `Sensors`, `Relations`, and `Static`.
  - `Main.hs` — Application entrypoint starting the IHP server and supervising the background MQTT subscriber thread.
- `README.md`, `wanaka_security/README.md` — Project and API documentation.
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
  - `SensorType`: `"DOOR"`, `"WINDOW"`, `"MOTION"`, `"SMOKE"`
  - `SensorStatus`: `"ACTIVE"`, `"INACTIVE"`, `"TRIGGERED"`, `"MALFUNCTIONING"`
  - `ZoneState`: `"ENABLED"`, `"DISABLED"`
  - `TokenResponse`: `"accesstoken"`, `"tokentype"`, `"refreshtoken"`
- **No partial functions on user input:** Never use `read` on UUIDs or query/path parameters; use IHP typed `Id` parsing or `Data.UUID.fromText` and return `400 Bad Request` on invalid input.

### 2. Security Rules
- **No hardcoded secrets:** Read the JWT signing key from `WANAKA_JWT_SECRET` (fallback only in `Development` mode, never in `Production`).
- **Hash passwords:** Never store or compare plaintext passwords in `tenants`. Use salted password hashing (IHP's `hashPassword` / `verifyPassword`).
- **Protect API routes:** Only `/api/wanaka/accounts/login` and `/api/wanaka/accounts/tenant` (and web UI static assets if applicable) should bypass JWT auth unless explicitly designed otherwise. Validate `Authorization: Bearer <token>` and propagate authenticated tenant `user_id` safely.

### 3. MQTT & Raspberry Pi Resilience
- Read the Mosquitto broker URI from `MQTT_BROKER_URI` (default `mqtt://localhost:1883`).
- The MQTT subscriber runs in a supervised background thread (with reconnect/backoff on broker failure) so a temporary Mosquitto restart on the Raspberry Pi never crashes the IHP HTTP server.
- Handle `SIGINT` / `SIGTERM` cleanly so background threads and DB pools shut down gracefully.
- Keep memory and CPU overhead reasonable for Raspberry Pi 4/5 (`aarch64-linux`). Do not add heavy frontend asset toolchains unless explicitly requested.
