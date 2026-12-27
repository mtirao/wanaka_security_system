#include "wanaka_endpoints.h"

#include <ctype.h>
#include <stdio.h>
#include <string.h>

#include "esp_log.h"
#include "esp_mac.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "sdkconfig.h"

#ifndef CONFIG_WANAKA_MAX_ENDPOINTS
#define CONFIG_WANAKA_MAX_ENDPOINTS 16
#endif

static const char *TAG = "wanaka_endpoints";

/* Fixed Wanaka Security namespace UUID for deterministic RFC 4122 UUIDv5 derivation:
 * 6b4d2c10-9a7e-4b3f-8c2d-5e1f0a9b8c7d */
static const uint8_t s_wanaka_ns_uuid[16] = {
    0x6b, 0x4d, 0x2c, 0x10, 0x9a, 0x7e, 0x4b, 0x3f,
    0x8c, 0x2d, 0x5e, 0x1f, 0x0a, 0x9b, 0x8c, 0x7d,
};

typedef struct {
    bool in_use;
    wanaka_endpoint_t ep;
} endpoint_slot_t;

static endpoint_slot_t s_slots[CONFIG_WANAKA_MAX_ENDPOINTS];
static SemaphoreHandle_t s_mutex = NULL;
static uint8_t s_node_eui64[8] = {0};
static bool s_initialized = false;

/* ---------------------------------------------------------------------------
 * Minimal self-contained SHA-1 for RFC 4122 UUIDv5 (avoids MbedTLS 3 vs 4
 * header/API drift across ESP-IDF v5 and v6).
 * --------------------------------------------------------------------------- */
typedef struct {
    uint32_t state[5];
    uint64_t bit_count;
    uint8_t buffer[64];
} sha1_ctx_t;

static inline uint32_t sha1_rol(uint32_t val, unsigned bits)
{
    return (val << bits) | (val >> (32U - bits));
}

static void sha1_transform(uint32_t state[5], const uint8_t block[64])
{
    uint32_t w[80];
    for (int i = 0; i < 16; i++) {
        w[i] = ((uint32_t)block[i * 4] << 24)
             | ((uint32_t)block[i * 4 + 1] << 16)
             | ((uint32_t)block[i * 4 + 2] << 8)
             | ((uint32_t)block[i * 4 + 3]);
    }
    for (int i = 16; i < 80; i++) {
        w[i] = sha1_rol(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
    }

    uint32_t a = state[0];
    uint32_t b = state[1];
    uint32_t c = state[2];
    uint32_t d = state[3];
    uint32_t e = state[4];

    for (int i = 0; i < 80; i++) {
        uint32_t f, k;
        if (i < 20) {
            f = (b & c) | ((~b) & d);
            k = 0x5A827999U;
        } else if (i < 40) {
            f = b ^ c ^ d;
            k = 0x6ED9EBA1U;
        } else if (i < 60) {
            f = (b & c) | (b & d) | (c & d);
            k = 0x8F1BBCDCU;
        } else {
            f = b ^ c ^ d;
            k = 0xCA62C1D6U;
        }

        uint32_t temp = sha1_rol(a, 5) + f + e + k + w[i];
        e = d;
        d = c;
        c = sha1_rol(b, 30);
        b = a;
        a = temp;
    }

    state[0] += a;
    state[1] += b;
    state[2] += c;
    state[3] += d;
    state[4] += e;
}

static void sha1_init(sha1_ctx_t *ctx)
{
    ctx->state[0] = 0x67452301U;
    ctx->state[1] = 0xEFCDAB89U;
    ctx->state[2] = 0x98BADCFEU;
    ctx->state[3] = 0x10325476U;
    ctx->state[4] = 0xC3D2E1F0U;
    ctx->bit_count = 0;
}

static void sha1_update(sha1_ctx_t *ctx, const uint8_t *data, size_t len)
{
    size_t idx = (size_t)((ctx->bit_count >> 3) & 63U);
    ctx->bit_count += (uint64_t)len << 3;

    size_t i = 0;
    if (idx > 0 && idx + len >= 64) {
        memcpy(&ctx->buffer[idx], data, 64 - idx);
        sha1_transform(ctx->state, ctx->buffer);
        i = 64 - idx;
        idx = 0;
    }
    while (i + 64 <= len) {
        sha1_transform(ctx->state, &data[i]);
        i += 64;
    }
    if (i < len) {
        memcpy(&ctx->buffer[idx], &data[i], len - i);
    }
}

static void sha1_final(sha1_ctx_t *ctx, uint8_t digest[20])
{
    uint64_t total_bits = ctx->bit_count;
    uint8_t pad = 0x80;
    sha1_update(ctx, &pad, 1);

    uint8_t zero = 0x00;
    while (((ctx->bit_count >> 3) & 63U) != 56U) {
        sha1_update(ctx, &zero, 1);
    }

    uint8_t len_be[8];
    for (int i = 0; i < 8; i++) {
        len_be[i] = (uint8_t)(total_bits >> (56 - i * 8));
    }
    sha1_update(ctx, len_be, 8);

    for (int i = 0; i < 5; i++) {
        digest[i * 4]     = (uint8_t)(ctx->state[i] >> 24);
        digest[i * 4 + 1] = (uint8_t)(ctx->state[i] >> 16);
        digest[i * 4 + 2] = (uint8_t)(ctx->state[i] >> 8);
        digest[i * 4 + 3] = (uint8_t)(ctx->state[i]);
    }
}

static bool uuid_equals_nocase(const char *a, const char *b)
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

static void copy_str(char *dst, size_t dst_len, const char *src)
{
    if (dst_len == 0) {
        return;
    }
    if (!src) {
        dst[0] = '\0';
        return;
    }
    strncpy(dst, src, dst_len - 1);
    dst[dst_len - 1] = '\0';
}

void wanaka_endpoints_make_uuid(const uint8_t eui64[8], const char *endpoint_key, char out_uuid[WANAKA_UUID_STR_LEN])
{
    sha1_ctx_t ctx;
    sha1_init(&ctx);
    sha1_update(&ctx, s_wanaka_ns_uuid, sizeof(s_wanaka_ns_uuid));
    sha1_update(&ctx, eui64, 8);
    if (endpoint_key && endpoint_key[0] != '\0') {
        const uint8_t sep = ':';
        sha1_update(&ctx, &sep, 1);
        sha1_update(&ctx, (const uint8_t *)endpoint_key, strlen(endpoint_key));
    }

    uint8_t digest[20];
    sha1_final(&ctx, digest);

    /* RFC 4122 UUIDv5 version & variant bits */
    digest[6] = (uint8_t)((digest[6] & 0x0FU) | 0x50U);
    digest[8] = (uint8_t)((digest[8] & 0x3FU) | 0x80U);

    snprintf(
        out_uuid,
        WANAKA_UUID_STR_LEN,
        "%02x%02x%02x%02x-%02x%02x-%02x%02x-%02x%02x-%02x%02x%02x%02x%02x%02x",
        digest[0], digest[1], digest[2], digest[3],
        digest[4], digest[5],
        digest[6], digest[7],
        digest[8], digest[9],
        digest[10], digest[11], digest[12], digest[13], digest[14], digest[15]
    );
}

esp_err_t wanaka_endpoints_init(void)
{
    if (s_initialized) {
        return ESP_OK;
    }

    memset(s_slots, 0, sizeof(s_slots));

    s_mutex = xSemaphoreCreateMutex();
    if (!s_mutex) {
        return ESP_ERR_NO_MEM;
    }

    /* Prefer the ESP32-C6 native 8-byte IEEE 802.15.4 EUI-64; fall back to base MAC. */
    esp_err_t err = esp_read_mac(s_node_eui64, ESP_MAC_IEEE802154);
    if (err != ESP_OK) {
        uint8_t mac6[6] = {0};
        err = esp_read_mac(mac6, ESP_MAC_EFUSE_FACTORY);
        if (err != ESP_OK) {
            ESP_LOGE(TAG, "Failed to read hardware MAC: %s", esp_err_to_name(err));
            return err;
        }
        s_node_eui64[0] = mac6[0];
        s_node_eui64[1] = mac6[1];
        s_node_eui64[2] = mac6[2];
        s_node_eui64[3] = 0xFF;
        s_node_eui64[4] = 0xFE;
        s_node_eui64[5] = mac6[3];
        s_node_eui64[6] = mac6[4];
        s_node_eui64[7] = mac6[5];
    }

    ESP_LOGI(TAG, "Node hardware EUI-64: %02x:%02x:%02x:%02x:%02x:%02x:%02x:%02x (max_endpoints=%d)",
             s_node_eui64[0], s_node_eui64[1], s_node_eui64[2], s_node_eui64[3],
             s_node_eui64[4], s_node_eui64[5], s_node_eui64[6], s_node_eui64[7],
             CONFIG_WANAKA_MAX_ENDPOINTS);

    s_initialized = true;
    return ESP_OK;
}

esp_err_t wanaka_endpoints_register(const wanaka_endpoint_config_t *cfg, char out_uuid[WANAKA_UUID_STR_LEN])
{
    if (!s_initialized || !cfg || !cfg->name || !cfg->location) {
        return ESP_ERR_INVALID_ARG;
    }

    char computed_uuid[WANAKA_UUID_STR_LEN];
    if (cfg->uuid_override && strlen(cfg->uuid_override) == 36) {
        copy_str(computed_uuid, sizeof(computed_uuid), cfg->uuid_override);
    } else {
        const uint8_t *eui = (cfg->transport == WANAKA_TRANSPORT_LOCAL_GPIO)
                                 ? s_node_eui64
                                 : cfg->remote_eui64;
        const char *key = (cfg->endpoint_key && cfg->endpoint_key[0] != '\0')
                              ? cfg->endpoint_key
                              : cfg->name;
        wanaka_endpoints_make_uuid(eui, key, computed_uuid);
    }

    xSemaphoreTake(s_mutex, portMAX_DELAY);

    int target_idx = -1;
    int free_idx = -1;
    for (int i = 0; i < CONFIG_WANAKA_MAX_ENDPOINTS; i++) {
        if (s_slots[i].in_use) {
            if (uuid_equals_nocase(s_slots[i].ep.uuid, computed_uuid)) {
                target_idx = i;
                break;
            }
        } else if (free_idx < 0) {
            free_idx = i;
        }
    }

    if (target_idx < 0) {
        target_idx = free_idx;
    }

    if (target_idx < 0) {
        xSemaphoreGive(s_mutex);
        ESP_LOGE(TAG, "Endpoint registry full (max=%d), cannot register '%s'",
                 CONFIG_WANAKA_MAX_ENDPOINTS, cfg->name);
        return ESP_ERR_NO_MEM;
    }

    bool existed = s_slots[target_idx].in_use;
    wanaka_endpoint_t *ep = &s_slots[target_idx].ep;
    bool prev_armed = existed ? ep->armed : false;
    bool prev_firing = existed ? ep->firing : false;

    memset(ep, 0, sizeof(*ep));
    copy_str(ep->uuid, sizeof(ep->uuid), computed_uuid);
    copy_str(ep->name, sizeof(ep->name), cfg->name);
    copy_str(ep->location, sizeof(ep->location), cfg->location);
    ep->type = cfg->type;
    ep->status = WANAKA_SENSOR_STATUS_ACTIVE;
    ep->transport = cfg->transport;
    ep->gpio_num = cfg->gpio_num;
    memcpy(ep->remote_eui64, cfg->remote_eui64, sizeof(ep->remote_eui64));
    ep->remote_endpoint_id = cfg->remote_endpoint_id;
    ep->zigbee_short_addr = cfg->zigbee_short_addr;
    ep->armed = prev_armed;
    ep->firing = prev_firing;
    ep->on_arm = cfg->on_arm;
    ep->on_siren = cfg->on_siren;
    ep->user_ctx = cfg->user_ctx;
    s_slots[target_idx].in_use = true;

    xSemaphoreGive(s_mutex);

    if (out_uuid) {
        copy_str(out_uuid, WANAKA_UUID_STR_LEN, computed_uuid);
    }

    ESP_LOGI(TAG, "%s endpoint: id=%s name='%s' type=%s location='%s' transport=%s",
             existed ? "Updated" : "Registered",
             computed_uuid,
             cfg->name,
             wanaka_sensor_type_to_str(cfg->type),
             cfg->location,
             wanaka_transport_to_str(cfg->transport));

    return ESP_OK;
}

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
    char out_uuid[WANAKA_UUID_STR_LEN])
{
    char key[32];
    snprintf(key, sizeof(key), "zigbee:ep%u", (unsigned)zigbee_ep_id);

    wanaka_endpoint_config_t cfg = {
        .uuid_override = NULL,
        .endpoint_key = key,
        .name = name,
        .location = location,
        .type = type,
        .transport = WANAKA_TRANSPORT_ZIGBEE_DEVICE,
        .gpio_num = -1,
        .remote_endpoint_id = zigbee_ep_id,
        .zigbee_short_addr = short_addr,
        .on_arm = on_arm,
        .on_siren = on_siren,
        .user_ctx = user_ctx,
    };
    memcpy(cfg.remote_eui64, ieee_addr, sizeof(cfg.remote_eui64));

    return wanaka_endpoints_register(&cfg, out_uuid);
}

esp_err_t wanaka_endpoints_register_thread_child(
    const uint8_t child_eui64[8],
    uint8_t thread_endpoint_id,
    const char *name,
    const char *location,
    wanaka_sensor_type_t type,
    wanaka_endpoint_arm_cb_t on_arm,
    wanaka_endpoint_siren_cb_t on_siren,
    void *user_ctx,
    char out_uuid[WANAKA_UUID_STR_LEN])
{
    char key[32];
    snprintf(key, sizeof(key), "thread:ep%u", (unsigned)thread_endpoint_id);

    wanaka_endpoint_config_t cfg = {
        .uuid_override = NULL,
        .endpoint_key = key,
        .name = name,
        .location = location,
        .type = type,
        .transport = WANAKA_TRANSPORT_THREAD_CHILD,
        .gpio_num = -1,
        .remote_endpoint_id = thread_endpoint_id,
        .zigbee_short_addr = 0xFFFF,
        .on_arm = on_arm,
        .on_siren = on_siren,
        .user_ctx = user_ctx,
    };
    memcpy(cfg.remote_eui64, child_eui64, sizeof(cfg.remote_eui64));

    return wanaka_endpoints_register(&cfg, out_uuid);
}

esp_err_t wanaka_endpoints_unregister(const char *uuid)
{
    if (!s_initialized || !uuid) {
        return ESP_ERR_INVALID_ARG;
    }

    xSemaphoreTake(s_mutex, portMAX_DELAY);
    for (int i = 0; i < CONFIG_WANAKA_MAX_ENDPOINTS; i++) {
        if (s_slots[i].in_use && uuid_equals_nocase(s_slots[i].ep.uuid, uuid)) {
            s_slots[i].in_use = false;
            xSemaphoreGive(s_mutex);
            ESP_LOGI(TAG, "Unregistered endpoint %s", uuid);
            return ESP_OK;
        }
    }
    xSemaphoreGive(s_mutex);
    return ESP_ERR_NOT_FOUND;
}

size_t wanaka_endpoints_count(void)
{
    if (!s_initialized) {
        return 0;
    }
    size_t count = 0;
    xSemaphoreTake(s_mutex, portMAX_DELAY);
    for (int i = 0; i < CONFIG_WANAKA_MAX_ENDPOINTS; i++) {
        if (s_slots[i].in_use) {
            count++;
        }
    }
    xSemaphoreGive(s_mutex);
    return count;
}

bool wanaka_endpoints_find_by_uuid(const char *uuid, wanaka_endpoint_t *out_copy)
{
    if (!s_initialized || !uuid) {
        return false;
    }
    bool found = false;
    xSemaphoreTake(s_mutex, portMAX_DELAY);
    for (int i = 0; i < CONFIG_WANAKA_MAX_ENDPOINTS; i++) {
        if (s_slots[i].in_use && uuid_equals_nocase(s_slots[i].ep.uuid, uuid)) {
            if (out_copy) {
                *out_copy = s_slots[i].ep;
            }
            found = true;
            break;
        }
    }
    xSemaphoreGive(s_mutex);
    return found;
}

void wanaka_endpoints_foreach(wanaka_endpoint_visitor_t visitor, void *ctx)
{
    if (!s_initialized || !visitor) {
        return;
    }

    wanaka_endpoint_t snapshots[CONFIG_WANAKA_MAX_ENDPOINTS];
    size_t count = 0;

    xSemaphoreTake(s_mutex, portMAX_DELAY);
    for (int i = 0; i < CONFIG_WANAKA_MAX_ENDPOINTS; i++) {
        if (s_slots[i].in_use) {
            snapshots[count++] = s_slots[i].ep;
        }
    }
    xSemaphoreGive(s_mutex);

    for (size_t i = 0; i < count; i++) {
        visitor(&snapshots[i], ctx);
    }
}

esp_err_t wanaka_endpoints_set_armed(const char *uuid, bool armed, char *err_buf, size_t err_buf_len)
{
    if (!s_initialized || !uuid) {
        return ESP_ERR_INVALID_ARG;
    }

    wanaka_endpoint_t snapshot;
    if (!wanaka_endpoints_find_by_uuid(uuid, &snapshot)) {
        return ESP_ERR_NOT_FOUND;
    }

    if (snapshot.on_arm) {
        esp_err_t cb_err = snapshot.on_arm(&snapshot, armed, err_buf, err_buf_len, snapshot.user_ctx);
        if (cb_err != ESP_OK) {
            return cb_err;
        }
    }

    xSemaphoreTake(s_mutex, portMAX_DELAY);
    for (int i = 0; i < CONFIG_WANAKA_MAX_ENDPOINTS; i++) {
        if (s_slots[i].in_use && uuid_equals_nocase(s_slots[i].ep.uuid, uuid)) {
            s_slots[i].ep.armed = armed;
            if (!armed && s_slots[i].ep.type == WANAKA_SENSOR_SIREN) {
                s_slots[i].ep.firing = false;
            }
            break;
        }
    }
    xSemaphoreGive(s_mutex);

    ESP_LOGI(TAG, "Endpoint '%s' (%s) -> %s",
             snapshot.name, snapshot.uuid, armed ? "ARMED" : "DISARMED");
    return ESP_OK;
}

esp_err_t wanaka_endpoints_set_siren(const char *uuid, bool fire)
{
    if (!s_initialized || !uuid) {
        return ESP_ERR_INVALID_ARG;
    }

    wanaka_endpoint_t snapshot;
    if (!wanaka_endpoints_find_by_uuid(uuid, &snapshot)) {
        return ESP_ERR_NOT_FOUND;
    }
    if (snapshot.type != WANAKA_SENSOR_SIREN) {
        return ESP_ERR_INVALID_STATE;
    }

    if (snapshot.on_siren) {
        esp_err_t cb_err = snapshot.on_siren(&snapshot, fire, snapshot.user_ctx);
        if (cb_err != ESP_OK) {
            return cb_err;
        }
    }

    xSemaphoreTake(s_mutex, portMAX_DELAY);
    for (int i = 0; i < CONFIG_WANAKA_MAX_ENDPOINTS; i++) {
        if (s_slots[i].in_use && uuid_equals_nocase(s_slots[i].ep.uuid, uuid)) {
            s_slots[i].ep.firing = fire;
            break;
        }
    }
    xSemaphoreGive(s_mutex);

    ESP_LOGW(TAG, "Siren '%s' (%s) -> %s",
             snapshot.name, snapshot.uuid, fire ? "FIRING" : "SILENCED");
    return ESP_OK;
}

static void silence_siren_visitor(const wanaka_endpoint_t *ep, void *ctx)
{
    (void)ctx;
    if (ep->type == WANAKA_SENSOR_SIREN && ep->firing) {
        wanaka_endpoints_set_siren(ep->uuid, false);
    }
}

void wanaka_endpoints_silence_all_sirens(void)
{
    wanaka_endpoints_foreach(silence_siren_visitor, NULL);
}

bool wanaka_endpoints_any_armed(void)
{
    if (!s_initialized) {
        return false;
    }
    bool armed = false;
    xSemaphoreTake(s_mutex, portMAX_DELAY);
    for (int i = 0; i < CONFIG_WANAKA_MAX_ENDPOINTS; i++) {
        if (s_slots[i].in_use && s_slots[i].ep.armed) {
            armed = true;
            break;
        }
    }
    xSemaphoreGive(s_mutex);
    return armed;
}

bool wanaka_endpoints_any_siren_firing(void)
{
    if (!s_initialized) {
        return false;
    }
    bool firing = false;
    xSemaphoreTake(s_mutex, portMAX_DELAY);
    for (int i = 0; i < CONFIG_WANAKA_MAX_ENDPOINTS; i++) {
        if (s_slots[i].in_use && s_slots[i].ep.type == WANAKA_SENSOR_SIREN && s_slots[i].ep.firing) {
            firing = true;
            break;
        }
    }
    xSemaphoreGive(s_mutex);
    return firing;
}

const char *wanaka_sensor_type_to_str(wanaka_sensor_type_t type)
{
    switch (type) {
        case WANAKA_SENSOR_DOOR:   return "DOOR";
        case WANAKA_SENSOR_WINDOW: return "WINDOW";
        case WANAKA_SENSOR_MOTION: return "MOTION";
        case WANAKA_SENSOR_SMOKE:  return "SMOKE";
        case WANAKA_SENSOR_SIREN:  return "SIREN";
        default:                   return "DOOR";
    }
}

const char *wanaka_sensor_status_to_str(wanaka_sensor_status_t status)
{
    switch (status) {
        case WANAKA_SENSOR_STATUS_ACTIVE:         return "ACTIVE";
        case WANAKA_SENSOR_STATUS_INACTIVE:       return "INACTIVE";
        case WANAKA_SENSOR_STATUS_TRIGGERED:      return "TRIGGERED";
        case WANAKA_SENSOR_STATUS_MALFUNCTIONING: return "MALFUNCTIONING";
        default:                                  return "ACTIVE";
    }
}

const char *wanaka_transport_to_str(wanaka_endpoint_transport_t transport)
{
    switch (transport) {
        case WANAKA_TRANSPORT_LOCAL_GPIO:    return "LOCAL_GPIO";
        case WANAKA_TRANSPORT_ZIGBEE_DEVICE: return "ZIGBEE_DEVICE";
        case WANAKA_TRANSPORT_THREAD_CHILD:  return "THREAD_CHILD";
        default:                             return "UNKNOWN";
    }
}
