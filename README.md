# Wanaka Security

Home automation and security system with a lightweight headless **Rust + SQLite** backend running on a **Raspberry Pi Zero 2 W**, communicating with **ESP32-C6** edge sensors over **Mosquitto MQTT**, and controlled by native **Apple (iOS/iPadOS/macOS)** and **Android** apps over HTTP JSON + WebSocket/SSE.

## Architecture Overview

```text
┌──────────────────────────┐     MQTT (TCP/1883)     ┌──────────────────────────┐
│     ESP32-C6 Sensors     │ ──────────────────────► │     Mosquitto Broker     │
│ (Door, Window, PIR,      │ ◄────────────────────── │ (Raspberry Pi Zero 2 W)  │
│  Smoke, Siren, Zigbee,   │   alert/warn/fail/info  └────────────┬─────────────┘
│  OpenThread)             │                                      │ rumqttc
└──────────────────────────┘                                      ▼
                                                     ┌──────────────────────────┐
┌──────────────────────────┐  HTTP JSON + WS / SSE   │     wanaka_security      │
│  Native Client Apps      │ ◄─────────────────────► │     (Rust / Axum)        │
│  • Apple (SwiftUI)       │   JWT (HS256) + RBAC    └────────────┬─────────────┘
│  • Android (Compose M3)  │                                      │ sqlx (WAL)
└──────────────────────────┘                                      ▼
                                                     ┌──────────────────────────┐
                                                     │   SQLite (Embedded)      │
                                                     │  wanaka.db (WAL mode)    │
                                                     └──────────────────────────┘
```

### Tech Stack

| Layer | Technology | Purpose |
|---|---|---|
| **Backend API & Live Stream** | **Rust (`axum` + `tokio`)** | Headless JWT + RBAC JSON API (`/api/wanaka/*`) + real-time **SSE** (`/api/wanaka/events/stream`) and **WebSocket** (`/api/wanaka/ws`) push |
| **Database** | **SQLite** (`sqlx`, bundled, WAL mode) | Embedded zero-daemon persistence (`migrations/0001_initial.sql`), UUID primary keys, enforced foreign keys, low RAM & SD-card friendly |
| **IoT Messaging** | **Mosquitto MQTT** (`rumqttc`) | Lightweight pub/sub with ESP32-C6 sensors (`alert`/`warn`/`fail` events, Siren `fire`/`silence`, 3-hour Auto Configuration, 10-minute Arm/Disarm ACK confirmation) |
| **Authentication** | **Argon2id** + **JWT (HS256)** | Salted password hashing (19 MiB tuned for Pi Zero 2 W) + Bearer JWT + RBAC (`ADMIN`, `OPERATOR`, `VIEWER`) |
| **Target Backend Hardware** | **Raspberry Pi Zero 2 W** (64-bit ARM64, 512 MB RAM) | Single ~6 MB Rust binary + Mosquitto (~30 MB RAM total) |
| **Native UI Clients** *(Phase 2)* | **Apple SwiftUI** (iOS/iPadOS/macOS) & **Android Jetpack Compose (M3)** | Separate client apps connecting via user-configured Server URL (LAN, Tailscale, or reverse proxy) |

## Repository Structure

```text
.
├── README.md               # Repository overview (this file)
├── CLAUDE.md               # Claude Code / AI assistant project guidelines
├── AGENTS.md               # Universal agent workflow, conventions & architecture rules
├── deploy/raspberrypi/     # Raspberry Pi Zero 2 W installer, systemd unit, Mosquitto config & updater
├── wanaka_security/        # Headless Rust + SQLite + Mosquitto MQTT backend
│   ├── Cargo.toml
│   ├── migrations/         # Embedded SQLite migrations (single source of truth)
│   ├── src/                # Axum REST/WS/SSE API, Argon2/JWT RBAC, arming engine, rumqttc MQTT worker
│   └── tests/              # End-to-end integration tests (in-memory SQLite + mock MQTT)
├── wanaka_security_apple/  # Universal SwiftUI Apple app (iOS 17+, iPadOS, macOS 14+) + WanakaSecurityKit
├── wanaka_security_android/# Native Android app (Jetpack Compose Material 3, phone & tablet) + :core
├── wanaka_sensor/          # Production ESP32-C6 sensor firmware (C / ESP-IDF + Zigbee/Thread/Wi-Fi)
├── wanaka_sensor_swift/    # ESP32-C6 firmware experiment (Embedded Swift / ESP-IDF)
├── wanaka_sensor_rust/     # ESP32-C6 firmware experiment (Rust / esp-hal no_std)
├── legacy_ihp/             # Archived Haskell IHP + PostgreSQL + Web UI implementation
└── legacy_scotty/          # Archived original Haskell Scotty + SQLite3 prototype
```

## Quick Start (Backend)

```bash
cd wanaka_security
cargo test          # Run integration tests (in-memory SQLite + mock MQTT)
cargo run           # Start local server on http://0.0.0.0:8000 (SQLite at ./data/wanaka.db)
```

See [wanaka_security/README.md](wanaka_security/README.md) for the full REST API, WebSocket/SSE stream, and MQTT protocol documentation, and [deploy/raspberrypi/README.md](deploy/raspberrypi/README.md) for Raspberry Pi Zero 2 W deployment instructions.
