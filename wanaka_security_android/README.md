# wanaka_security_android (Jetpack Compose Material 3)

Native Android client for **Wanaka Security** targeting phones and tablets (**Android 8.0+ / API 26–35**), connecting to the headless Rust + SQLite backend on your Raspberry Pi Zero 2 W via a user-configured Server URL over HTTP JSON and WebSocket.

## Architecture

- **`:core`** (pure Kotlin JVM module):
  - `Models.kt` — `@Serializable` DTOs and tagged `RealtimeEvent` parser matching `/api/wanaka/*` and `/api/wanaka/ws`.
  - `ApiClient.kt` — OkHttp + `kotlinx.serialization` client with Bearer JWT auth and `/health` connection testing.
  - `RealtimeClient.kt` — Reconnecting OkHttp WebSocket client with 1s → 30s exponential backoff.
- **`:app`** (Jetpack Compose Material 3):
  - Adaptive Phone (`NavigationBar`) and Tablet (`NavigationRail` at `>= 600dp`) navigation shell.
  - Unified Wanaka Material 3 design system (`BrandEmerald`, `BrandSky`, `BrandGradient`, `SheetHeader`, `SheetSectionCard`, `SheetSwitchCard`, `SensorTypeGrid`).
  - Full coverage: Login + Server URL probe, Dashboard (STAY/AWAY/CUSTOM/DISARM, live MQTT confirmation ACK tracker, active notices), Zones, Sensors (3-hour Auto Configuration with copyable `requestId`), Activity Log, Admin Users & RBAC, and Account/Profile.

## Build & Verify

```bash
cd wanaka_security_android

# Run unit tests, Android Lint, and build debug APK
./gradlew :core:test :app:testDebugUnitTest :app:lintDebug :app:assembleDebug
```

> **Note:** When running on the Android Emulator against a backend running on your Mac (`localhost:8000`), use **`http://10.0.2.2:8000`** as the Server URL. On a physical Android phone on the same Wi-Fi, use your Pi's URL (e.g. `http://wanaka.local:8000` or `http://<pi-ip>:8000`).
