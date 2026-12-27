# Wanaka Sensor Firmware (ESP32-C6 / ESP-IDF)

ESP-IDF C firmware for **ESP32-C6** edge sensor nodes of the **Wanaka Security** system.

Supports **Wi-Fi STA** (auto-reconnect with backoff), **Mosquitto MQTT**, a **multi-endpoint registry**, and a **menuconfig-selectable IEEE 802.15.4 sub-sensor radio stack** so the exact same firmware can be flashed on different ESP32-C6 boards as:
- **Zigbee 3.0 Coordinator + IAS Zone CIE** (default — pairs off-the-shelf Zigbee 3.0 security sensors like **SONOFF SNZB-04PR2** for contact, tamper, and low-battery events),
- **Thread (OpenThread 802.15.4)** child-sensor UDP JSON bridge, or
- **Wi-Fi + Local GPIO only** (lightweight mode without 802.15.4).

- **Auto Configuration (`discover` -> `register`)** on `info` — announces every registered endpoint with its deterministic RFC 4122 UUIDv5 (derived from hardware EUI-64 + endpoint key, stable across reboots).
- **Arm / Disarm & Confirmation ACKs (`arm`/`disarm` -> `ack`)** on `info` — updates each targeted endpoint and replies with per-UUID confirmation.
- **Siren Control (`fire`/`silence`)** on `info` — drives the attached buzzer/siren (PWM piezo or digital relay).
- **Sensor Events (`alert`/`warn`/`fail`)** — publishes JSON payloads (`{"id":"<uuid>","message":"..."}`) for local GPIO inputs, the DevKit BOOT test button, Zigbee 3.0 IAS Zone sensors, and Thread child sensors.

## Project Layout

```text
wanaka_sensor/
├── CMakeLists.txt            # Top-level ESP-IDF project definition
├── partitions.csv            # 3 MB factory app partition table (fits 4 MB / 8 MB ESP32-C6 boards)
├── sdkconfig.defaults        # Default target (esp32c6), 4 MB flash, LED, MQTT & endpoint settings
└── main/
    ├── CMakeLists.txt        # Main component build registration
    ├── idf_component.yml     # Managed components (led_strip, mqtt, cjson, esp-zigbee-lib)
    ├── Kconfig.projbuild     # menuconfig options (Wi-Fi, MQTT, endpoints, siren, LED)
    ├── wanaka_endpoints.h/.c # Multi-endpoint registry (local GPIO + Zigbee + Thread + UUIDv5)
    ├── wanaka_wifi.h/.c      # Wi-Fi STA manager with non-blocking exponential backoff
    ├── wanaka_mqtt.h/.c      # Mosquitto MQTT client implementing Wanaka JSON protocol
    ├── wanaka_zigbee.h/.c    # Zigbee 3.0 Coordinator + IAS Zone CIE (SONOFF SNZB-04PR2, etc.)
    ├── wanaka_thread.h/.c    # OpenThread 802.15.4 stack + UDP JSON child-sensor bridge
    ├── buzzer_siren.h/.c     # Optional local buzzer/siren driver (LEDC PWM or digital GPIO)
    ├── status_led.h/.c       # WS2812 RMT status LED driver
    └── main.c                # Entrypoint orchestrating NVS, endpoints, Wi-Fi, MQTT & LED state
```

## Status LED Indicators

| Color / Pattern | Meaning |
|---|---|
| **Solid Green** | Both **Wi-Fi and MQTT** connected |
| **Solid Yellow** | Only **Wi-Fi or MQTT** connected (partial connectivity) |
| **Solid Red** | Neither Wi-Fi nor MQTT connected |
| **Brief White Flash** | MQTT registration / alert / command activity |

## Configure Wi-Fi, MQTT & Hardware (`menuconfig`)

Activate ESP-IDF first:

```bash
# If installed with Espressif Installation Manager (EIM):
source ~/.espressif/tools/activate_idf_v6.1.1.sh

# Or if cloned manually in ~/esp/esp-idf:
source ~/esp/esp-idf/export.sh
```

Configure your Wi-Fi SSID/password and Mosquitto broker URI (e.g. `mqtt://<your-mac-or-pi-ip>:1883`):

```bash
cd wanaka_sensor
idf.py menuconfig
# Navigate to: Wanaka Sensor Configuration
```

Key `menuconfig` sections:
- **Wi-Fi Configuration**: `WANAKA_WIFI_SSID`, `WANAKA_WIFI_PASSWORD`
- **MQTT Configuration**: `WANAKA_MQTT_BROKER_URI` (default `mqtt://wanaka.local:1883`), optional username/password
- **Node & Multi-Endpoint Configuration**:
  - `WANAKA_NODE_LOCATION` (default `"Living Room"`)
  - `WANAKA_MAX_ENDPOINTS` (default `16` — shared across local sensors, siren, and future Thread children)
  - `WANAKA_PRIMARY_SENSOR_*` (name, type: `DOOR`/`WINDOW`/`MOTION`/`SMOKE`, optional wired input GPIO)
  - `WANAKA_SIREN_*` (enable local `SIREN` endpoint, optional buzzer GPIO `-1` for LED-only or `0–30` for wired piezo/relay, PWM vs digital mode, frequency)
  - `WANAKA_TEST_BUTTON_GPIO` (default `9` = onboard DevKit **BOOT** button for instant test alerts)
- **IEEE 802.15.4 Sub-Sensor Radio (Zigbee / Thread)**:
  - `WANAKA_SUBNET_MODE`: select **Zigbee 3.0 Coordinator + IAS Zone** (default), **Thread (OpenThread)**, or **None (Wi-Fi + Local GPIO only)** — automatically selects `ZB_ENABLED` or `OPENTHREAD_ENABLED` plus `ESP_COEX_SW_COEXIST_ENABLE`
  - Zigbee options: `WANAKA_ZIGBEE_CHANNEL_MASK` (`0x07FFF800`), `WANAKA_ZIGBEE_MAX_CHILDREN` (`16`), `WANAKA_ZIGBEE_PERMIT_JOIN_ON_BOOT_SEC` (`180`), `WANAKA_ZIGBEE_PERMIT_JOIN_DISCOVER_SEC` (`180`)
  - Thread option: `WANAKA_THREAD_UDP_PORT` (`5684`)
- **Status LED Configuration**: `WANAKA_LED_GPIO` (`8`), `WANAKA_LED_COLOR_ORDER` (`RGB`/`GRB`), `WANAKA_LED_BRIGHTNESS` (`24`)

> **Security note:** `sdkconfig` is gitignored so your Wi-Fi credentials stay local and are never committed.

## Mosquitto MQTT Broker Configuration

By default on macOS (Homebrew), Mosquitto only listens on `127.0.0.1:1883`, which prevents ESP32-C6 boards on Wi-Fi from connecting (LED stays **Yellow**).

### macOS (Local Dev)

Add the following to `/opt/homebrew/etc/mosquitto/mosquitto.conf`:

```conf
listener 1883 0.0.0.0
allow_anonymous true
```

Restart Mosquitto and verify it is listening on all interfaces (`*:1883`):

```bash
brew services restart mosquitto
lsof -nP -iTCP:1883 -sTCP:LISTEN
```

*(If macOS Firewall is enabled in **System Settings → Network → Firewall**, allow incoming connections for `mosquitto`.)*

Watch live MQTT traffic from the ESP32-C6 and `wanaka_security`:

```bash
mosquitto_sub -h <your-mac-lan-ip> -p 1883 -t '#' -v
```

### Optional: Username / Password Authentication

```bash
/opt/homebrew/sbin/mosquitto_passwd -c /opt/homebrew/etc/mosquitto/passwd esp32
/opt/homebrew/sbin/mosquitto_passwd /opt/homebrew/etc/mosquitto/passwd wanaka
```

Update `/opt/homebrew/etc/mosquitto/mosquitto.conf`:

```conf
listener 1883 0.0.0.0
allow_anonymous false
password_file /opt/homebrew/etc/mosquitto/passwd
```

Then restart Mosquitto, set the ESP32 credentials in `idf.py menuconfig` (**Wanaka Sensor Configuration → MQTT Configuration**), and pass `MQTT_BROKER_URI="mqtt://wanaka:<password>@localhost:1883"` to `wanaka_security`.

### Raspberry Pi

Use [deploy/raspberrypi/mosquitto-wanaka.conf](../deploy/raspberrypi/mosquitto-wanaka.conf) (installed to `/etc/mosquitto/conf.d/wanaka.conf`).

## Build, Flash & Monitor

Activate ESP-IDF and find your board's USB serial port:

```bash
source ~/.espressif/tools/activate_idf_v6.1.1.sh
ls /dev/cu.usb*
```

Build, flash, and open the serial monitor (press `Ctrl+]` to exit monitor):

```bash
cd wanaka_sensor
idf.py build
idf.py -p /dev/cu.usbmodem11401 flash monitor
```

*(Note: only run `idf.py set-target esp32c6` on a brand-new checkout — it resets `sdkconfig` and clears your saved Wi-Fi/MQTT credentials. If the port number changes when reconnecting USB, update `-p /dev/cu.usbmodemXXXX` and `.vscode/settings.json`'s `idf.port`.)*

### Expected Boot Logs (Zigbee 3.0 Coordinator Mode)

```text
I (xxx) wanaka_sensor: Registered 2 local endpoint(s) (..., 802.15.4='Zigbee 3.0 Coordinator + IAS Zone')
I (xxx) wanaka_wifi: Wi-Fi connected! IP=192.168.x.x
I (xxx) wanaka_mqtt: Connected to Mosquitto broker (mqtt://192.168.x.x:1883)
I (xxx) wanaka_sensor: Status LED -> GREEN (wifi=1, mqtt=1)
I (xxx) wanaka_zigbee: Zigbee 3.0 network formed (PAN=0x...., channel=..)
I (xxx) wanaka_zigbee: Zigbee network OPEN for pairing (180 seconds) — put SNZB-04PR2 in pairing mode now
```

*(If Green and Red appear swapped on a different ESP32-C6 board, toggle `WANAKA_LED_COLOR_ORDER` between `RGB` and `GRB` in `idf.py menuconfig` → **Status LED Configuration**.)*

## End-to-End Test with `wanaka_security`

1. Make sure **Mosquitto** is listening on `0.0.0.0:1883` and **`wanaka_security`** is running.
2. Flash and monitor `wanaka_sensor` — once connected to both Wi-Fi and Mosquitto, the LED turns **solid Green** and serial logs the node's deterministic UUIDs for its local sensor and siren.
3. Open `wanaka_security` -> **`/zones`** -> click **Auto Configuration**:
   - The ESP32-C6 receives `{"action":"discover","requestId":"..."}` on `info`, flashes **White**, and automatically publishes `{"action":"register",...}` for **every** endpoint in its registry (e.g. both *Front Door Sensor* and *Node Siren*).
   - Both sensors appear automatically in `/zones`.
4. Assign the sensor(s) to a Zone and click **Arm** on the Dashboard:
   - The ESP32-C6 receives `arm`, flashes **White**, and ACKs each matched UUID on `info`.
5. Press the **BOOT** button (`GPIO 9`) on the ESP32-C6:
   - The node publishes `{"id":"<primary-uuid>","message":"Test alert triggered via BOOT button"}` to `alert`.
   - `wanaka_security` flags the sensor **Red** on the Dashboard and broadcasts `{"action":"fire","sirens":["<siren-uuid>"],...}` on `info`.
   - The ESP32-C6 receives `fire` and activates the attached buzzer/siren (if wired).
6. Click **Disarm** on the Dashboard:
   - `wanaka_security` sends `silence` + `disarm`; the ESP32-C6 stops the siren and ACKs disarm.

## Pairing Zigbee 3.0 IAS Zone Sensors (e.g. SONOFF SNZB-04PR2)

With `WANAKA_SUBNET_MODE = Zigbee 3.0 Coordinator + IAS Zone` (the default):

1. Flash and boot the ESP32-C6. It forms a Zigbee 3.0 network and opens **Permit Join** automatically for `180 s` (and clicking **Auto Configuration** in `wanaka_security` `/zones` also re-opens Permit Join for `180 s`).
2. Hold the pairing button on the **SONOFF SNZB-04PR2** for ~5 seconds until its LED blinks.
3. The ESP32-C6 automatically discovers the IAS Zone endpoint, binds `IAS Zone (0x0500)` + `PowerConfig (0x0001)`, writes `IAS_CIE_Address`, answers `ZoneEnrollRequest`, reads `ModelIdentifier` (`SNZB-04PR2`) and `ZoneType`, registers it into `wanaka_endpoints` with a stable UUIDv5 derived from its 64-bit IEEE address, and announces it to `wanaka_security`.
4. Events map automatically to Wanaka MQTT topics:
   - **Contact opened / Alarm1 / Alarm2** → `alert`
   - **Tamper switch / Trouble fault** → `fail`
   - **Battery low (IAS flag or ≤ 15%)** → `warn`

## Switching an ESP32-C6 Node to Thread (OpenThread)

To flash another ESP32-C6 board for Thread child sensors instead of Zigbee:

1. Run `idf.py menuconfig` → **Wanaka Sensor Configuration → IEEE 802.15.4 Sub-Sensor Radio → Thread (OpenThread 802.15.4 child sensor bridge)**.
2. Build and flash — the ESP32-C6 starts OpenThread on its native 802.15.4 radio and listens on UDP port `5684` (`CONFIG_WANAKA_THREAD_UDP_PORT`) for Thread child JSON datagrams:
   ```json
   {"eui64":"0102030405060708","ep":0,"event":"register","name":"Patio Window","type":"WINDOW","location":"Backyard"}
   {"eui64":"0102030405060708","ep":0,"event":"alert","message":"Patio Window opened"}
   {"eui64":"0102030405060708","ep":0,"event":"warn","message":"Battery low (14%)"}
   {"eui64":"0102030405060708","ep":0,"event":"fail","message":"Tamper detected"}
   ```
   Arm/disarm and siren commands from `wanaka_security` are relayed back over Thread IPv6 UDP (`{"action":"arm"|"disarm"|"fire"|"silence","ep":0}`).

## Adding More Sensors

`wanaka_endpoints` is transport-agnostic (`WANAKA_TRANSPORT_LOCAL_GPIO`, `WANAKA_TRANSPORT_ZIGBEE_DEVICE`, and `WANAKA_TRANSPORT_THREAD_CHILD`). Every endpoint gets its own persistent RFC 4122 UUIDv5 and is automatically included in `discover`/`register`, `arm`/`disarm`/`ack`, and `fire`/`silence` (up to `CONFIG_WANAKA_MAX_ENDPOINTS`, default `16`, max `32` per ESP32-C6).

### 1. Multiple Local GPIO Sensors on the Same ESP32-C6

Register each extra sensor inside `register_local_endpoints()` in `main/main.c` with a **unique `endpoint_key`**:

```c
static char s_window_uuid[WANAKA_UUID_STR_LEN] = {0};
static char s_motion_uuid[WANAKA_UUID_STR_LEN] = {0};

wanaka_endpoint_config_t window_cfg = {
    .endpoint_key = "local:window1",         // unique key -> unique stable UUID
    .name         = "Living Room Window",
    .location     = CONFIG_WANAKA_NODE_LOCATION,
    .type         = WANAKA_SENSOR_WINDOW,    // DOOR | WINDOW | MOTION | SMOKE | SIREN
    .transport    = WANAKA_TRANSPORT_LOCAL_GPIO,
    .gpio_num     = 4,                       // GPIO wired to reed switch
};
ESP_ERROR_CHECK(wanaka_endpoints_register(&window_cfg, s_window_uuid));
configure_input_gpio(4);

wanaka_endpoint_config_t motion_cfg = {
    .endpoint_key = "local:motion1",
    .name         = "Hallway PIR",
    .location     = "Hallway",
    .type         = WANAKA_SENSOR_MOTION,
    .transport    = WANAKA_TRANSPORT_LOCAL_GPIO,
    .gpio_num     = 5,                       // GPIO wired to PIR output
};
ESP_ERROR_CHECK(wanaka_endpoints_register(&motion_cfg, s_motion_uuid));
configure_input_gpio(5);
```

Publish sensor events using that endpoint's UUID:

```c
wanaka_mqtt_publish_alert(s_window_uuid, "Living Room Window opened");
// Also available: wanaka_mqtt_publish_warn(...) and wanaka_mqtt_publish_fail(...)
```

### 2. Thread Child Sensors Attached to This ESP32-C6

Register each discovered Thread child using its 8-byte IEEE 802.15.4 EUI-64:

```c
char child_uuid[WANAKA_UUID_STR_LEN];
wanaka_endpoints_register_thread_child(
    child_eui64,        // 8-byte IEEE 802.15.4 EUI-64 of the Thread child
    0,                  // sub-endpoint index (0, 1, ... for multi-sensor Thread children)
    "Patio Window",
    "Backyard",
    WANAKA_SENSOR_WINDOW,
    thread_arm_cb,      // forwards arm/disarm over Thread
    NULL,               // or thread_siren_cb for a Thread siren
    thread_ctx,
    child_uuid
);

// If Auto Configuration is currently active (3-hour window), announce it immediately:
wanaka_endpoint_t ep;
if (wanaka_endpoints_find_by_uuid(child_uuid, &ep)) {
    wanaka_mqtt_announce_endpoint_if_discovering(&ep);
}
```

### 3. Additional Physical ESP32-C6 Boards

No code changes needed:

1. Run `idf.py menuconfig` → **Wanaka Sensor Configuration → Node & Multi-Endpoint Configuration** and set the room's location, sensor name, and sensor type.
2. Flash the new ESP32-C6 — each chip's factory EUI-64 automatically produces distinct UUIDs.
3. Click **Auto Configuration** in `wanaka_security` (`/zones`) to register all endpoints on the new board.
