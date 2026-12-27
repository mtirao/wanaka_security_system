#include "wanaka_wifi.h"

#include <string.h>

#include "esp_event.h"
#include "esp_log.h"
#include "esp_netif.h"
#include "esp_timer.h"
#include "esp_wifi.h"
#include "sdkconfig.h"

static const char *TAG = "wanaka_wifi";

static wanaka_wifi_state_cb_t s_state_cb = NULL;
static esp_timer_handle_t s_reconnect_timer = NULL;
static volatile bool s_connected = false;
static uint32_t s_retry_delay_ms = 1000;

static void reconnect_timer_cb(void *arg)
{
    (void)arg;
    ESP_LOGI(TAG, "Reconnecting to Wi-Fi SSID '%s'...", CONFIG_WANAKA_WIFI_SSID);
    esp_wifi_connect();
}

static void schedule_reconnect(void)
{
    if (!s_reconnect_timer) {
        return;
    }
    esp_timer_stop(s_reconnect_timer);
    ESP_LOGW(TAG, "Wi-Fi disconnected; retrying in %lu ms", (unsigned long)s_retry_delay_ms);
    esp_timer_start_once(s_reconnect_timer, (uint64_t)s_retry_delay_ms * 1000ULL);

    if (s_retry_delay_ms < 15000) {
        s_retry_delay_ms *= 2;
        if (s_retry_delay_ms > 15000) {
            s_retry_delay_ms = 15000;
        }
    }
}

static void wifi_event_handler(void *arg, esp_event_base_t event_base, int32_t event_id, void *event_data)
{
    (void)arg;

    if (event_base == WIFI_EVENT && event_id == WIFI_EVENT_STA_START) {
        ESP_LOGI(TAG, "Wi-Fi STA started, connecting to '%s'...", CONFIG_WANAKA_WIFI_SSID);
        esp_wifi_connect();
    } else if (event_base == WIFI_EVENT && event_id == WIFI_EVENT_STA_DISCONNECTED) {
        bool was_connected = s_connected;
        s_connected = false;
        if (was_connected && s_state_cb) {
            s_state_cb(false);
        }
        schedule_reconnect();
    } else if (event_base == IP_EVENT && event_id == IP_EVENT_STA_GOT_IP) {
        const ip_event_got_ip_t *event = (const ip_event_got_ip_t *)event_data;
        s_connected = true;
        s_retry_delay_ms = 1000;
        if (s_reconnect_timer) {
            esp_timer_stop(s_reconnect_timer);
        }
        ESP_LOGI(TAG, "Wi-Fi connected! IP=" IPSTR, IP2STR(&event->ip_info.ip));
        if (s_state_cb) {
            s_state_cb(true);
        }
    }
}

esp_err_t wanaka_wifi_start(wanaka_wifi_state_cb_t on_state_change)
{
    s_state_cb = on_state_change;

    if (strlen(CONFIG_WANAKA_WIFI_SSID) == 0) {
        ESP_LOGW(TAG, "CONFIG_WANAKA_WIFI_SSID is empty! Run 'idf.py menuconfig' -> "
                      "Wanaka Sensor Configuration -> Wi-Fi Configuration to set SSID & password.");
        return ESP_ERR_INVALID_STATE;
    }

    esp_err_t err = esp_netif_init();
    if (err != ESP_OK && err != ESP_ERR_INVALID_STATE) {
        return err;
    }

    err = esp_event_loop_create_default();
    if (err != ESP_OK && err != ESP_ERR_INVALID_STATE) {
        return err;
    }

    esp_netif_create_default_wifi_sta();

    const esp_timer_create_args_t timer_args = {
        .callback = reconnect_timer_cb,
        .name = "wifi_reconnect",
    };
    err = esp_timer_create(&timer_args, &s_reconnect_timer);
    if (err != ESP_OK) {
        return err;
    }

    wifi_init_config_t cfg = WIFI_INIT_CONFIG_DEFAULT();
    err = esp_wifi_init(&cfg);
    if (err != ESP_OK) {
        return err;
    }

    err = esp_event_handler_instance_register(WIFI_EVENT, ESP_EVENT_ANY_ID, &wifi_event_handler, NULL, NULL);
    if (err != ESP_OK) {
        return err;
    }

    err = esp_event_handler_instance_register(IP_EVENT, IP_EVENT_STA_GOT_IP, &wifi_event_handler, NULL, NULL);
    if (err != ESP_OK) {
        return err;
    }

    wifi_config_t wifi_cfg = {0};
    strncpy((char *)wifi_cfg.sta.ssid, CONFIG_WANAKA_WIFI_SSID, sizeof(wifi_cfg.sta.ssid) - 1);
    strncpy((char *)wifi_cfg.sta.password, CONFIG_WANAKA_WIFI_PASSWORD, sizeof(wifi_cfg.sta.password) - 1);
    wifi_cfg.sta.threshold.authmode = (strlen(CONFIG_WANAKA_WIFI_PASSWORD) > 0)
                                          ? WIFI_AUTH_WPA2_PSK
                                          : WIFI_AUTH_OPEN;
    wifi_cfg.sta.pmf_cfg.capable = true;
    wifi_cfg.sta.pmf_cfg.required = false;

    err = esp_wifi_set_mode(WIFI_MODE_STA);
    if (err != ESP_OK) {
        return err;
    }

    err = esp_wifi_set_config(WIFI_IF_STA, &wifi_cfg);
    if (err != ESP_OK) {
        return err;
    }

    return esp_wifi_start();
}

bool wanaka_wifi_is_connected(void)
{
    return s_connected;
}
