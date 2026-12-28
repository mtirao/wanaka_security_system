# wanaka_security_apple (Universal SwiftUI App)

Native Apple client for **Wanaka Security** targeting **iOS 17+**, **iPadOS 17+**, and **macOS 14+**, connecting to the headless Rust + SQLite backend on your Raspberry Pi Zero 2 W via a user-configured Server URL over HTTP JSON and WebSocket.

## Architecture

- **`Packages/WanakaSecurityKit/`** — Swift 6 package containing:
  - `Models/Models.swift` — Strongly typed `Codable` + `Sendable` DTOs matching `/api/wanaka/*` and WebSocket `RealtimeEvent` payloads.
  - `Networking/APIClient.swift` — `actor` REST client with Bearer JWT auth, ISO-8601 fractional-second decoding, and `/health` connection testing.
  - `Networking/RealtimeClient.swift` — Reconnecting WebSocket client (`/api/wanaka/ws?token=<jwt>`) with 1s → 30s exponential backoff.
  - `Storage/KeychainStore.swift` — Keychain session persistence + `UserDefaults` Server URL storage.
- **`WanakaSecurity/`** — Universal SwiftUI app generated from `project.yml` via `xcodegen`:
  - Adaptive navigation: 5-tab `TabView` on iPhone, `NavigationSplitView` sidebar on iPad & macOS.
  - **Dashboard:** Armed/Alarm/Siren hero status, STAY/AWAY/CUSTOM/DISARM controls, live ESP32-C6 MQTT confirmation ACK tracker, and active red/amber sensor alerts with Acknowledge & Clear All.
  - **Zones & Sensors:** Zone/preset management, sensor type visual tile grid, and 3-hour MQTT Auto Configuration broadcast with live WebSocket updates as sensors register.
  - **Activity Log:** Sensor notice history and filterable system audit log (`INFO`, `WARN`, `ERROR`, `ALERT`).
  - **Users (Admin) & Account:** RBAC user creation/role/status/password management, contact profile editor, own password change, and Server URL switching.

## Build & Test

```bash
# Run WanakaSecurityKit unit tests
cd wanaka_security_apple/Packages/WanakaSecurityKit
swift test

# Regenerate Xcode project after adding/removing Swift files or editing project.yml
cd wanaka_security_apple
xcodegen generate

# Build for iOS Simulator (iPhone & iPad)
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project WanakaSecurity.xcodeproj \
  -scheme WanakaSecurity \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO build

# Build for macOS
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project WanakaSecurity.xcodeproj \
  -scheme WanakaSecurity \
  -destination 'platform=macOS' \
  -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO build
```
