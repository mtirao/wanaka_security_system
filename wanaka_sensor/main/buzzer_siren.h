#pragma once

#include <stdbool.h>
#include <stdint.h>

#include "esp_err.h"

#ifdef __cplusplus
extern "C" {
#endif

/**
 * @brief Initialize an optional local buzzer or siren output.
 *
 * @param gpio_num Output GPIO pin, or -1 for LED-only visual siren (no GPIO driven).
 * @param use_pwm  true for passive piezo buzzer (LEDC square wave), false for active buzzer/relay GPIO.
 * @param freq_hz  PWM tone frequency in Hz when use_pwm is true (e.g. 2700 Hz).
 */
esp_err_t buzzer_siren_init(int gpio_num, bool use_pwm, uint32_t freq_hz);

/**
 * @brief Turn the local buzzer/siren ON or OFF.
 */
esp_err_t buzzer_siren_set_active(bool active);

/**
 * @brief Returns true if the local buzzer/siren is currently firing.
 */
bool buzzer_siren_is_active(void);

#ifdef __cplusplus
}
#endif
