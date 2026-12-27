#include "wanaka_zigbee.h"

#include "sdkconfig.h"

#ifndef CONFIG_WANAKA_SUBNET_ZIGBEE

esp_err_t wanaka_zigbee_start(void)
{
    return ESP_OK;
}

esp_err_t wanaka_zigbee_permit_join(uint8_t duration_sec)
{
    (void)duration_sec;
    return ESP_OK;
}

bool wanaka_zigbee_is_ready(void)
{
    return false;
}

#else /* CONFIG_WANAKA_SUBNET_ZIGBEE */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "esp_log.h"
#include "esp_zigbee.h"
#include "ezbee/zha.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"

#include "wanaka_endpoints.h"
#include "wanaka_mqtt.h"

static const char *TAG = "wanaka_zigbee";

#define WANAKA_ZB_CIE_ENDPOINT      1
#define WANAKA_ZB_MAX_DEVICES       CONFIG_WANAKA_MAX_ENDPOINTS
#define WANAKA_ZB_TASK_STACK_SIZE   6144
#define WANAKA_ZB_TASK_PRIORITY     5

typedef struct {
    bool in_use;
    ezb_shortaddr_t short_addr;
    ezb_extaddr_t ieee_addr;
    uint8_t ep_id;
    uint8_t zone_id;
    uint16_t zone_type;
    uint16_t last_zone_status;
    bool has_zone_status;
    bool cie_written;
    bool enrolled;
    char model_name[40];
    char wanaka_uuid[WANAKA_UUID_STR_LEN];
} zb_ias_device_t;

static zb_ias_device_t s_devices[WANAKA_ZB_MAX_DEVICES];
static volatile bool s_zb_ready = false;
static uint8_t s_next_zone_id = 1;

static wanaka_sensor_type_t ias_zone_type_to_wanaka(uint16_t zone_type)
{
    switch (zone_type) {
        case EZB_ZCL_IAS_ZONE_ZONE_TYPE_MOTION_SENSOR:
        case EZB_ZCL_IAS_ZONE_ZONE_TYPE_VIBRATION_MOVEMENT_SENSOR:
            return WANAKA_SENSOR_MOTION;
        case EZB_ZCL_IAS_ZONE_ZONE_TYPE_FIRE_SENSOR:
        case EZB_ZCL_IAS_ZONE_ZONE_TYPE_CARBON_MONOXIDE_SENSOR:
            return WANAKA_SENSOR_SMOKE;
        case EZB_ZCL_IAS_ZONE_ZONE_TYPE_DOOR_WINDOW_HANDLE:
        case EZB_ZCL_IAS_ZONE_ZONE_TYPE_GLASS_BREAK_SENSOR:
            return WANAKA_SENSOR_WINDOW;
        case EZB_ZCL_IAS_ZONE_ZONE_TYPE_STANDARD_WARNING_DEVICE:
            return WANAKA_SENSOR_SIREN;
        case EZB_ZCL_IAS_ZONE_ZONE_TYPE_CONTACT_SWITCH:
        default:
            return WANAKA_SENSOR_DOOR;
    }
}

static zb_ias_device_t *find_device_by_short(ezb_shortaddr_t short_addr)
{
    for (int i = 0; i < WANAKA_ZB_MAX_DEVICES; i++) {
        if (s_devices[i].in_use && s_devices[i].short_addr == short_addr) {
            return &s_devices[i];
        }
    }
    return NULL;
}

static zb_ias_device_t *find_device_by_ieee(const ezb_extaddr_t *ieee)
{
    if (!ieee || ezb_eui64_is_invalid(ieee)) {
        return NULL;
    }
    for (int i = 0; i < WANAKA_ZB_MAX_DEVICES; i++) {
        if (s_devices[i].in_use && ezb_eui64_compare(&s_devices[i].ieee_addr, ieee)) {
            return &s_devices[i];
        }
    }
    return NULL;
}

static zb_ias_device_t *upsert_device(ezb_shortaddr_t short_addr, const ezb_extaddr_t *ieee)
{
    zb_ias_device_t *dev = NULL;

    if (ieee && !ezb_eui64_is_invalid(ieee)) {
        dev = find_device_by_ieee(ieee);
    }
    if (!dev) {
        dev = find_device_by_short(short_addr);
    }
    if (dev) {
        dev->short_addr = short_addr;
        if (ieee && !ezb_eui64_is_invalid(ieee)) {
            ezb_eui64_copy(&dev->ieee_addr, ieee);
        }
        return dev;
    }

    for (int i = 0; i < WANAKA_ZB_MAX_DEVICES; i++) {
        if (!s_devices[i].in_use) {
            dev = &s_devices[i];
            memset(dev, 0, sizeof(*dev));
            dev->in_use = true;
            dev->short_addr = short_addr;
            if (ieee && !ezb_eui64_is_invalid(ieee)) {
                ezb_eui64_copy(&dev->ieee_addr, ieee);
            }
            dev->ep_id = 1;
            dev->zone_id = s_next_zone_id++;
            if (s_next_zone_id == 0 || s_next_zone_id == 0xFF) {
                s_next_zone_id = 1;
            }
            dev->zone_type = EZB_ZCL_IAS_ZONE_ZONE_TYPE_CONTACT_SWITCH;
            return dev;
        }
    }

    ESP_LOGW(TAG, "Zigbee device table full (max=%d); ignoring short=0x%04x",
             WANAKA_ZB_MAX_DEVICES, short_addr);
    return NULL;
}

static void sync_device_to_wanaka_registry(zb_ias_device_t *dev)
{
    if (!dev || ezb_eui64_is_invalid(&dev->ieee_addr)) {
        return;
    }

    char display_name[WANAKA_NAME_MAX_LEN];
    if (dev->model_name[0] != '\0') {
        snprintf(display_name, sizeof(display_name), "%s (%02x%02x)",
                 dev->model_name, dev->ieee_addr.u8[1], dev->ieee_addr.u8[0]);
    } else {
        snprintf(display_name, sizeof(display_name), "Zigbee Sensor %02x%02x",
                 dev->ieee_addr.u8[1], dev->ieee_addr.u8[0]);
    }

    wanaka_sensor_type_t s_type = ias_zone_type_to_wanaka(dev->zone_type);

    esp_err_t err = wanaka_endpoints_register_zigbee_device(
        dev->ieee_addr.u8,
        dev->short_addr,
        dev->ep_id,
        display_name,
        CONFIG_WANAKA_NODE_LOCATION,
        s_type,
        NULL,
        NULL,
        NULL,
        dev->wanaka_uuid
    );

    if (err == ESP_OK) {
        wanaka_endpoint_t ep;
        if (wanaka_endpoints_find_by_uuid(dev->wanaka_uuid, &ep)) {
            wanaka_mqtt_announce_endpoint_if_discovering(&ep);
        }
    }
}

/* ---------------------------------------------------------------------------
 * Zigbee IAS Zone CIE Commissioning Sequence (Bind -> Write CIE -> Read Info)
 * --------------------------------------------------------------------------- */
static void send_bind_request(zb_ias_device_t *dev, uint16_t cluster_id)
{
    if (!dev || ezb_eui64_is_invalid(&dev->ieee_addr)) {
        return;
    }

    ezb_extaddr_t coord_ieee;
    ezb_nwk_get_extended_address(&coord_ieee);

    ezb_zdo_bind_req_t bind_req = {0};
    bind_req.dst_nwk_addr = dev->short_addr;
    ezb_eui64_copy(&bind_req.field.src_addr, &dev->ieee_addr);
    bind_req.field.src_ep = dev->ep_id;
    bind_req.field.cluster_id = cluster_id;
    bind_req.field.dst_addr_mode = EZB_ADDR_MODE_EXT;
    ezb_eui64_copy(&bind_req.field.dst_addr.extended_addr, &coord_ieee);
    bind_req.field.dst_ep = WANAKA_ZB_CIE_ENDPOINT;

    ezb_err_t err = ezb_zdo_bind_req(&bind_req);
    ESP_LOGI(TAG, "ZDO Bind_req short=0x%04x ep=%u cluster=0x%04x -> err=0x%x",
             dev->short_addr, dev->ep_id, cluster_id, (unsigned)err);
}

static void send_write_ias_cie_address(zb_ias_device_t *dev)
{
    if (!dev) {
        return;
    }

    ezb_extaddr_t coord_ieee;
    ezb_nwk_get_extended_address(&coord_ieee);

    ezb_zcl_attribute_t cie_attr = {
        .id = EZB_ZCL_ATTR_IAS_ZONE_IAS_CIE_ADDRESS_ID,
        .data = {
            .type = EZB_ZCL_ATTR_TYPE_EUI64,
            .size = sizeof(coord_ieee.u8),
            .value = coord_ieee.u8,
        },
    };

    ezb_zcl_write_attr_cmd_t write_cmd = {0};
    write_cmd.cmd_ctrl.dst_addr = EZB_ADDRESS_SHORT(dev->short_addr);
    write_cmd.cmd_ctrl.dst_ep = dev->ep_id;
    write_cmd.cmd_ctrl.src_ep = WANAKA_ZB_CIE_ENDPOINT;
    write_cmd.cmd_ctrl.cluster_id = EZB_ZCL_CLUSTER_ID_IAS_ZONE;
    write_cmd.cmd_ctrl.fc.direction = EZB_ZCL_CMD_DIRECTION_TO_SRV;
    write_cmd.payload.attr_number = 1;
    write_cmd.payload.attr_field = &cie_attr;

    ezb_err_t err = ezb_zcl_write_attr_cmd_req(&write_cmd);
    dev->cie_written = (err == EZB_ERR_NONE);
    ESP_LOGI(TAG, "Write IAS_CIE_Address to short=0x%04x ep=%u -> err=0x%x",
             dev->short_addr, dev->ep_id, (unsigned)err);
}

static void send_read_ias_zone_attrs(zb_ias_device_t *dev)
{
    if (!dev) {
        return;
    }

    uint16_t attrs[] = {
        EZB_ZCL_ATTR_IAS_ZONE_ZONE_TYPE_ID,
        EZB_ZCL_ATTR_IAS_ZONE_ZONE_STATUS_ID,
    };

    ezb_zcl_read_attr_cmd_t read_cmd = {0};
    read_cmd.cmd_ctrl.dst_addr = EZB_ADDRESS_SHORT(dev->short_addr);
    read_cmd.cmd_ctrl.dst_ep = dev->ep_id;
    read_cmd.cmd_ctrl.src_ep = WANAKA_ZB_CIE_ENDPOINT;
    read_cmd.cmd_ctrl.cluster_id = EZB_ZCL_CLUSTER_ID_IAS_ZONE;
    read_cmd.cmd_ctrl.fc.direction = EZB_ZCL_CMD_DIRECTION_TO_SRV;
    read_cmd.payload.attr_number = (uint8_t)(sizeof(attrs) / sizeof(attrs[0]));
    read_cmd.payload.attr_field = attrs;

    ezb_zcl_read_attr_cmd_req(&read_cmd);
}

static void send_read_basic_model(zb_ias_device_t *dev)
{
    if (!dev) {
        return;
    }

    uint16_t attrs[] = {
        EZB_ZCL_ATTR_BASIC_MODEL_IDENTIFIER_ID,
    };

    ezb_zcl_read_attr_cmd_t read_cmd = {0};
    read_cmd.cmd_ctrl.dst_addr = EZB_ADDRESS_SHORT(dev->short_addr);
    read_cmd.cmd_ctrl.dst_ep = dev->ep_id;
    read_cmd.cmd_ctrl.src_ep = WANAKA_ZB_CIE_ENDPOINT;
    read_cmd.cmd_ctrl.cluster_id = EZB_ZCL_CLUSTER_ID_BASIC;
    read_cmd.cmd_ctrl.fc.direction = EZB_ZCL_CMD_DIRECTION_TO_SRV;
    read_cmd.payload.attr_number = 1;
    read_cmd.payload.attr_field = attrs;

    ezb_zcl_read_attr_cmd_req(&read_cmd);
}

static void simple_desc_cb(const ezb_zdo_simple_desc_req_result_t *result, void *user_ctx)
{
    (void)user_ctx;
    if (!result || result->error != EZB_ERR_NONE || !result->rsp ||
        result->rsp->status != EZB_ZDP_STATUS_SUCCESS) {
        return;
    }

    ezb_shortaddr_t short_addr = result->rsp->nwk_addr_of_interest;
    const ezb_af_simple_desc_t *desc = &result->rsp->desc;

    bool has_ias_zone = false;
    bool has_power_cfg = false;

    for (uint8_t i = 0; i < desc->app_input_cluster_count; i++) {
        uint16_t cid = desc->app_cluster_list[i];
        if (cid == EZB_ZCL_CLUSTER_ID_IAS_ZONE) {
            has_ias_zone = true;
        } else if (cid == EZB_ZCL_CLUSTER_ID_POWER_CONFIG) {
            has_power_cfg = true;
        }
    }

    ESP_LOGI(TAG, "SimpleDesc short=0x%04x ep=%u dev_id=0x%04x (ias_zone=%d, power_cfg=%d)",
             short_addr, desc->ep_id, desc->app_device_id,
             has_ias_zone ? 1 : 0, has_power_cfg ? 1 : 0);

    if (!has_ias_zone) {
        return;
    }

    ezb_extaddr_t ieee = {0};
    ezb_address_extended_by_short(short_addr, &ieee);
    zb_ias_device_t *dev = upsert_device(short_addr, &ieee);
    if (!dev) {
        return;
    }

    dev->ep_id = desc->ep_id;

    /* Commission IAS Zone sensor (required by SONOFF SNZB-04PR2 and standard ZCL IAS Zone devices) */
    send_bind_request(dev, EZB_ZCL_CLUSTER_ID_IAS_ZONE);
    if (has_power_cfg) {
        send_bind_request(dev, EZB_ZCL_CLUSTER_ID_POWER_CONFIG);
    }
    send_write_ias_cie_address(dev);
    send_read_basic_model(dev);
    send_read_ias_zone_attrs(dev);

    sync_device_to_wanaka_registry(dev);
}

static void active_ep_cb(const ezb_zdo_active_ep_req_result_t *result, void *user_ctx)
{
    (void)user_ctx;
    if (!result || result->error != EZB_ERR_NONE || !result->rsp ||
        result->rsp->status != EZB_ZDP_STATUS_SUCCESS) {
        return;
    }

    ezb_shortaddr_t short_addr = result->rsp->nwk_addr_of_interest;
    ESP_LOGI(TAG, "ActiveEP short=0x%04x count=%u", short_addr, result->rsp->active_ep_count);

    for (uint8_t i = 0; i < result->rsp->active_ep_count; i++) {
        ezb_zdo_simple_desc_req_t sd_req = {
            .dst_nwk_addr = short_addr,
            .field = {
                .nwk_addr_of_interest = short_addr,
                .endpoint = result->rsp->active_ep_list[i],
            },
            .cb = simple_desc_cb,
            .user_ctx = NULL,
        };
        ezb_zdo_simple_desc_req(&sd_req);
    }
}

/* ---------------------------------------------------------------------------
 * ZCL Action Handler: IAS Zone Enroll, Status Notifications, Model & Battery
 * --------------------------------------------------------------------------- */
static void handle_ias_zone_enroll_req(ezb_zcl_ias_zone_enroll_req_message_t *msg)
{
    if (!msg || !msg->in.header) {
        return;
    }

    ezb_shortaddr_t short_addr = msg->in.header->src_addr.u.short_addr;
    uint8_t src_ep = msg->in.header->src_ep;

    ezb_extaddr_t ieee = {0};
    ezb_address_extended_by_short(short_addr, &ieee);
    zb_ias_device_t *dev = upsert_device(short_addr, &ieee);
    if (!dev) {
        return;
    }

    dev->ep_id = src_ep;
    dev->zone_type = msg->in.payload.zone_type;
    dev->enrolled = true;

    ESP_LOGI(TAG, "IAS Zone Enroll Request from short=0x%04x ep=%u zone_type=0x%04x manuf=0x%04x -> assigning zone_id=%u",
             short_addr, src_ep, msg->in.payload.zone_type, msg->in.payload.manuf_code, dev->zone_id);

    ezb_zcl_ias_zone_enroll_rsp_cmd_t rsp = {0};
    rsp.cmd_ctrl.dst_addr = EZB_ADDRESS_SHORT(short_addr);
    rsp.cmd_ctrl.dst_ep = src_ep;
    rsp.cmd_ctrl.src_ep = WANAKA_ZB_CIE_ENDPOINT;
    rsp.payload.enroll_rsp_code = EZB_ZCL_IAS_ZONE_ENROLL_RESPONSE_CODE_SUCCESS;
    rsp.payload.zone_id = dev->zone_id;

    ezb_err_t err = ezb_zcl_ias_zone_enroll_cmd_resp(&rsp);
    ESP_LOGI(TAG, "Sent IAS Zone Enroll Response (zone_id=%u) -> err=0x%x",
             dev->zone_id, (unsigned)err);

    sync_device_to_wanaka_registry(dev);
    msg->out.result = EZB_ZCL_STATUS_SUCCESS;
}

static void handle_ias_zone_status_change(ezb_zcl_ias_zone_status_change_notif_message_t *msg)
{
    if (!msg || !msg->in.header) {
        return;
    }

    ezb_shortaddr_t short_addr = msg->in.header->src_addr.u.short_addr;
    uint8_t src_ep = msg->in.header->src_ep;
    uint16_t status = msg->in.payload.zone_status;

    ezb_extaddr_t ieee = {0};
    ezb_address_extended_by_short(short_addr, &ieee);
    zb_ias_device_t *dev = upsert_device(short_addr, &ieee);
    if (!dev) {
        return;
    }

    dev->ep_id = src_ep;
    if (dev->wanaka_uuid[0] == '\0') {
        sync_device_to_wanaka_registry(dev);
    }

    uint16_t prev = dev->has_zone_status ? dev->last_zone_status : 0;
    dev->last_zone_status = status;
    dev->has_zone_status = true;

    const char *label = (dev->model_name[0] != '\0') ? dev->model_name : "Zigbee IAS Sensor";

    ESP_LOGI(TAG, "IAS Zone Status [%s short=0x%04x]: status=0x%04x (prev=0x%04x) alarm1=%d alarm2=%d tamper=%d batt=%d trouble=%d",
             label, short_addr, status, prev,
             (status & EZB_ZCL_IAS_ZONE_ZONE_STATUS_ALARM1) ? 1 : 0,
             (status & EZB_ZCL_IAS_ZONE_ZONE_STATUS_ALARM2) ? 1 : 0,
             (status & EZB_ZCL_IAS_ZONE_ZONE_STATUS_TAMPER) ? 1 : 0,
             (status & EZB_ZCL_IAS_ZONE_ZONE_STATUS_BATTERY) ? 1 : 0,
             (status & EZB_ZCL_IAS_ZONE_ZONE_STATUS_TROUBLE) ? 1 : 0);

    if (dev->wanaka_uuid[0] == '\0' || !wanaka_mqtt_is_connected()) {
        msg->out.result = EZB_ZCL_STATUS_SUCCESS;
        return;
    }

    char evt_msg[96];

    /* Rising edge on Alarm1 or Alarm2 -> publish `alert` */
    uint16_t alarm_mask = EZB_ZCL_IAS_ZONE_ZONE_STATUS_ALARM1 | EZB_ZCL_IAS_ZONE_ZONE_STATUS_ALARM2;
    if ((status & alarm_mask) && !(prev & alarm_mask)) {
        snprintf(evt_msg, sizeof(evt_msg), "%s triggered", label);
        wanaka_mqtt_publish_alert(dev->wanaka_uuid, evt_msg);
    }

    /* Rising edge on Tamper -> publish `fail` */
    if ((status & EZB_ZCL_IAS_ZONE_ZONE_STATUS_TAMPER) &&
        !(prev & EZB_ZCL_IAS_ZONE_ZONE_STATUS_TAMPER)) {
        snprintf(evt_msg, sizeof(evt_msg), "%s tamper switch triggered", label);
        wanaka_mqtt_publish_fail(dev->wanaka_uuid, evt_msg);
    }

    /* Rising edge on Trouble -> publish `fail` */
    if ((status & EZB_ZCL_IAS_ZONE_ZONE_STATUS_TROUBLE) &&
        !(prev & EZB_ZCL_IAS_ZONE_ZONE_STATUS_TROUBLE)) {
        snprintf(evt_msg, sizeof(evt_msg), "%s sensor fault detected", label);
        wanaka_mqtt_publish_fail(dev->wanaka_uuid, evt_msg);
    }

    /* Rising edge on Battery Low / Defect -> publish `warn` */
    uint16_t batt_mask = EZB_ZCL_IAS_ZONE_ZONE_STATUS_BATTERY | EZB_ZCL_IAS_ZONE_ZONE_STATUS_BATTERY_DEFECT;
    if ((status & batt_mask) && !(prev & batt_mask)) {
        snprintf(evt_msg, sizeof(evt_msg), "%s battery low", label);
        wanaka_mqtt_publish_warn(dev->wanaka_uuid, evt_msg);
    }

    msg->out.result = EZB_ZCL_STATUS_SUCCESS;
}

static void handle_read_attr_rsp(ezb_zcl_cmd_read_attr_rsp_message_t *msg)
{
    if (!msg || !msg->in.header) {
        return;
    }

    ezb_shortaddr_t short_addr = msg->in.header->src_addr.u.short_addr;
    zb_ias_device_t *dev = find_device_by_short(short_addr);
    if (!dev) {
        return;
    }

    bool updated = false;
    for (ezb_zcl_read_attr_rsp_variable_t *v = msg->in.variables; v != NULL; v = v->next) {
        if (v->status != EZB_ZCL_STATUS_SUCCESS || !v->attr_value) {
            continue;
        }

        if (msg->info.cluster_id == EZB_ZCL_CLUSTER_ID_BASIC &&
            v->attr_id == EZB_ZCL_ATTR_BASIC_MODEL_IDENTIFIER_ID) {
            /* ZCL character string: first byte is length */
            const uint8_t *zstr = (const uint8_t *)v->attr_value;
            uint8_t slen = zstr[0];
            if (slen > 0 && slen < sizeof(dev->model_name)) {
                memcpy(dev->model_name, &zstr[1], slen);
                dev->model_name[slen] = '\0';
                ESP_LOGI(TAG, "Zigbee short=0x%04x ModelIdentifier='%s'", short_addr, dev->model_name);
                updated = true;
            }
        } else if (msg->info.cluster_id == EZB_ZCL_CLUSTER_ID_IAS_ZONE &&
                   v->attr_id == EZB_ZCL_ATTR_IAS_ZONE_ZONE_TYPE_ID) {
            uint16_t zt = *(const uint16_t *)v->attr_value;
            dev->zone_type = zt;
            ESP_LOGI(TAG, "Zigbee short=0x%04x ZoneType=0x%04x -> %s",
                     short_addr, zt, wanaka_sensor_type_to_str(ias_zone_type_to_wanaka(zt)));
            updated = true;
        } else if (msg->info.cluster_id == EZB_ZCL_CLUSTER_ID_IAS_ZONE &&
                   v->attr_id == EZB_ZCL_ATTR_IAS_ZONE_ZONE_STATUS_ID) {
            dev->last_zone_status = *(const uint16_t *)v->attr_value;
            dev->has_zone_status = true;
        }
    }

    if (updated) {
        sync_device_to_wanaka_registry(dev);
    }

    msg->out.result = EZB_ZCL_STATUS_SUCCESS;
}

static void handle_report_attr(ezb_zcl_cmd_report_attr_message_t *msg)
{
    if (!msg || !msg->in.header) {
        return;
    }

    if (msg->info.cluster_id != EZB_ZCL_CLUSTER_ID_POWER_CONFIG) {
        msg->out.result = EZB_ZCL_STATUS_SUCCESS;
        return;
    }

    ezb_shortaddr_t short_addr = msg->in.header->src_addr.u.short_addr;
    zb_ias_device_t *dev = find_device_by_short(short_addr);
    if (!dev || dev->wanaka_uuid[0] == '\0') {
        msg->out.result = EZB_ZCL_STATUS_SUCCESS;
        return;
    }

    for (ezb_zcl_report_attr_variable_t *v = msg->in.variables; v != NULL; v = v->next) {
        if (v->attr_id == EZB_ZCL_ATTR_POWER_CONFIG_BATTERY_PERCENTAGE_REMAINING_ID && v->attr_value) {
            uint8_t half_pct = *(const uint8_t *)v->attr_value;
            if (half_pct != 0xFF) {
                uint8_t pct = half_pct / 2;
                ESP_LOGI(TAG, "Zigbee short=0x%04x battery=%u%%", short_addr, (unsigned)pct);
                if (pct <= 15 && wanaka_mqtt_is_connected()) {
                    char wmsg[80];
                    snprintf(wmsg, sizeof(wmsg), "Battery low (%u%%)", (unsigned)pct);
                    wanaka_mqtt_publish_warn(dev->wanaka_uuid, wmsg);
                }
            }
        }
    }

    msg->out.result = EZB_ZCL_STATUS_SUCCESS;
}

static void zb_core_action_handler(ezb_zcl_core_action_callback_id_t callback_id, void *message)
{
    switch (callback_id) {
        case EZB_ZCL_CORE_IAS_ZONE_ENROLL_CB_ID:
            handle_ias_zone_enroll_req((ezb_zcl_ias_zone_enroll_req_message_t *)message);
            break;

        case EZB_ZCL_CORE_IAS_ZONE_STATUS_CHANGE_NOTIF_CB_ID:
            handle_ias_zone_status_change((ezb_zcl_ias_zone_status_change_notif_message_t *)message);
            break;

        case EZB_ZCL_CORE_READ_ATTR_RSP_CB_ID:
            handle_read_attr_rsp((ezb_zcl_cmd_read_attr_rsp_message_t *)message);
            break;

        case EZB_ZCL_CORE_REPORT_ATTR_CB_ID:
            handle_report_attr((ezb_zcl_cmd_report_attr_message_t *)message);
            break;

        default:
            break;
    }
}

/* ---------------------------------------------------------------------------
 * Zigbee Application Signal Handler (Formation, Steering, Device Announce)
 * --------------------------------------------------------------------------- */
static bool zb_app_signal_handler(const ezb_app_signal_t *app_signal)
{
    ezb_app_signal_type_t sig = ezb_app_signal_get_type(app_signal);
    const void *params = ezb_app_signal_get_params(app_signal);

    switch (sig) {
        case EZB_ZDO_SIGNAL_SKIP_STARTUP:
            ESP_LOGI(TAG, "Zigbee stack initialized; starting BDB commissioning");
            ezb_bdb_start_top_level_commissioning(EZB_BDB_MODE_INITIALIZATION);
            return true;

        case EZB_BDB_SIGNAL_DEVICE_FIRST_START:
        case EZB_BDB_SIGNAL_DEVICE_REBOOT: {
            const ezb_bdb_signal_simple_params_t *p = (const ezb_bdb_signal_simple_params_t *)params;
            if (!p || p->status != EZB_BDB_STATUS_SUCCESS) {
                ESP_LOGW(TAG, "Zigbee BDB init status=%u; retrying formation", p ? p->status : 0xFF);
                ezb_bdb_start_top_level_commissioning(EZB_BDB_MODE_NETWORK_FORMATION);
                return true;
            }
            if (ezb_bdb_is_factory_new()) {
                ESP_LOGI(TAG, "Factory-new Zigbee Coordinator: forming network...");
                ezb_bdb_start_top_level_commissioning(EZB_BDB_MODE_NETWORK_FORMATION);
            } else {
                s_zb_ready = true;
                ESP_LOGI(TAG, "Zigbee Coordinator resumed (PAN=0x%04x, channel=%u)",
                         ezb_nwk_get_panid(), ezb_nwk_get_current_channel());
#if CONFIG_WANAKA_ZIGBEE_PERMIT_JOIN_ON_BOOT_SEC > 0
                ezb_bdb_open_network(CONFIG_WANAKA_ZIGBEE_PERMIT_JOIN_ON_BOOT_SEC);
#endif
            }
            return true;
        }

        case EZB_BDB_SIGNAL_FORMATION: {
            const ezb_bdb_signal_simple_params_t *p = (const ezb_bdb_signal_simple_params_t *)params;
            if (p && p->status == EZB_BDB_STATUS_SUCCESS) {
                s_zb_ready = true;
                ESP_LOGI(TAG, "Zigbee 3.0 network formed (PAN=0x%04x, channel=%u)",
                         ezb_nwk_get_panid(), ezb_nwk_get_current_channel());
                ezb_bdb_start_top_level_commissioning(EZB_BDB_MODE_NETWORK_STEERING);
#if CONFIG_WANAKA_ZIGBEE_PERMIT_JOIN_ON_BOOT_SEC > 0
                ezb_bdb_open_network(CONFIG_WANAKA_ZIGBEE_PERMIT_JOIN_ON_BOOT_SEC);
#endif
            } else {
                ESP_LOGW(TAG, "Zigbee network formation failed (status=%u); retrying",
                         p ? p->status : 0xFF);
                ezb_bdb_start_top_level_commissioning(EZB_BDB_MODE_NETWORK_FORMATION);
            }
            return true;
        }

        case EZB_NWK_SIGNAL_PERMIT_JOIN_STATUS: {
            const ezb_nwk_signal_permit_join_status_params_t *p =
                (const ezb_nwk_signal_permit_join_status_params_t *)params;
            if (p && p->duration > 0) {
                ESP_LOGI(TAG, "Zigbee network OPEN for pairing (%u seconds) — put SNZB-04PR2 in pairing mode now",
                         (unsigned)p->duration);
            } else {
                ESP_LOGI(TAG, "Zigbee network CLOSED for pairing");
            }
            return true;
        }

        case EZB_ZDO_SIGNAL_DEVICE_ANNCE: {
            const ezb_zdo_signal_device_annce_params_t *p =
                (const ezb_zdo_signal_device_annce_params_t *)params;
            if (p) {
                ESP_LOGI(TAG, "Zigbee device joined/announced: short=0x%04x ieee=%02x:%02x:%02x:%02x:%02x:%02x:%02x:%02x",
                         p->short_addr,
                         p->device_addr.u8[7], p->device_addr.u8[6],
                         p->device_addr.u8[5], p->device_addr.u8[4],
                         p->device_addr.u8[3], p->device_addr.u8[2],
                         p->device_addr.u8[1], p->device_addr.u8[0]);

                upsert_device(p->short_addr, &p->device_addr);

                ezb_zdo_active_ep_req_t ep_req = {
                    .dst_nwk_addr = p->short_addr,
                    .field = {
                        .nwk_addr_of_interest = p->short_addr,
                    },
                    .cb = active_ep_cb,
                    .user_ctx = NULL,
                };
                ezb_zdo_active_ep_req(&ep_req);
            }
            return true;
        }

        case EZB_ZDO_SIGNAL_LEAVE_INDICATION: {
            const ezb_zdo_signal_leave_indication_params_t *p =
                (const ezb_zdo_signal_leave_indication_params_t *)params;
            if (p) {
                ESP_LOGW(TAG, "Zigbee device left network: short=0x%04x", p->short_addr);
            }
            return true;
        }

        default:
            ESP_LOGD(TAG, "Zigbee signal: %s (0x%04x)", ezb_app_signal_to_string(sig), (unsigned)sig);
            return false;
    }
}

static void register_cie_endpoint(void)
{
    ezb_af_device_desc_t dev_desc = ezb_af_create_device_desc();

    ezb_af_ep_config_t ep_cfg = {
        .ep_id = WANAKA_ZB_CIE_ENDPOINT,
        .app_profile_id = EZB_AF_HA_PROFILE_ID,
        .app_device_id = EZB_ZHA_IAS_CONTROL_INDICATING_EQUIPMENT_ID,
        .app_device_version = 0,
    };
    ezb_af_ep_desc_t ep_desc = ezb_af_create_endpoint_desc(&ep_cfg);

    /* Mandatory Coordinator / IAS CIE server clusters */
    ezb_af_endpoint_add_cluster_desc(ep_desc, ezb_zcl_basic_create_cluster_desc(NULL, EZB_ZCL_CLUSTER_SERVER));
    ezb_af_endpoint_add_cluster_desc(ep_desc, ezb_zcl_identify_create_cluster_desc(NULL, EZB_ZCL_CLUSTER_SERVER));

    /* Client clusters to read ModelIdentifier, battery %, and enroll/receive IAS Zone sensors */
    ezb_af_endpoint_add_cluster_desc(ep_desc, ezb_zcl_basic_create_cluster_desc(NULL, EZB_ZCL_CLUSTER_CLIENT));
    ezb_af_endpoint_add_cluster_desc(ep_desc, ezb_zcl_power_config_create_cluster_desc(NULL, EZB_ZCL_CLUSTER_CLIENT));
    ezb_af_endpoint_add_cluster_desc(ep_desc, ezb_zcl_ias_zone_create_cluster_desc(NULL, EZB_ZCL_CLUSTER_CLIENT));

    ezb_af_device_add_endpoint_desc(dev_desc, ep_desc);
    ezb_af_device_desc_register(dev_desc);
}

static void wanaka_zigbee_task(void *pvParameters)
{
    (void)pvParameters;

    esp_zigbee_config_t zb_cfg = {
        .device_config = {
            .device_type = EZB_NWK_DEVICE_TYPE_COORDINATOR,
            .install_code_policy = false,
            .zczr_config = {
                .max_children = CONFIG_WANAKA_ZIGBEE_MAX_CHILDREN,
            },
        },
        .platform_config = {
            .storage_partition_name = "nvs",
            .radio_config = {
                .radio_mode = ESP_ZIGBEE_RADIO_MODE_NATIVE,
            },
        },
    };

    ESP_ERROR_CHECK(esp_zigbee_init(&zb_cfg));
    ezb_app_signal_add_handler(zb_app_signal_handler);
    ezb_zcl_core_action_handler_register(zb_core_action_handler);
    register_cie_endpoint();

    ezb_bdb_set_primary_channel_set(CONFIG_WANAKA_ZIGBEE_CHANNEL_MASK);

    ESP_ERROR_CHECK(esp_zigbee_start(false));
    esp_zigbee_launch_mainloop();

    vTaskDelete(NULL);
}

esp_err_t wanaka_zigbee_start(void)
{
    memset(s_devices, 0, sizeof(s_devices));

    BaseType_t ok = xTaskCreate(
        wanaka_zigbee_task,
        "wanaka_zigbee",
        WANAKA_ZB_TASK_STACK_SIZE,
        NULL,
        WANAKA_ZB_TASK_PRIORITY,
        NULL
    );
    if (ok != pdPASS) {
        ESP_LOGE(TAG, "Failed to create Zigbee Coordinator task");
        return ESP_ERR_NO_MEM;
    }

    ESP_LOGI(TAG, "Started Zigbee 3.0 Coordinator + IAS Zone CIE (channel_mask=0x%08lx, max_children=%d)",
             (unsigned long)CONFIG_WANAKA_ZIGBEE_CHANNEL_MASK,
             CONFIG_WANAKA_ZIGBEE_MAX_CHILDREN);
    return ESP_OK;
}

esp_err_t wanaka_zigbee_permit_join(uint8_t duration_sec)
{
    if (!s_zb_ready) {
        ESP_LOGW(TAG, "Zigbee network not formed yet; cannot open Permit Join");
        return ESP_ERR_INVALID_STATE;
    }

    if (!esp_zigbee_lock_acquire(pdMS_TO_TICKS(2000))) {
        ESP_LOGW(TAG, "Timed out acquiring Zigbee stack lock for Permit Join");
        return ESP_ERR_TIMEOUT;
    }

    ezb_err_t err = (duration_sec > 0)
                        ? ezb_bdb_open_network(duration_sec)
                        : ezb_bdb_close_network();
    esp_zigbee_lock_release();

    return esp_zigbee_err_to_esp(err);
}

bool wanaka_zigbee_is_ready(void)
{
    return s_zb_ready;
}

#endif /* CONFIG_WANAKA_SUBNET_ZIGBEE */
