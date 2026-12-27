#pragma once

#include <stdbool.h>
#include <stdint.h>

#include "esp_err.h"

#ifdef __cplusplus
extern "C" {
#endif

/**
 * @brief Start the Zigbee 3.0 Coordinator + IAS Zone CIE stack (when CONFIG_WANAKA_SUBNET_ZIGBEE=y).
 *
 * Forms/resumes a Zigbee 3.0 network on the ESP32-C6 native IEEE 802.15.4 radio,
 * commissions joining IAS Zone sensors (e.g. SONOFF SNZB-04PR2), registers them
 * into `wanaka_endpoints`, and forwards contact/tamper/battery events to `wanaka_mqtt`.
 *
 * When CONFIG_WANAKA_SUBNET_ZIGBEE is disabled, this is a safe no-op returning ESP_OK.
 */
esp_err_t wanaka_zigbee_start(void);

/**
 * @brief Open the Zigbee network for new sensor pairing (Permit Join).
 *
 * Called automatically when `wanaka_security` sends an MQTT `discover` broadcast
 * (Auto Configuration), as well as optionally on boot.
 *
 * @param duration_sec Permit-join duration in seconds (1..254, or 0 to close network).
 */
esp_err_t wanaka_zigbee_permit_join(uint8_t duration_sec);

/**
 * @brief Returns true when the Zigbee 3.0 Coordinator network is formed and running.
 */
bool wanaka_zigbee_is_ready(void);

#ifdef __cplusplus
}
#endif
