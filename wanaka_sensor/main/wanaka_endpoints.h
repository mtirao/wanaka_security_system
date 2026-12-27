#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "esp_err.h"

#ifdef __cplusplus
extern "C" {
#endif

#define WANAKA_UUID_STR_LEN      37
#define WANAKA_NAME_MAX_LEN      64
#define WANAKA_LOCATION_MAX_LEN  64

typedef enum {
    WANAKA_SENSOR_DOOR = 0,
    WANAKA_SENSOR_WINDOW,
    WANAKA_SENSOR_MOTION,
    WANAKA_SENSOR_SMOKE,
    WANAKA_SENSOR_SIREN,
} wanaka_sensor_type_t;

typedef enum {
    WANAKA_SENSOR_STATUS_ACTIVE = 0,
    WANAKA_SENSOR_STATUS_INACTIVE,
    WANAKA_SENSOR_STATUS_TRIGGERED,
    WANAKA_SENSOR_STATUS_MALFUNCTIONING,
} wanaka_sensor_status_t;

/**
 * Physical transport backing an endpoint hosted by this ESP32-C6 node.
 * A single ESP32-C6 can host multiple LOCAL_GPIO endpoints (e.g. door contact +
 * buzzer/siren) and multiple THREAD_CHILD endpoints bridged from Thread devices.
 */
typedef enum {
    WANAKA_TRANSPORT_LOCAL_GPIO = 0,
    WANAKA_TRANSPORT_ZIGBEE_DEVICE,
    WANAKA_TRANSPORT_THREAD_CHILD,
} wanaka_endpoint_transport_t;

typedef struct wanaka_endpoint wanaka_endpoint_t;

typedef esp_err_t (*wanaka_endpoint_arm_cb_t)(
    const wanaka_endpoint_t *endpoint,
    bool armed,
    char *err_buf,
    size_t err_buf_len,
    void *user_ctx
);

typedef esp_err_t (*wanaka_endpoint_siren_cb_t)(
    const wanaka_endpoint_t *endpoint,
    bool fire,
    void *user_ctx
);

struct wanaka_endpoint {
    char uuid[WANAKA_UUID_STR_LEN];
    char name[WANAKA_NAME_MAX_LEN];
    char location[WANAKA_LOCATION_MAX_LEN];
    wanaka_sensor_type_t type;
    wanaka_sensor_status_t status;
    wanaka_endpoint_transport_t transport;
    int gpio_num;                       /**< Local GPIO pin, or -1 if unused/wireless */
    uint8_t remote_eui64[8];            /**< Zigbee or Thread IEEE 802.15.4 EUI-64 */
    uint8_t remote_endpoint_id;         /**< Sub-endpoint index on Zigbee/Thread device */
    uint16_t zigbee_short_addr;         /**< Zigbee 16-bit NWK short address (if Zigbee) */
    bool armed;
    bool firing;                        /**< Relevant for WANAKA_SENSOR_SIREN */
    wanaka_endpoint_arm_cb_t on_arm;
    wanaka_endpoint_siren_cb_t on_siren;
    void *user_ctx;
};

typedef struct {
    const char *uuid_override;          /**< Optional explicit UUID; NULL = derive deterministically */
    const char *endpoint_key;           /**< Stable key for deterministic UUID (e.g. "local:door0") */
    const char *name;
    const char *location;
    wanaka_sensor_type_t type;
    wanaka_endpoint_transport_t transport;
    int gpio_num;
    uint8_t remote_eui64[8];
    uint8_t remote_endpoint_id;
    uint16_t zigbee_short_addr;
    wanaka_endpoint_arm_cb_t on_arm;
    wanaka_endpoint_siren_cb_t on_siren;
    void *user_ctx;
} wanaka_endpoint_config_t;

typedef void (*wanaka_endpoint_visitor_t)(const wanaka_endpoint_t *endpoint, void *ctx);

/**
 * @brief Initialize the multi-endpoint registry and read this ESP32-C6's hardware EUI-64.
 */
esp_err_t wanaka_endpoints_init(void);

/**
 * @brief Derive a deterministic RFC 4122 UUIDv5 from an 8-byte EUI-64 and an endpoint key.
 */
void wanaka_endpoints_make_uuid(const uint8_t eui64[8], const char *endpoint_key, char out_uuid[WANAKA_UUID_STR_LEN]);

/**
 * @brief Register (or update by UUID) a local or Thread-bridged endpoint.
 *
 * @param cfg Endpoint configuration.
 * @param out_uuid Optional buffer (size >= WANAKA_UUID_STR_LEN) receiving the assigned UUID.
 */
esp_err_t wanaka_endpoints_register(const wanaka_endpoint_config_t *cfg, char out_uuid[WANAKA_UUID_STR_LEN]);

/**
 * @brief Convenience helper for registering a Zigbee 3.0 sensor/actuator paired with this ESP32-C6.
 */
esp_err_t wanaka_endpoints_register_zigbee_device(
    const uint8_t ieee_addr[8],
    uint16_t short_addr,
    uint8_t zigbee_ep_id,
    const char *name,
    const char *location,
    wanaka_sensor_type_t type,
    wanaka_endpoint_arm_cb_t on_arm,
    wanaka_endpoint_siren_cb_t on_siren,
    void *user_ctx,
    char out_uuid[WANAKA_UUID_STR_LEN]
);

/**
 * @brief Convenience helper for registering a Thread child sensor attached to this ESP32-C6.
 */
esp_err_t wanaka_endpoints_register_thread_child(
    const uint8_t child_eui64[8],
    uint8_t thread_endpoint_id,
    const char *name,
    const char *location,
    wanaka_sensor_type_t type,
    wanaka_endpoint_arm_cb_t on_arm,
    wanaka_endpoint_siren_cb_t on_siren,
    void *user_ctx,
    char out_uuid[WANAKA_UUID_STR_LEN]
);

/**
 * @brief Unregister an endpoint by UUID (e.g. when a Thread child is removed).
 */
esp_err_t wanaka_endpoints_unregister(const char *uuid);

/**
 * @brief Return the number of currently registered endpoints.
 */
size_t wanaka_endpoints_count(void);

/**
 * @brief Look up a snapshot copy of an endpoint by UUID (case-insensitive).
 */
bool wanaka_endpoints_find_by_uuid(const char *uuid, wanaka_endpoint_t *out_copy);

/**
 * @brief Iterate over snapshot copies of all registered endpoints safely.
 */
void wanaka_endpoints_foreach(wanaka_endpoint_visitor_t visitor, void *ctx);

/**
 * @brief Apply an arm/disarm command to a registered endpoint (invokes endpoint callback if set).
 */
esp_err_t wanaka_endpoints_set_armed(const char *uuid, bool armed, char *err_buf, size_t err_buf_len);

/**
 * @brief Apply a siren fire/silence command to a registered SIREN endpoint.
 */
esp_err_t wanaka_endpoints_set_siren(const char *uuid, bool fire);

/**
 * @brief Silence all currently firing SIREN endpoints on this node.
 */
void wanaka_endpoints_silence_all_sirens(void);

/**
 * @brief True if at least one registered endpoint is currently armed.
 */
bool wanaka_endpoints_any_armed(void);

/**
 * @brief True if at least one registered SIREN endpoint is currently firing.
 */
bool wanaka_endpoints_any_siren_firing(void);

const char *wanaka_sensor_type_to_str(wanaka_sensor_type_t type);
const char *wanaka_sensor_status_to_str(wanaka_sensor_status_t status);
const char *wanaka_transport_to_str(wanaka_endpoint_transport_t transport);

#ifdef __cplusplus
}
#endif
