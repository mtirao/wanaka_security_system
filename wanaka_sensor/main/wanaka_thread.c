#include "wanaka_thread.h"

#include "sdkconfig.h"

#ifndef CONFIG_WANAKA_SUBNET_THREAD

esp_err_t wanaka_thread_start(void)
{
    return ESP_OK;
}

bool wanaka_thread_is_ready(void)
{
    return false;
}

#else /* CONFIG_WANAKA_SUBNET_THREAD */

#include <ctype.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "cJSON.h"
#include "esp_event.h"
#include "esp_log.h"
#include "esp_netif.h"
#include "esp_openthread.h"
#include "esp_openthread_netif_glue.h"
#include "esp_openthread_types.h"
#include "esp_vfs_eventfd.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "lwip/sockets.h"

#include "wanaka_endpoints.h"
#include "wanaka_mqtt.h"

static const char *TAG = "wanaka_thread";

#define WANAKA_THREAD_BRIDGE_STACK 4096
#define WANAKA_THREAD_MAX_PEERS    CONFIG_WANAKA_MAX_ENDPOINTS

typedef struct {
    bool in_use;
    char wanaka_uuid[WANAKA_UUID_STR_LEN];
    uint8_t ep_id;
    struct sockaddr_in6 peer_addr;
} thread_peer_t;

static thread_peer_t s_peers[WANAKA_THREAD_MAX_PEERS];
static int s_udp_sock = -1;
static volatile bool s_thread_ready = false;

static bool parse_hex_eui64(const char *hex, uint8_t out[8])
{
    if (!hex) {
        return false;
    }
    int byte_idx = 0;
    int hi = -1;
    for (const char *p = hex; *p && byte_idx < 8; p++) {
        if (*p == ':' || *p == '-') {
            continue;
        }
        int v = -1;
        if (*p >= '0' && *p <= '9') {
            v = *p - '0';
        } else if (*p >= 'a' && *p <= 'f') {
            v = 10 + (*p - 'a');
        } else if (*p >= 'A' && *p <= 'F') {
            v = 10 + (*p - 'A');
        } else {
            return false;
        }

        if (hi < 0) {
            hi = v;
        } else {
            out[byte_idx++] = (uint8_t)((hi << 4) | v);
            hi = -1;
        }
    }
    return byte_idx == 8 && hi < 0;
}

static wanaka_sensor_type_t parse_sensor_type_str(const char *str)
{
    if (!str) {
        return WANAKA_SENSOR_DOOR;
    }
    if (strcasecmp(str, "WINDOW") == 0) return WANAKA_SENSOR_WINDOW;
    if (strcasecmp(str, "MOTION") == 0) return WANAKA_SENSOR_MOTION;
    if (strcasecmp(str, "SMOKE") == 0)  return WANAKA_SENSOR_SMOKE;
    if (strcasecmp(str, "SIREN") == 0)  return WANAKA_SENSOR_SIREN;
    return WANAKA_SENSOR_DOOR;
}

static thread_peer_t *upsert_peer(const char *uuid, uint8_t ep_id, const struct sockaddr_in6 *addr)
{
    int free_idx = -1;
    for (int i = 0; i < WANAKA_THREAD_MAX_PEERS; i++) {
        if (s_peers[i].in_use) {
            if (strcmp(s_peers[i].wanaka_uuid, uuid) == 0) {
                s_peers[i].ep_id = ep_id;
                s_peers[i].peer_addr = *addr;
                return &s_peers[i];
            }
        } else if (free_idx < 0) {
            free_idx = i;
        }
    }
    if (free_idx < 0) {
        return NULL;
    }
    s_peers[free_idx].in_use = true;
    strncpy(s_peers[free_idx].wanaka_uuid, uuid, sizeof(s_peers[free_idx].wanaka_uuid) - 1);
    s_peers[free_idx].wanaka_uuid[sizeof(s_peers[free_idx].wanaka_uuid) - 1] = '\0';
    s_peers[free_idx].ep_id = ep_id;
    s_peers[free_idx].peer_addr = *addr;
    return &s_peers[free_idx];
}

static esp_err_t send_thread_cmd(const thread_peer_t *peer, const char *action)
{
    if (!peer || s_udp_sock < 0) {
        return ESP_ERR_INVALID_STATE;
    }

    char buf[128];
    int n = snprintf(buf, sizeof(buf), "{\"action\":\"%s\",\"ep\":%u}",
                     action, (unsigned)peer->ep_id);
    if (n <= 0 || n >= (int)sizeof(buf)) {
        return ESP_ERR_INVALID_SIZE;
    }

    int sent = sendto(s_udp_sock, buf, (size_t)n, 0,
                      (const struct sockaddr *)&peer->peer_addr, sizeof(peer->peer_addr));
    if (sent < 0) {
        ESP_LOGW(TAG, "Failed to send '%s' to Thread child %s (errno=%d)", action, peer->wanaka_uuid, errno);
        return ESP_FAIL;
    }
    return ESP_OK;
}

static esp_err_t thread_child_arm_cb(
    const wanaka_endpoint_t *endpoint,
    bool armed,
    char *err_buf,
    size_t err_buf_len,
    void *user_ctx)
{
    (void)endpoint;
    const thread_peer_t *peer = (const thread_peer_t *)user_ctx;
    esp_err_t err = send_thread_cmd(peer, armed ? "arm" : "disarm");
    if (err != ESP_OK && err_buf && err_buf_len > 0) {
        snprintf(err_buf, err_buf_len, "Thread UDP send failed");
    }
    return err;
}

static esp_err_t thread_child_siren_cb(const wanaka_endpoint_t *endpoint, bool fire, void *user_ctx)
{
    (void)endpoint;
    const thread_peer_t *peer = (const thread_peer_t *)user_ctx;
    return send_thread_cmd(peer, fire ? "fire" : "silence");
}

static void handle_thread_datagram(const char *data, size_t len, const struct sockaddr_in6 *src)
{
    cJSON *root = cJSON_ParseWithLength(data, len);
    if (!root || !cJSON_IsObject(root)) {
        cJSON_Delete(root);
        return;
    }

    const cJSON *eui_item = cJSON_GetObjectItemCaseSensitive(root, "eui64");
    const cJSON *ep_item = cJSON_GetObjectItemCaseSensitive(root, "ep");
    const cJSON *event_item = cJSON_GetObjectItemCaseSensitive(root, "event");

    uint8_t eui64[8];
    if (!cJSON_IsString(eui_item) || !parse_hex_eui64(eui_item->valuestring, eui64) ||
        !cJSON_IsString(event_item) || !event_item->valuestring) {
        cJSON_Delete(root);
        return;
    }

    uint8_t ep_id = cJSON_IsNumber(ep_item) ? (uint8_t)ep_item->valueint : 0;
    const char *event_name = event_item->valuestring;

    char uuid[WANAKA_UUID_STR_LEN];
    char key[32];
    snprintf(key, sizeof(key), "thread:ep%u", (unsigned)ep_id);
    wanaka_endpoints_make_uuid(eui64, key, uuid);

    thread_peer_t *peer = upsert_peer(uuid, ep_id, src);

    if (strcasecmp(event_name, "register") == 0) {
        const cJSON *name_item = cJSON_GetObjectItemCaseSensitive(root, "name");
        const cJSON *loc_item = cJSON_GetObjectItemCaseSensitive(root, "location");
        const cJSON *type_item = cJSON_GetObjectItemCaseSensitive(root, "type");

        const char *name = (cJSON_IsString(name_item) && name_item->valuestring[0])
                               ? name_item->valuestring
                               : "Thread Sensor";
        const char *loc = (cJSON_IsString(loc_item) && loc_item->valuestring[0])
                              ? loc_item->valuestring
                              : CONFIG_WANAKA_NODE_LOCATION;
        wanaka_sensor_type_t stype = parse_sensor_type_str(
            cJSON_IsString(type_item) ? type_item->valuestring : NULL
        );

        esp_err_t err = wanaka_endpoints_register_thread_child(
            eui64,
            ep_id,
            name,
            loc,
            stype,
            thread_child_arm_cb,
            (stype == WANAKA_SENSOR_SIREN) ? thread_child_siren_cb : NULL,
            peer,
            uuid
        );
        if (err == ESP_OK) {
            wanaka_endpoint_t ep;
            if (wanaka_endpoints_find_by_uuid(uuid, &ep)) {
                wanaka_mqtt_announce_endpoint_if_discovering(&ep);
            }
        }
    } else {
        const cJSON *msg_item = cJSON_GetObjectItemCaseSensitive(root, "message");
        const char *msg = (cJSON_IsString(msg_item) && msg_item->valuestring[0])
                              ? msg_item->valuestring
                              : "Thread sensor event";

        if (strcasecmp(event_name, "alert") == 0) {
            wanaka_mqtt_publish_alert(uuid, msg);
        } else if (strcasecmp(event_name, "warn") == 0) {
            wanaka_mqtt_publish_warn(uuid, msg);
        } else if (strcasecmp(event_name, "fail") == 0) {
            wanaka_mqtt_publish_fail(uuid, msg);
        }
    }

    cJSON_Delete(root);
}

static void thread_udp_bridge_task(void *pvParameters)
{
    (void)pvParameters;

    s_udp_sock = socket(AF_INET6, SOCK_DGRAM, IPPROTO_UDP);
    if (s_udp_sock < 0) {
        ESP_LOGE(TAG, "Failed to open IPv6 UDP socket (errno=%d)", errno);
        vTaskDelete(NULL);
        return;
    }

    struct sockaddr_in6 bind_addr = {0};
    bind_addr.sin6_family = AF_INET6;
    bind_addr.sin6_port = htons(CONFIG_WANAKA_THREAD_UDP_PORT);
    bind_addr.sin6_addr = in6addr_any;

    if (bind(s_udp_sock, (struct sockaddr *)&bind_addr, sizeof(bind_addr)) < 0) {
        ESP_LOGE(TAG, "Failed to bind Thread UDP port %d (errno=%d)", CONFIG_WANAKA_THREAD_UDP_PORT, errno);
        close(s_udp_sock);
        s_udp_sock = -1;
        vTaskDelete(NULL);
        return;
    }

    ESP_LOGI(TAG, "Thread child-sensor UDP JSON bridge listening on [::]:%d", CONFIG_WANAKA_THREAD_UDP_PORT);

    char rx_buf[512];
    while (true) {
        struct sockaddr_in6 src_addr = {0};
        socklen_t socklen = sizeof(src_addr);
        int len = recvfrom(s_udp_sock, rx_buf, sizeof(rx_buf) - 1, 0,
                           (struct sockaddr *)&src_addr, &socklen);
        if (len > 0) {
            rx_buf[len] = '\0';
            handle_thread_datagram(rx_buf, (size_t)len, &src_addr);
        }
    }
}

esp_err_t wanaka_thread_start(void)
{
    memset(s_peers, 0, sizeof(s_peers));

    esp_err_t err = esp_netif_init();
    if (err != ESP_OK && err != ESP_ERR_INVALID_STATE) {
        return err;
    }
    err = esp_event_loop_create_default();
    if (err != ESP_OK && err != ESP_ERR_INVALID_STATE) {
        return err;
    }

    esp_vfs_eventfd_config_t eventfd_cfg = {
        .max_fds = 3,
    };
    err = esp_vfs_eventfd_register(&eventfd_cfg);
    if (err != ESP_OK && err != ESP_ERR_INVALID_STATE) {
        return err;
    }

    static esp_openthread_config_t ot_cfg = {
        .netif_config = ESP_NETIF_DEFAULT_OPENTHREAD(),
        .platform_config = {
            .radio_config = {
                .radio_mode = RADIO_MODE_NATIVE,
            },
            .host_config = {
                .host_connection_mode = HOST_CONNECTION_MODE_NONE,
            },
            .port_config = {
                .storage_partition_name = "nvs",
                .netif_queue_size = 10,
                .task_queue_size = 10,
            },
        },
    };

    err = esp_openthread_start(&ot_cfg);
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "esp_openthread_start failed: %s", esp_err_to_name(err));
        return err;
    }

    esp_openthread_auto_start(NULL);
    s_thread_ready = true;

    BaseType_t ok = xTaskCreate(
        thread_udp_bridge_task,
        "wanaka_thread",
        WANAKA_THREAD_BRIDGE_STACK,
        NULL,
        5,
        NULL
    );
    if (ok != pdPASS) {
        return ESP_ERR_NO_MEM;
    }

    ESP_LOGI(TAG, "Started OpenThread 802.15.4 stack + child sensor bridge");
    return ESP_OK;
}

bool wanaka_thread_is_ready(void)
{
    return s_thread_ready;
}

#endif /* CONFIG_WANAKA_SUBNET_THREAD */
