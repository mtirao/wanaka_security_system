#pragma once

#include <stdbool.h>

#include "esp_err.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef void (*wanaka_wifi_state_cb_t)(bool connected);

/**
 * @brief Initialize and start Wi-Fi STA mode with automatic reconnect backoff.
 *
 * Uses CONFIG_WANAKA_WIFI_SSID and CONFIG_WANAKA_WIFI_PASSWORD.
 * If SSID is empty, logs a warning and returns ESP_ERR_INVALID_STATE cleanly.
 */
esp_err_t wanaka_wifi_start(wanaka_wifi_state_cb_t on_state_change);

/**
 * @brief Returns true when Wi-Fi STA is associated and has an IPv4 address.
 */
bool wanaka_wifi_is_connected(void);

#ifdef __cplusplus
}
#endif
