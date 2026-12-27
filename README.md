# Wanaka Security

Home automation and security backend built in **Haskell**, designed to run on a **Raspberry Pi** and communicate with **ESP32-C6** edge sensors over **Mosquitto MQTT**.

## Architecture Overview

```
┌──────────────────────┐       MQTT (TCP/1883)       ┌────────────────────────┐
│   ESP32-C6 Sensors   │ ──────────────────────────► │   Mosquitto Broker     │
│ (Door, Window, PIR,  │ ◄────────────────────────── │ (Raspberry Pi / LAN)   │
│  Smoke, Siren, etc.) │   topics: alert/warn/info/  └───────────┬────────────┘
└──────────────────────┘           fail                          │
                                                                 │ net-mqtt subscriber
                                                                 ▼
┌──────────────────────┐     HTTP / JSON (JWT)       ┌────────────────────────┐
│  Clients (Web / App) │ ◄─────────────────────────► │   wanaka_security      │
│  & IHP Admin / UI    │                             │   (Haskell IHP)        │
└──────────────────────┘                             └───────────┬────────────┘
                                                                 │
                                                                 ▼
                                                     ┌────────────────────────┐
                                                     │     PostgreSQL         │
                                                     │ (Zones, Sensors, Auth, │
                                                     │  Activities, Messages) │
                                                     └────────────────────────┘
```

### Tech Stack

| Layer | Technology | Purpose |
|---|---|---|
| **Web / API Framework** | **Haskell IHP** (migrated from Scotty) | Type-safe routing, controllers, JSON API, RBAC Web UI (Dashboard, Zones & Sensors, Users), and live arm/disarm polling |
| **Database** | **PostgreSQL** (migrated from SQLite3) | Strongly typed schema (`Application/Schema.sql`), UUID primary keys, enums, foreign keys, migrations |
| **IoT Messaging** | **Mosquitto MQTT** (`net-mqtt`) | Lightweight pub/sub with ESP32-C6 sensors (`alert`/`warn`/`fail` live Dashboard notices, Siren `fire`/`silence`, 3-hour Auto Configuration, and 10-minute Arm/Disarm ACK confirmation) |
| **Auth** | **JWT (HS256)** + **Cookie Sessions (RBAC)** | Bearer token auth for `/api/wanaka/*` and role-based (`ADMIN`, `OPERATOR`, `VIEWER`) session auth for the Web UI |
| **Build / Dev Environment** | **Nix Flakes + `devenv`** | Reproducible GHC, IHP, and PostgreSQL environment |
| **Target Deployment** | **Raspberry Pi 4 / 5 (64-bit ARM64)** | Local on-premise hub running IHP binary, PostgreSQL, and Mosquitto |

> **Why PostgreSQL instead of SQLite3?**
> Haskell IHP is built exclusively around PostgreSQL (schema code generation, `ModelContext`, migrations, and `AutoRefresh`/`LISTEN`/`NOTIFY`). While the legacy Scotty prototype used SQLite3 (`wanaka.db`), migrating to IHP transitions persistence to PostgreSQL while keeping Mosquitto MQTT as the ESP32-C6 transport layer.

## Repository Structure

```text
.
├── README.md               # Repository overview (this file)
├── CLAUDE.md               # Claude Code / AI assistant project guidelines
├── AGENTS.md               # Universal agent workflow, conventions & architecture rules
├── deploy/raspberrypi/     # Raspberry Pi OS 64-bit installer, systemd unit, Mosquitto config & updater
├── legacy_scotty/          # Archived pre-migration Scotty + SQLite3 reference
├── wanaka_sensor/          # ESP32-C6 sensor firmware (C / ESP-IDF)
├── wanaka_sensor_swift/    # ESP32-C6 sensor firmware experiment (Embedded Swift / ESP-IDF)
├── wanaka_sensor_rust/     # ESP32-C6 sensor firmware experiment (Rust / esp-hal no_std)
└── wanaka_security/        # Haskell IHP security & automation backend
    ├── README.md           # Detailed backend setup, API reference, MQTT & Pi deployment
    ├── flake.nix           # Nix / IHP / devenv build & dev shell definition
    ├── Application/        # IHP Schema.sql, helpers, MQTT worker, domain services
    ├── Config/             # IHP FrameworkConfig, env vars, custom WAI middleware
    └── Web/                # Controllers, routes, types, views (JSON API + Web UI)
```

## Quick Start

Prerequisites: [Determinate Nix](https://determinate.systems/) (or Nix with flakes enabled), PostgreSQL (`:5432`), and a local Mosquitto broker (`:1883`).

```bash
cd wanaka_security
./start
```

`./start` automatically initializes the `wanaka_security_ihp` database in local PostgreSQL (if `DATABASE_URL` is unset), builds the IHP server via Nix, connects to `mqtt://localhost:1883`, and serves on `http://localhost:8000` (override with `PORT=3000`, `DATABASE_URL`, `MQTT_BROKER_URI`, or `USE_DEVENV=1` if using `devenv up`).

See [wanaka_security/README.md](wanaka_security/README.md) for the full API specification, MQTT topic contract, and environment variables, and [deploy/raspberrypi/README.md](deploy/raspberrypi/README.md) for step-by-step Raspberry Pi 4/5 deployment instructions.
