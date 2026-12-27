#include "buzzer_siren.h"

#include "driver/gpio.h"
#include "driver/ledc.h"
#include "esp_log.h"

static const char *TAG = "buzzer_siren";

static int s_gpio_num = -1;
static bool s_use_pwm = false;
static bool s_active = false;
static bool s_initialized = false;

esp_err_t buzzer_siren_init(int gpio_num, bool use_pwm, uint32_t freq_hz)
{
    s_gpio_num = gpio_num;
    s_use_pwm = use_pwm;
    s_active = false;

    if (gpio_num < 0) {
        s_initialized = true;
        ESP_LOGI(TAG, "Local siren initialized in visual-only mode (no buzzer GPIO configured)");
        return ESP_OK;
    }

    if (use_pwm) {
        ledc_timer_config_t timer_cfg = {
            .speed_mode = LEDC_LOW_SPEED_MODE,
            .duty_resolution = LEDC_TIMER_10_BIT,
            .timer_num = LEDC_TIMER_0,
            .freq_hz = freq_hz > 0 ? freq_hz : 2700,
            .clk_cfg = LEDC_AUTO_CLK,
        };
        esp_err_t err = ledc_timer_config(&timer_cfg);
        if (err != ESP_OK) {
            ESP_LOGE(TAG, "Failed to configure LEDC timer for buzzer: %s", esp_err_to_name(err));
            return err;
        }

        ledc_channel_config_t ch_cfg = {
            .gpio_num = gpio_num,
            .speed_mode = LEDC_LOW_SPEED_MODE,
            .channel = LEDC_CHANNEL_0,
            .intr_type = LEDC_INTR_DISABLE,
            .timer_sel = LEDC_TIMER_0,
            .duty = 0,
            .hpoint = 0,
        };
        err = ledc_channel_config(&ch_cfg);
        if (err != ESP_OK) {
            ESP_LOGE(TAG, "Failed to configure LEDC channel on GPIO %d: %s", gpio_num, esp_err_to_name(err));
            return err;
        }
        ESP_LOGI(TAG, "Initialized passive PWM buzzer/siren on GPIO %d (%lu Hz)",
                 gpio_num, (unsigned long)timer_cfg.freq_hz);
    } else {
        gpio_config_t io_cfg = {
            .pin_bit_mask = (1ULL << gpio_num),
            .mode = GPIO_MODE_OUTPUT,
            .pull_up_en = GPIO_PULLUP_DISABLE,
            .pull_down_en = GPIO_PULLDOWN_DISABLE,
            .intr_type = GPIO_INTR_DISABLE,
        };
        esp_err_t err = gpio_config(&io_cfg);
        if (err != ESP_OK) {
            ESP_LOGE(TAG, "Failed to configure buzzer GPIO %d: %s", gpio_num, esp_err_to_name(err));
            return err;
        }
        gpio_set_level((gpio_num_t)gpio_num, 0);
        ESP_LOGI(TAG, "Initialized digital buzzer/siren output on GPIO %d", gpio_num);
    }

    s_initialized = true;
    return ESP_OK;
}

esp_err_t buzzer_siren_set_active(bool active)
{
    if (!s_initialized) {
        return ESP_ERR_INVALID_STATE;
    }

    s_active = active;

    if (s_gpio_num < 0) {
        ESP_LOGW(TAG, "Visual siren %s (no physical buzzer GPIO)", active ? "ON" : "OFF");
        return ESP_OK;
    }

    if (s_use_pwm) {
        /* 50% duty cycle on 10-bit resolution (512 / 1024) when active */
        uint32_t duty = active ? 512 : 0;
        esp_err_t err = ledc_set_duty(LEDC_LOW_SPEED_MODE, LEDC_CHANNEL_0, duty);
        if (err == ESP_OK) {
            err = ledc_update_duty(LEDC_LOW_SPEED_MODE, LEDC_CHANNEL_0);
        }
        return err;
    }

    return gpio_set_level((gpio_num_t)s_gpio_num, active ? 1 : 0);
}

bool buzzer_siren_is_active(void)
{
    return s_active;
}
