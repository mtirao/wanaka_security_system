#pragma once

#include <stdbool.h>

#include "esp_err.h"
#include "wanaka_endpoints.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef void (*wanaka_mqtt_activity_cb_t)(void);

/**
 * @brief Start the Mosquitto MQTT client and subscribe to Wanaka Security's `info` topic.
 *
 * Uses CONFIG_WANAKA_MQTT_BROKER_URI (and optional username/password).
 * Automatically handles:
 *  - `discover` -> responds with `register` for EVERY endpoint in `wanaka_endpoints`
 *  - `arm` / `disarm` -> updates matching endpoints and publishes `ack` per UUID
 *  - `fire` / `silence` -> drives matching `SIREN` endpoints
 */
esp_err_t wanaka_mqtt_start(wanaka_mqtt_activity_cb_t on_activity);

/**
 * @brief Returns true when connected to the Mosquitto broker.
 */
bool wanaka_mqtt_is_connected(void);

/**
 * @brief Announce a newly attached endpoint (e.g. a Thread child sensor) if a
 *        discovery requestId is currently active on this node.
 */
esp_err_t wanaka_mqtt_announce_endpoint_if_discovering(const wanaka_endpoint_t *endpoint);

/**
 * @brief Publish a sensor alert event on MQTT topic `alert`:
 *        {"id":"<sensor_uuid>","message":"<message>"}
 */
esp_err_t wanaka_mqtt_publish_alert(const char *sensor_uuid, const char *message);

/**
 * @brief Publish a sensor warning event on MQTT topic `warn`:
 *        {"id":"<sensor_uuid>","message":"<message>"}
 */
esp_err_t wanaka_mqtt_publish_warn(const char *sensor_uuid, const char *message);

/**
 * @brief Publish a sensor failure event on MQTT topic `fail`:
 *        {"id":"<sensor_uuid>","message":"<message>"}
 */
esp_err_t wanaka_mqtt_publish_fail(const char *sensor_uuid, const char *message);

#ifdef __cplusplus
}
#endif
