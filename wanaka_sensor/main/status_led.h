#pragma once

#include <stdint.h>
#include "esp_err.h"

#ifdef __cplusplus
extern "C" {
#endif

/**
 * @brief Initialize the onboard addressable WS2812 RGB status LED via RMT.
 *
 * @param gpio_num GPIO pin connected to the WS2812 data line (e.g. GPIO 8 on ESP32-C6-DevKitC-1).
 * @return ESP_OK on success, or an ESP-IDF error code.
 */
esp_err_t status_led_init(int gpio_num);

/**
 * @brief Set the status LED color using 8-bit RGB channels (0-255 each).
 */
esp_err_t status_led_set_rgb(uint8_t red, uint8_t green, uint8_t blue);

/**
 * @brief Turn off the status LED.
 */
esp_err_t status_led_off(void);

#ifdef __cplusplus
}
#endif
