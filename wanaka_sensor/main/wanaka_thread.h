#pragma once

#include <stdbool.h>

#include "esp_err.h"

#ifdef __cplusplus
extern "C" {
#endif

/**
 * @brief Start the OpenThread 802.15.4 stack and UDP child-sensor bridge
 *        (when CONFIG_WANAKA_SUBNET_THREAD=y).
 *
 * Bridges Thread child sensors sending compact JSON datagrams on
 * CONFIG_WANAKA_THREAD_UDP_PORT into `wanaka_endpoints` and `wanaka_mqtt`,
 * and relays `arm`/`disarm` and `fire`/`silence` commands back over Thread IPv6.
 *
 * When CONFIG_WANAKA_SUBNET_THREAD is disabled, this is a safe no-op returning ESP_OK.
 */
esp_err_t wanaka_thread_start(void);

/**
 * @brief Returns true when the OpenThread stack has started.
 */
bool wanaka_thread_is_ready(void);

#ifdef __cplusplus
}
#endif
