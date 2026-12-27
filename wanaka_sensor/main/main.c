#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>

#include "driver/gpio.h"
#include "esp_chip_info.h"
#include "esp_err.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "nvs_flash.h"
#include "sdkconfig.h"

#include "buzzer_siren.h"
#include "status_led.h"
#include "wanaka_endpoints.h"
#include "wanaka_mqtt.h"
#include "wanaka_thread.h"
#include "wanaka_wifi.h"
#include "wanaka_zigbee.h"

static const char *TAG = "wanaka_sensor";

static char s_primary_sensor_uuid[WANAKA_UUID_STR_LEN] = {0};
static volatile bool s_mqtt_started = false;
static volatile int64_t s_flash_until_us = 0;

static void on_mqtt_activity(void)
{
    /* Brief 120 ms white flash on MQTT discovery / registration / alert activity */
    s_flash_until_us = esp_timer_get_time() + 120000;
}

static void on_wifi_state_change(bool connected)
{
    if (connected && !s_mqtt_started) {
        s_mqtt_started = true;
        esp_err_t err = wanaka_mqtt_start(on_mqtt_activity);
        if (err != ESP_OK) {
            ESP_LOGE(TAG, "Failed to start MQTT client: %s", esp_err_to_name(err));
            s_mqtt_started = false;
        }
    }
}

static esp_err_t local_siren_cmd_cb(const wanaka_endpoint_t *endpoint, bool fire, void *user_ctx)
{
    (void)endpoint;
    (void)user_ctx;
    return buzzer_siren_set_active(fire);
}

static esp_err_t init_nvs(void)
{
    esp_err_t err = nvs_flash_init();
    if (err == ESP_ERR_NVS_NO_FREE_PAGES || err == ESP_ERR_NVS_NEW_VERSION_FOUND) {
        ESP_ERROR_CHECK(nvs_flash_erase());
        err = nvs_flash_init();
    }
    return err;
}

static void configure_input_gpio(int gpio_num)
{
    if (gpio_num < 0) {
        return;
    }
    gpio_config_t io_cfg = {
        .pin_bit_mask = (1ULL << gpio_num),
        .mode = GPIO_MODE_INPUT,
        .pull_up_en = GPIO_PULLUP_ENABLE,
        .pull_down_en = GPIO_PULLDOWN_DISABLE,
        .intr_type = GPIO_INTR_DISABLE,
    };
    ESP_ERROR_CHECK(gpio_config(&io_cfg));
}

static wanaka_sensor_type_t configured_primary_sensor_type(void)
{
#if defined(CONFIG_WANAKA_PRIMARY_SENSOR_TYPE_WINDOW)
    return WANAKA_SENSOR_WINDOW;
#elif defined(CONFIG_WANAKA_PRIMARY_SENSOR_TYPE_MOTION)
    return WANAKA_SENSOR_MOTION;
#elif defined(CONFIG_WANAKA_PRIMARY_SENSOR_TYPE_SMOKE)
    return WANAKA_SENSOR_SMOKE;
#else
    return WANAKA_SENSOR_DOOR;
#endif
}

static void register_local_endpoints(void)
{
#if CONFIG_WANAKA_PRIMARY_SENSOR_ENABLE
    wanaka_endpoint_config_t primary_cfg = {
        .uuid_override = NULL,
        .endpoint_key = "local:sensor0",
        .name = CONFIG_WANAKA_PRIMARY_SENSOR_NAME,
        .location = CONFIG_WANAKA_NODE_LOCATION,
        .type = configured_primary_sensor_type(),
        .transport = WANAKA_TRANSPORT_LOCAL_GPIO,
        .gpio_num = CONFIG_WANAKA_PRIMARY_SENSOR_GPIO,
        .on_arm = NULL,
        .on_siren = NULL,
        .user_ctx = NULL,
    };
    ESP_ERROR_CHECK(wanaka_endpoints_register(&primary_cfg, s_primary_sensor_uuid));
    configure_input_gpio(CONFIG_WANAKA_PRIMARY_SENSOR_GPIO);
#endif

#if CONFIG_WANAKA_SIREN_ENABLE
    bool use_pwm = false;
    uint32_t freq_hz = 2700;
#ifdef CONFIG_WANAKA_SIREN_USE_PWM
    use_pwm = true;
#ifdef CONFIG_WANAKA_SIREN_FREQ_HZ
    freq_hz = (uint32_t)CONFIG_WANAKA_SIREN_FREQ_HZ;
#endif
#endif
    ESP_ERROR_CHECK(buzzer_siren_init(CONFIG_WANAKA_SIREN_GPIO, use_pwm, freq_hz));

    wanaka_endpoint_config_t siren_cfg = {
        .uuid_override = NULL,
        .endpoint_key = "local:siren0",
        .name = CONFIG_WANAKA_SIREN_NAME,
        .location = CONFIG_WANAKA_NODE_LOCATION,
        .type = WANAKA_SENSOR_SIREN,
        .transport = WANAKA_TRANSPORT_LOCAL_GPIO,
        .gpio_num = CONFIG_WANAKA_SIREN_GPIO,
        .on_arm = NULL,
        .on_siren = local_siren_cmd_cb,
        .user_ctx = NULL,
    };
    ESP_ERROR_CHECK(wanaka_endpoints_register(&siren_cfg, NULL));
#endif

    /*
     * Future Thread child sensors attached to this ESP32-C6 register through the
     * exact same registry using their 8-byte IEEE 802.15.4 EUI-64:
     *
     *   wanaka_endpoints_register_thread_child(
     *       child_eui64, sub_ep_id, "Patio Window", "Living Room",
     *       WANAKA_SENSOR_WINDOW, thread_arm_cb, NULL, thread_ctx, child_uuid);
     *
     * All registered local + Thread endpoints are automatically announced during
     * MQTT Auto Configuration (`discover` -> `register`) and individually routed
     * for `arm`/`disarm`/`ack` and `fire`/`silence`.
     */
}

static void set_led_cached(uint8_t r, uint8_t g, uint8_t b)
{
    static bool s_has_color = false;
    static uint8_t s_last_r = 0;
    static uint8_t s_last_g = 0;
    static uint8_t s_last_b = 0;

    if (s_has_color && s_last_r == r && s_last_g == g && s_last_b == b) {
        return;
    }

    s_has_color = true;
    s_last_r = r;
    s_last_g = g;
    s_last_b = b;

    if (r == 0 && g == 0 && b == 0) {
        status_led_off();
    } else {
        status_led_set_rgb(r, g, b);
    }
}

static void update_status_led(uint8_t brightness, int64_t now_us)
{
    static int s_last_state = -1;

    if (now_us < s_flash_until_us) {
        set_led_cached(brightness, brightness, brightness);
        return;
    }

    bool wifi_ok = wanaka_wifi_is_connected();
    bool mqtt_ok = wanaka_mqtt_is_connected();
    int state = (wifi_ok && mqtt_ok) ? 2 : ((wifi_ok || mqtt_ok) ? 1 : 0);

    if (state != s_last_state) {
        s_last_state = state;
        const char *color_name = (state == 2) ? "GREEN" : ((state == 1) ? "YELLOW" : "RED");
        ESP_LOGI(TAG, "Status LED -> %s (wifi=%d, mqtt=%d)", color_name, wifi_ok ? 1 : 0, mqtt_ok ? 1 : 0);
    }

    if (state == 2) {
        /* Fixed Green: both Wi-Fi and MQTT connected */
        set_led_cached(0, brightness, 0);
    } else if (state == 1) {
        /* Fixed Yellow: only Wi-Fi or only MQTT connected */
        set_led_cached(brightness, brightness, 0);
    } else {
        /* Fixed Red: neither Wi-Fi nor MQTT connected */
        set_led_cached(brightness, 0, 0);
    }
}

void app_main(void)
{
    esp_chip_info_t chip_info;
    esp_chip_info(&chip_info);

    ESP_LOGI(TAG, "Wanaka Sensor starting (target=%s, cores=%d, rev=%d.%d)",
             CONFIG_IDF_TARGET,
             chip_info.cores,
             chip_info.revision / 100,
             chip_info.revision % 100);

    ESP_ERROR_CHECK(init_nvs());
    ESP_ERROR_CHECK(status_led_init(CONFIG_WANAKA_LED_GPIO));
    ESP_ERROR_CHECK(wanaka_endpoints_init());

    register_local_endpoints();

    configure_input_gpio(CONFIG_WANAKA_TEST_BUTTON_GPIO);

    const char *subnet_mode =
#if defined(CONFIG_WANAKA_SUBNET_ZIGBEE)
        "Zigbee 3.0 Coordinator + IAS Zone";
#elif defined(CONFIG_WANAKA_SUBNET_THREAD)
        "Thread (OpenThread 802.15.4)";
#else
        "None (Wi-Fi + Local GPIO only)";
#endif

    ESP_LOGI(TAG, "Registered %u local endpoint(s) (location='%s', broker='%s', 802.15.4='%s')",
             (unsigned)wanaka_endpoints_count(),
             CONFIG_WANAKA_NODE_LOCATION,
             CONFIG_WANAKA_MQTT_BROKER_URI,
             subnet_mode);

    esp_err_t wifi_err = wanaka_wifi_start(on_wifi_state_change);
    if (wifi_err != ESP_OK && wifi_err != ESP_ERR_INVALID_STATE) {
        ESP_ERROR_CHECK(wifi_err);
    }

    ESP_ERROR_CHECK(wanaka_zigbee_start());
    ESP_ERROR_CHECK(wanaka_thread_start());

    const uint8_t brightness = (uint8_t)CONFIG_WANAKA_LED_BRIGHTNESS;
    const TickType_t poll_ticks = pdMS_TO_TICKS(50);

    bool prev_test_btn_pressed = false;
    int64_t last_test_alert_us = 0;

#if CONFIG_WANAKA_PRIMARY_SENSOR_ENABLE && (CONFIG_WANAKA_PRIMARY_SENSOR_GPIO >= 0)
    bool prev_sensor_triggered = false;
    int64_t last_sensor_alert_us = 0;
#endif

    while (true) {
        int64_t now_us = esp_timer_get_time();

        /* Built-in BOOT button test trigger (active-low, 1.5 s cooldown) */
#if CONFIG_WANAKA_TEST_BUTTON_GPIO >= 0
        bool btn_pressed = (gpio_get_level((gpio_num_t)CONFIG_WANAKA_TEST_BUTTON_GPIO) == 0);
        if (btn_pressed && !prev_test_btn_pressed && (now_us - last_test_alert_us > 1500000)) {
            last_test_alert_us = now_us;
            if (s_primary_sensor_uuid[0] != '\0' && wanaka_mqtt_is_connected()) {
                ESP_LOGW(TAG, "BOOT test button pressed -> publishing test alert");
                wanaka_mqtt_publish_alert(s_primary_sensor_uuid, "Test alert triggered via BOOT button");
            } else {
                ESP_LOGW(TAG, "BOOT test button pressed (MQTT not connected yet)");
            }
        }
        prev_test_btn_pressed = btn_pressed;
#endif

        /* Optional wired primary sensor input GPIO (active-low with pull-up) */
#if CONFIG_WANAKA_PRIMARY_SENSOR_ENABLE && (CONFIG_WANAKA_PRIMARY_SENSOR_GPIO >= 0)
        bool triggered = (gpio_get_level((gpio_num_t)CONFIG_WANAKA_PRIMARY_SENSOR_GPIO) == 0);
        if (triggered && !prev_sensor_triggered && (now_us - last_sensor_alert_us > 1500000)) {
            last_sensor_alert_us = now_us;
            if (wanaka_mqtt_is_connected()) {
                char msg[96];
                snprintf(msg, sizeof(msg), "%s triggered", CONFIG_WANAKA_PRIMARY_SENSOR_NAME);
                wanaka_mqtt_publish_alert(s_primary_sensor_uuid, msg);
            }
        }
        prev_sensor_triggered = triggered;
#endif

        update_status_led(brightness, now_us);
        vTaskDelay(poll_ticks);
    }
}
