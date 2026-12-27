#include "wanaka_mqtt.h"
#include "wanaka_zigbee.h"

#include <ctype.h>
#include <stdlib.h>
#include <string.h>

#include "cJSON.h"
#include "esp_log.h"
#include "mqtt_client.h"
#include "sdkconfig.h"

static const char *TAG = "wanaka_mqtt";

#define WANAKA_MQTT_MAX_PAYLOAD_LEN 4096

static esp_mqtt_client_handle_t s_client = NULL;
static volatile bool s_connected = false;
static wanaka_mqtt_activity_cb_t s_activity_cb = NULL;

/* Cached active discovery requestId so dynamically attached Thread children
 * can announce themselves during the 3-hour discovery window. */
static char s_active_discovery_req_id[WANAKA_UUID_STR_LEN] = {0};

/* Reassembly buffer for fragmented incoming MQTT messages */
static char *s_rx_buf = NULL;
static size_t s_rx_total = 0;
static char s_rx_topic[64] = {0};

static void notify_activity(void)
{
    if (s_activity_cb) {
        s_activity_cb();
    }
}

static bool str_equals_nocase(const char *a, const char *b)
{
    if (!a || !b) {
        return false;
    }
    while (*a && *b) {
        if (tolower((unsigned char)*a) != tolower((unsigned char)*b)) {
            return false;
        }
        a++;
        b++;
    }
    return *a == '\0' && *b == '\0';
}

static esp_err_t publish_json(const char *topic, cJSON *root, int qos)
{
    if (!s_client || !s_connected || !topic || !root) {
        return ESP_ERR_INVALID_STATE;
    }

    char *rendered = cJSON_PrintUnformatted(root);
    if (!rendered) {
        return ESP_ERR_NO_MEM;
    }

    int msg_id = esp_mqtt_client_publish(s_client, topic, rendered, 0, qos, 0);
    if (msg_id < 0) {
        ESP_LOGE(TAG, "Failed to publish to topic '%s': %s", topic, rendered);
        free(rendered);
        return ESP_FAIL;
    }

    ESP_LOGI(TAG, "Published [%s] (msg_id=%d): %s", topic, msg_id, rendered);
    free(rendered);
    notify_activity();
    return ESP_OK;
}

static esp_err_t publish_endpoint_registration(const wanaka_endpoint_t *ep, const char *request_id)
{
    cJSON *root = cJSON_CreateObject();
    if (!root) {
        return ESP_ERR_NO_MEM;
    }

    cJSON_AddStringToObject(root, "action", "register");
    cJSON_AddStringToObject(root, "requestId", request_id);
    cJSON_AddStringToObject(root, "id", ep->uuid);
    cJSON_AddStringToObject(root, "name", ep->name);
    cJSON_AddStringToObject(root, "type", wanaka_sensor_type_to_str(ep->type));
    cJSON_AddStringToObject(root, "location", ep->location);
    cJSON_AddStringToObject(root, "status", wanaka_sensor_status_to_str(ep->status));

    esp_err_t err = publish_json("info", root, 1);
    cJSON_Delete(root);
    return err;
}

typedef struct {
    const char *request_id;
    size_t sent_count;
} discover_visitor_ctx_t;

static void register_endpoint_visitor(const wanaka_endpoint_t *ep, void *ctx)
{
    discover_visitor_ctx_t *dctx = (discover_visitor_ctx_t *)ctx;
    if (publish_endpoint_registration(ep, dctx->request_id) == ESP_OK) {
        dctx->sent_count++;
    }
}

static void handle_discover_command(const cJSON *root)
{
    const cJSON *req_id_item = cJSON_GetObjectItemCaseSensitive(root, "requestId");
    if (!cJSON_IsString(req_id_item) || !req_id_item->valuestring || req_id_item->valuestring[0] == '\0') {
        ESP_LOGW(TAG, "Ignoring 'discover' message without valid requestId");
        return;
    }

    const char *request_id = req_id_item->valuestring;
    strncpy(s_active_discovery_req_id, request_id, sizeof(s_active_discovery_req_id) - 1);
    s_active_discovery_req_id[sizeof(s_active_discovery_req_id) - 1] = '\0';

    ESP_LOGI(TAG, "Received discovery broadcast (requestId=%s); registering %u endpoint(s)...",
             request_id, (unsigned)wanaka_endpoints_count());

    discover_visitor_ctx_t ctx = {
        .request_id = request_id,
        .sent_count = 0,
    };
    wanaka_endpoints_foreach(register_endpoint_visitor, &ctx);

    ESP_LOGI(TAG, "Auto Configuration replied for %u endpoint(s)", (unsigned)ctx.sent_count);

#ifdef CONFIG_WANAKA_SUBNET_ZIGBEE
    /* Also open Zigbee pairing window so sensors like SONOFF SNZB-04PR2 can join during discovery */
    wanaka_zigbee_permit_join(CONFIG_WANAKA_ZIGBEE_PERMIT_JOIN_DISCOVER_SEC);
#endif
}

static esp_err_t publish_ack(const char *request_id, const char *sensor_uuid, bool ok, const char *error_msg)
{
    cJSON *root = cJSON_CreateObject();
    if (!root) {
        return ESP_ERR_NO_MEM;
    }

    cJSON_AddStringToObject(root, "action", "ack");
    cJSON_AddStringToObject(root, "requestId", request_id);
    cJSON_AddStringToObject(root, "id", sensor_uuid);
    cJSON_AddStringToObject(root, "status", ok ? "ok" : "error");
    if (!ok && error_msg && error_msg[0] != '\0') {
        cJSON_AddStringToObject(root, "error", error_msg);
    }

    esp_err_t err = publish_json("info", root, 1);
    cJSON_Delete(root);
    return err;
}

static void handle_arm_disarm_command(const cJSON *root, bool is_arm)
{
    const cJSON *req_id_item = cJSON_GetObjectItemCaseSensitive(root, "requestId");
    const cJSON *sensors_item = cJSON_GetObjectItemCaseSensitive(root, "sensors");
    const cJSON *mode_item = cJSON_GetObjectItemCaseSensitive(root, "mode");

    if (!cJSON_IsString(req_id_item) || !req_id_item->valuestring || !cJSON_IsArray(sensors_item)) {
        ESP_LOGW(TAG, "Ignoring malformed '%s' command (missing requestId or sensors array)",
                 is_arm ? "arm" : "disarm");
        return;
    }

    const char *request_id = req_id_item->valuestring;
    const char *mode_str = (cJSON_IsString(mode_item) && mode_item->valuestring)
                               ? mode_item->valuestring
                               : (is_arm ? "ARMED" : "DISARMED");

    ESP_LOGI(TAG, "Received '%s' command (mode=%s, requestId=%s)",
             is_arm ? "arm" : "disarm", mode_str, request_id);

    if (!is_arm) {
        wanaka_endpoints_silence_all_sirens();
    }

    const cJSON *sensor_uuid_item = NULL;
    cJSON_ArrayForEach(sensor_uuid_item, sensors_item) {
        if (!cJSON_IsString(sensor_uuid_item) || !sensor_uuid_item->valuestring) {
            continue;
        }
        const char *uuid = sensor_uuid_item->valuestring;
        if (!wanaka_endpoints_find_by_uuid(uuid, NULL)) {
            continue; /* Targeted at another ESP32-C6 node */
        }

        char err_buf[96] = {0};
        esp_err_t err = wanaka_endpoints_set_armed(uuid, is_arm, err_buf, sizeof(err_buf));
        if (err == ESP_OK) {
            publish_ack(request_id, uuid, true, NULL);
        } else {
            const char *reason = (err_buf[0] != '\0') ? err_buf : esp_err_to_name(err);
            publish_ack(request_id, uuid, false, reason);
        }
    }
}

static void handle_siren_command(const cJSON *root, bool fire)
{
    const cJSON *sirens_item = cJSON_GetObjectItemCaseSensitive(root, "sirens");
    if (!cJSON_IsArray(sirens_item)) {
        ESP_LOGW(TAG, "Ignoring '%s' command without sirens array", fire ? "fire" : "silence");
        return;
    }

    const cJSON *siren_uuid_item = NULL;
    cJSON_ArrayForEach(siren_uuid_item, sirens_item) {
        if (!cJSON_IsString(siren_uuid_item) || !siren_uuid_item->valuestring) {
            continue;
        }
        const char *uuid = siren_uuid_item->valuestring;
        wanaka_endpoint_t ep;
        if (wanaka_endpoints_find_by_uuid(uuid, &ep) && ep.type == WANAKA_SENSOR_SIREN) {
            wanaka_endpoints_set_siren(uuid, fire);
            notify_activity();
        }
    }
}

static void handle_info_payload(const char *payload, size_t len)
{
    cJSON *root = cJSON_ParseWithLength(payload, len);
    if (!root || !cJSON_IsObject(root)) {
        cJSON_Delete(root);
        return;
    }

    const cJSON *action_item = cJSON_GetObjectItemCaseSensitive(root, "action");
    if (cJSON_IsString(action_item) && action_item->valuestring) {
        const char *action = action_item->valuestring;

        if (str_equals_nocase(action, "discover")) {
            handle_discover_command(root);
        } else if (str_equals_nocase(action, "arm")) {
            handle_arm_disarm_command(root, true);
        } else if (str_equals_nocase(action, "disarm")) {
            handle_arm_disarm_command(root, false);
        } else if (str_equals_nocase(action, "fire")) {
            handle_siren_command(root, true);
        } else if (str_equals_nocase(action, "silence")) {
            handle_siren_command(root, false);
        } else if (str_equals_nocase(action, "register") || str_equals_nocase(action, "ack")) {
            /* Ignore echoed sensor registrations / acknowledgements on shared `info` topic */
        } else {
            ESP_LOGD(TAG, "Unhandled action on 'info': %s", action);
        }
    }

    cJSON_Delete(root);
}

static void reset_rx_buffer(void)
{
    if (s_rx_buf) {
        free(s_rx_buf);
        s_rx_buf = NULL;
    }
    s_rx_total = 0;
    s_rx_topic[0] = '\0';
}

static void mqtt_event_handler(void *handler_args, esp_event_base_t base, int32_t event_id, void *event_data)
{
    (void)handler_args;
    (void)base;

    esp_mqtt_event_handle_t event = (esp_mqtt_event_handle_t)event_data;

    switch ((esp_mqtt_event_id_t)event_id) {
        case MQTT_EVENT_CONNECTED:
            s_connected = true;
            ESP_LOGI(TAG, "Connected to Mosquitto broker (%s)", CONFIG_WANAKA_MQTT_BROKER_URI);
            int sub_id = esp_mqtt_client_subscribe(s_client, "info", 1);
            ESP_LOGI(TAG, "Subscribed to topic 'info' (msg_id=%d)", sub_id);
            notify_activity();
            break;

        case MQTT_EVENT_DISCONNECTED:
            s_connected = false;
            reset_rx_buffer();
            ESP_LOGW(TAG, "Disconnected from Mosquitto broker; will auto-reconnect");
            break;

        case MQTT_EVENT_DATA: {
            if (event->current_data_offset == 0) {
                reset_rx_buffer();
                if (event->topic && event->topic_len > 0) {
                    size_t tlen = (size_t)event->topic_len < sizeof(s_rx_topic) - 1
                                      ? (size_t)event->topic_len
                                      : sizeof(s_rx_topic) - 1;
                    memcpy(s_rx_topic, event->topic, tlen);
                    s_rx_topic[tlen] = '\0';
                }

                if (event->total_data_len <= 0 || event->total_data_len > WANAKA_MQTT_MAX_PAYLOAD_LEN) {
                    ESP_LOGW(TAG, "Skipping MQTT payload of invalid length %d on topic '%s'",
                             event->total_data_len, s_rx_topic);
                    break;
                }

                /* Fast path: unfragmented single-packet payload */
                if (event->data_len == event->total_data_len) {
                    if (strcmp(s_rx_topic, "info") == 0) {
                        handle_info_payload(event->data, (size_t)event->data_len);
                    }
                    break;
                }

                s_rx_buf = (char *)malloc((size_t)event->total_data_len + 1);
                if (!s_rx_buf) {
                    ESP_LOGE(TAG, "Out of memory allocating %d-byte MQTT buffer", event->total_data_len);
                    break;
                }
                s_rx_total = (size_t)event->total_data_len;
            }

            if (s_rx_buf && event->data && event->data_len > 0) {
                size_t offset = (size_t)event->current_data_offset;
                size_t chunk = (size_t)event->data_len;
                if (offset + chunk <= s_rx_total) {
                    memcpy(s_rx_buf + offset, event->data, chunk);
                }
                if (offset + chunk >= s_rx_total) {
                    s_rx_buf[s_rx_total] = '\0';
                    if (strcmp(s_rx_topic, "info") == 0) {
                        handle_info_payload(s_rx_buf, s_rx_total);
                    }
                    reset_rx_buffer();
                }
            }
            break;
        }

        case MQTT_EVENT_ERROR:
            ESP_LOGE(TAG, "MQTT transport/protocol error");
            break;

        default:
            break;
    }
}

esp_err_t wanaka_mqtt_start(wanaka_mqtt_activity_cb_t on_activity)
{
    if (s_client) {
        return ESP_OK;
    }

    s_activity_cb = on_activity;

    if (strlen(CONFIG_WANAKA_MQTT_BROKER_URI) == 0) {
        ESP_LOGW(TAG, "CONFIG_WANAKA_MQTT_BROKER_URI is empty; MQTT disabled");
        return ESP_ERR_INVALID_STATE;
    }

    esp_mqtt_client_config_t mqtt_cfg = {
        .broker = {
            .address = {
                .uri = CONFIG_WANAKA_MQTT_BROKER_URI,
            },
        },
        .network = {
            .disable_auto_reconnect = false,
            .reconnect_timeout_ms = 5000,
        },
    };

    if (strlen(CONFIG_WANAKA_MQTT_USERNAME) > 0) {
        mqtt_cfg.credentials.username = CONFIG_WANAKA_MQTT_USERNAME;
    }
    if (strlen(CONFIG_WANAKA_MQTT_PASSWORD) > 0) {
        mqtt_cfg.credentials.authentication.password = CONFIG_WANAKA_MQTT_PASSWORD;
    }

    s_client = esp_mqtt_client_init(&mqtt_cfg);
    if (!s_client) {
        return ESP_ERR_NO_MEM;
    }

    esp_err_t err = esp_mqtt_client_register_event(s_client, ESP_EVENT_ANY_ID, mqtt_event_handler, NULL);
    if (err != ESP_OK) {
        return err;
    }

    ESP_LOGI(TAG, "Starting MQTT client for broker: %s", CONFIG_WANAKA_MQTT_BROKER_URI);
    return esp_mqtt_client_start(s_client);
}

bool wanaka_mqtt_is_connected(void)
{
    return s_connected;
}

esp_err_t wanaka_mqtt_announce_endpoint_if_discovering(const wanaka_endpoint_t *endpoint)
{
    if (!endpoint || s_active_discovery_req_id[0] == '\0' || !s_connected) {
        return ESP_ERR_INVALID_STATE;
    }
    return publish_endpoint_registration(endpoint, s_active_discovery_req_id);
}

static esp_err_t publish_sensor_event(const char *topic, const char *sensor_uuid, const char *message)
{
    if (!sensor_uuid || sensor_uuid[0] == '\0') {
        return ESP_ERR_INVALID_ARG;
    }

    cJSON *root = cJSON_CreateObject();
    if (!root) {
        return ESP_ERR_NO_MEM;
    }

    cJSON_AddStringToObject(root, "id", sensor_uuid);
    if (message && message[0] != '\0') {
        cJSON_AddStringToObject(root, "message", message);
    }

    esp_err_t err = publish_json(topic, root, 1);
    cJSON_Delete(root);
    return err;
}

esp_err_t wanaka_mqtt_publish_alert(const char *sensor_uuid, const char *message)
{
    return publish_sensor_event("alert", sensor_uuid, message);
}

esp_err_t wanaka_mqtt_publish_warn(const char *sensor_uuid, const char *message)
{
    return publish_sensor_event("warn", sensor_uuid, message);
}

esp_err_t wanaka_mqtt_publish_fail(const char *sensor_uuid, const char *message)
{
    return publish_sensor_event("fail", sensor_uuid, message);
}
