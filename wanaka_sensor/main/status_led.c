#include "status_led.h"

#include "esp_log.h"
#include "led_strip.h"
#include "sdkconfig.h"

#define STATUS_LED_COUNT          1
#define STATUS_LED_RMT_RES_HZ     (10 * 1000 * 1000) // 10 MHz (0.1 us tick)

static const char *TAG = "status_led";
static led_strip_handle_t s_led_strip = NULL;

esp_err_t status_led_init(int gpio_num)
{
    if (s_led_strip != NULL) {
        return ESP_OK;
    }

    led_strip_config_t strip_config = {
        .strip_gpio_num = gpio_num,
        .max_leds = STATUS_LED_COUNT,
        .led_model = LED_MODEL_WS2812,
#ifdef CONFIG_WANAKA_LED_COLOR_ORDER_GRB
        .color_component_format = LED_STRIP_COLOR_COMPONENT_FMT_GRB,
#else
        .color_component_format = LED_STRIP_COLOR_COMPONENT_FMT_RGB,
#endif
        .flags = {
            .invert_out = false,
        },
    };

    led_strip_rmt_config_t rmt_config = {
        .clk_src = RMT_CLK_SRC_DEFAULT,
        .resolution_hz = STATUS_LED_RMT_RES_HZ,
        .mem_block_symbols = 0,
        .flags = {
            .with_dma = false,
        },
    };

    esp_err_t err = led_strip_new_rmt_device(&strip_config, &rmt_config, &s_led_strip);
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "Failed to create RMT LED strip on GPIO %d: %s", gpio_num, esp_err_to_name(err));
        return err;
    }

    ESP_LOGI(TAG, "Initialized WS2812 status LED on GPIO %d", gpio_num);
    return led_strip_clear(s_led_strip);
}

esp_err_t status_led_set_rgb(uint8_t red, uint8_t green, uint8_t blue)
{
    if (s_led_strip == NULL) {
        return ESP_ERR_INVALID_STATE;
    }

    esp_err_t err = led_strip_set_pixel(s_led_strip, 0, red, green, blue);
    if (err != ESP_OK) {
        return err;
    }

    return led_strip_refresh(s_led_strip);
}

esp_err_t status_led_off(void)
{
    if (s_led_strip == NULL) {
        return ESP_ERR_INVALID_STATE;
    }

    return led_strip_clear(s_led_strip);
}
