# Wanaka Security

Home automation and security backend built in **Haskell**, designed to run on a **Raspberry Pi** and communicate with **ESP32-C6** edge sensors over **Mosquitto MQTT**.

## Architecture Overview

```
┌──────────────────────┐       MQTT (TCP/1883)       ┌────────────────────────┐
│   ESP32-C6 Sensors   │ ──────────────────────────► │   Mosquitto Broker     │
│ (Door, Window, PIR,  │ ◄────────────────────────── │ (Raspberry Pi / LAN)   │
│  Smoke, Relays, etc.)│   topics: alert/warn/info/  └───────────┬────────────┘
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
| **Web / API Framework** | **Haskell IHP** (migrating from Scotty) | Type-safe routing, controllers, JSON API, HSX views, and real-time updates |
| **Database** | **PostgreSQL** (migrating from SQLite3) | Strongly typed schema (`Application/Schema.sql`), UUID primary keys, enums, foreign keys, `LISTEN`/`NOTIFY` |
| **IoT Messaging** | **Mosquitto MQTT** (`net-mqtt`) | Lightweight pub/sub communication with ESP32-C6 sensor nodes |
| **Auth** | **JWT (HS256)** + password hashing | Bearer token authentication for `/api/wanaka/*` endpoints |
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
├── legacy_scotty/          # Archived pre-migration Scotty + SQLite3 reference
└── wanaka_security/        # Haskell IHP security & automation backend
    ├── README.md           # Detailed backend setup, API reference, MQTT & Pi deployment
    ├── flake.nix           # Nix / IHP / devenv build & dev shell definition
    ├── Application/        # IHP Schema.sql, helpers, MQTT worker, domain services
    ├── Config/             # IHP FrameworkConfig, env vars, custom WAI middleware
    └── Web/                # Controllers, routes, types, views (JSON API + Web UI)
```

## Quick Start

Prerequisites: [Determinate Nix](https://determinate.systems/) (or Nix with flakes enabled) and a local Mosquitto broker (`mosquitto`).

```bash
cd wanaka_security

# Start local PostgreSQL + IHP dev server
nix develop --impure --command devenv up
# or enter the dev shell:
nix develop --impure
```

See [wanaka_security/README.md](wanaka_security/README.md) for the full API specification, MQTT topic contract, environment variables, and Raspberry Pi deployment instructions.
