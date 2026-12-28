use std::collections::HashMap;

use axum::{
    Json,
    extract::{Path, Query, State},
};
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use serde_json::json;
use uuid::Uuid;

use crate::{
    arming::{
        acknowledge_sensor_event, broadcast_dashboard_snapshot, clear_all_sensor_events,
        compute_preset_preview, count_by_severity, fetch_active_sensor_events,
        fetch_current_armed_snapshot, has_active_fired_siren, resolve_custom_selection,
    },
    auth::{AuthTenant, OperatorTenant},
    db::{fetch_all_zone_sensors, parse_uuid, row_to_sensor_event},
    error::{AppError, AppResult},
    models::{
        ActivityContent, ArmStatusResponse, DiscoveryStatusDto, RealtimeEvent, SensorDto,
        SensorEventDto, SensorEventTopic, ZoneDto,
    },
    mqtt::{
        dismiss_arm_tracker, get_active_discovery_status, get_arm_status, start_arm_command,
        start_disarm_command,
    },
    state::AppState,
};

#[derive(Serialize)]
pub struct PresetSummaryDto {
    #[serde(rename = "zoneCount")]
    pub zone_count: usize,
    #[serde(rename = "sensorCount")]
    pub sensor_count: usize,
    #[serde(rename = "zoneIds")]
    pub zone_ids: Vec<Uuid>,
    #[serde(rename = "sensorIds")]
    pub sensor_ids: Vec<Uuid>,
}

#[derive(Serialize)]
pub struct DashboardCountsDto {
    pub zones: i64,
    pub sensors: i64,
    #[serde(rename = "activeAlerts")]
    pub active_alerts: usize,
    #[serde(rename = "activeWarnings")]
    pub active_warnings: usize,
    #[serde(rename = "activeFailures")]
    pub active_failures: usize,
    #[serde(rename = "criticalEvents")]
    pub critical_events: usize,
    #[serde(rename = "warningEvents")]
    pub warning_events: usize,
}

#[derive(Serialize)]
pub struct DashboardResponse {
    #[serde(rename = "isArmed")]
    pub is_armed: bool,
    pub mode: ActivityContent,
    #[serde(rename = "armedSince")]
    pub armed_since: Option<DateTime<Utc>>,
    #[serde(rename = "armedZones")]
    pub armed_zones: Vec<ZoneDto>,
    #[serde(rename = "armedSensors")]
    pub armed_sensors: Vec<SensorDto>,
    #[serde(rename = "armCommand")]
    pub arm_command: ArmStatusResponse,
    #[serde(rename = "activeEvents")]
    pub active_events: Vec<SensorEventDto>,
    #[serde(rename = "sirenActive")]
    pub siren_active: bool,
    #[serde(rename = "stayPreview")]
    pub stay_preview: PresetSummaryDto,
    #[serde(rename = "awayPreview")]
    pub away_preview: PresetSummaryDto,
    pub discovery: DiscoveryStatusDto,
    #[serde(rename = "mqttConnected")]
    pub mqtt_connected: bool,
    pub counts: DashboardCountsDto,
}

pub async fn get_dashboard(
    State(state): State<AppState>,
    AuthTenant(_tenant): AuthTenant,
) -> AppResult<Json<DashboardResponse>> {
    let snap = fetch_current_armed_snapshot(&state.pool).await?;
    let active_events = fetch_active_sensor_events(&state.pool).await?;
    let siren_active = has_active_fired_siren(&state.pool).await?;
    let stay_preview = compute_preset_preview(&state.pool, ActivityContent::Stay).await?;
    let away_preview = compute_preset_preview(&state.pool, ActivityContent::Away).await?;
    let arm_command = get_arm_status(&state).await;
    let discovery = get_active_discovery_status(&state).await;
    let links = fetch_all_zone_sensors(&state.pool).await?;

    let mut zone_to_sensors: HashMap<Uuid, Vec<Uuid>> = HashMap::new();
    let mut sensor_to_zones: HashMap<Uuid, Vec<Uuid>> = HashMap::new();
    for l in links {
        zone_to_sensors.entry(l.zone_id).or_default().push(l.sensor_id);
        sensor_to_zones.entry(l.sensor_id).or_default().push(l.zone_id);
    }

    let (zone_count,): (i64,) = sqlx::query_as("SELECT COUNT(*) FROM zones")
        .fetch_one(&state.pool)
        .await?;
    let (sensor_count,): (i64,) = sqlx::query_as("SELECT COUNT(*) FROM sensors")
        .fetch_one(&state.pool)
        .await?;

    let (critical_events, warning_events) = count_by_severity(&active_events);
    let active_alerts = active_events
        .iter()
        .filter(|e| e.event_topic == SensorEventTopic::Alert)
        .count();
    let active_warnings = active_events
        .iter()
        .filter(|e| e.event_topic == SensorEventTopic::Warn)
        .count();
    let active_failures = active_events
        .iter()
        .filter(|e| e.event_topic == SensorEventTopic::Fail)
        .count();

    let mode = snap
        .latest_activity
        .as_ref()
        .map(|a| a.content)
        .unwrap_or(ActivityContent::Disarmed);
    let armed_since = snap.latest_activity.as_ref().map(|a| a.created_at);

    Ok(Json(DashboardResponse {
        is_armed: snap.is_armed,
        mode,
        armed_since,
        armed_zones: snap
            .armed_zones
            .iter()
            .map(|z| ZoneDto::from_zone(z, zone_to_sensors.get(&z.id).cloned().unwrap_or_default()))
            .collect(),
        armed_sensors: snap
            .armed_sensors
            .iter()
            .map(|s| {
                SensorDto::from_sensor(s, sensor_to_zones.get(&s.id).cloned().unwrap_or_default())
            })
            .collect(),
        arm_command,
        active_events: active_events.iter().map(SensorEventDto::from).collect(),
        siren_active,
        stay_preview: PresetSummaryDto {
            zone_count: stay_preview.preset_zones.len(),
            sensor_count: stay_preview.preset_sensors.len(),
            zone_ids: stay_preview.preset_zones.iter().map(|z| z.id).collect(),
            sensor_ids: stay_preview.preset_sensors.iter().map(|s| s.id).collect(),
        },
        away_preview: PresetSummaryDto {
            zone_count: away_preview.preset_zones.len(),
            sensor_count: away_preview.preset_sensors.len(),
            zone_ids: away_preview.preset_zones.iter().map(|z| z.id).collect(),
            sensor_ids: away_preview.preset_sensors.iter().map(|s| s.id).collect(),
        },
        discovery,
        mqtt_connected: state.is_mqtt_connected(),
        counts: DashboardCountsDto {
            zones: zone_count,
            sensors: sensor_count,
            active_alerts,
            active_warnings,
            active_failures,
            critical_events,
            warning_events,
        },
    }))
}

pub async fn arm_status(
    State(state): State<AppState>,
    AuthTenant(_tenant): AuthTenant,
) -> Json<ArmStatusResponse> {
    Json(get_arm_status(&state).await)
}

pub async fn arm_stay(
    State(state): State<AppState>,
    OperatorTenant(tenant): OperatorTenant,
) -> AppResult<Json<ArmStatusResponse>> {
    let preview = compute_preset_preview(&state.pool, ActivityContent::Stay).await?;
    if preview.preset_zones.is_empty() && preview.preset_sensors.is_empty() {
        return Err(AppError::bad_request(
            "No zones or sensors are configured for STAY mode. Enable STAY presets first.",
        ));
    }
    let zone_ids = preview.preset_zones.iter().map(|z| z.id).collect();
    let status = start_arm_command(
        &state,
        tenant,
        ActivityContent::Stay,
        zone_ids,
        preview.preset_sensors,
    )
    .await?;
    Ok(Json(status))
}

pub async fn arm_away(
    State(state): State<AppState>,
    OperatorTenant(tenant): OperatorTenant,
) -> AppResult<Json<ArmStatusResponse>> {
    let preview = compute_preset_preview(&state.pool, ActivityContent::Away).await?;
    if preview.preset_zones.is_empty() && preview.preset_sensors.is_empty() {
        return Err(AppError::bad_request(
            "No zones or sensors are configured for AWAY mode. Enable AWAY presets first.",
        ));
    }
    let zone_ids = preview.preset_zones.iter().map(|z| z.id).collect();
    let status = start_arm_command(
        &state,
        tenant,
        ActivityContent::Away,
        zone_ids,
        preview.preset_sensors,
    )
    .await?;
    Ok(Json(status))
}

#[derive(Deserialize)]
pub struct ArmCustomRequest {
    #[serde(rename = "zoneIds", default)]
    pub zone_ids: Vec<Uuid>,
    #[serde(rename = "sensorIds", default)]
    pub sensor_ids: Vec<Uuid>,
}

pub async fn arm_custom(
    State(state): State<AppState>,
    OperatorTenant(tenant): OperatorTenant,
    Json(req): Json<ArmCustomRequest>,
) -> AppResult<Json<ArmStatusResponse>> {
    if req.zone_ids.is_empty() && req.sensor_ids.is_empty() {
        return Err(AppError::bad_request(
            "Select at least one zone or sensor to arm in CUSTOM mode.",
        ));
    }
    let resolved = resolve_custom_selection(&state.pool, &req.zone_ids, &req.sensor_ids).await?;
    let zone_ids = resolved.preset_zones.iter().map(|z| z.id).collect();
    let status = start_arm_command(
        &state,
        tenant,
        ActivityContent::Custom,
        zone_ids,
        resolved.preset_sensors,
    )
    .await?;
    Ok(Json(status))
}

pub async fn disarm(
    State(state): State<AppState>,
    OperatorTenant(tenant): OperatorTenant,
) -> AppResult<Json<ArmStatusResponse>> {
    let snap = fetch_current_armed_snapshot(&state.pool).await?;
    let status = start_disarm_command(&state, tenant, snap.armed_sensors).await?;
    Ok(Json(status))
}

pub async fn dismiss_arm(
    State(state): State<AppState>,
    AuthTenant(_tenant): AuthTenant,
) -> Json<ArmStatusResponse> {
    Json(dismiss_arm_tracker(&state).await)
}

#[derive(Deserialize)]
pub struct EventsQuery {
    #[serde(rename = "includeAcknowledged", default)]
    pub include_acknowledged: bool,
    pub limit: Option<i64>,
}

pub async fn list_events(
    State(state): State<AppState>,
    AuthTenant(_tenant): AuthTenant,
    Query(q): Query<EventsQuery>,
) -> AppResult<Json<Vec<SensorEventDto>>> {
    let limit = q.limit.unwrap_or(50).clamp(1, 200);
    let rows = if q.include_acknowledged {
        sqlx::query(
            "SELECT id, sensor_id, hardware_sensor_id, sensor_name, sensor_location,
                    event_topic, severity, content, siren_fired, acknowledged, acknowledged_at, created_at
             FROM sensor_events
             ORDER BY created_at DESC
             LIMIT ?",
        )
        .bind(limit)
        .fetch_all(&state.pool)
        .await?
    } else {
        sqlx::query(
            "SELECT id, sensor_id, hardware_sensor_id, sensor_name, sensor_location,
                    event_topic, severity, content, siren_fired, acknowledged, acknowledged_at, created_at
             FROM sensor_events
             WHERE acknowledged = 0
             ORDER BY CASE WHEN severity = 'CRITICAL' THEN 0 ELSE 1 END ASC, created_at DESC
             LIMIT ?",
        )
        .bind(limit)
        .fetch_all(&state.pool)
        .await?
    };

    let events: Vec<SensorEventDto> = rows
        .iter()
        .map(row_to_sensor_event)
        .collect::<AppResult<Vec<_>>>()?
        .iter()
        .map(SensorEventDto::from)
        .collect();

    Ok(Json(events))
}

pub async fn acknowledge_event(
    State(state): State<AppState>,
    OperatorTenant(_tenant): OperatorTenant,
    Path(id_raw): Path<String>,
) -> AppResult<Json<serde_json::Value>> {
    let event_id = parse_uuid(&id_raw)?;
    let found = acknowledge_sensor_event(&state.pool, event_id).await?;
    if !found {
        return Err(AppError::not_found("Sensor event not found"));
    }
    state.broadcast(RealtimeEvent::SensorEventAcknowledged {
        event_id: Some(event_id),
        all: false,
    });
    broadcast_dashboard_snapshot(&state).await;
    Ok(Json(json!({ "success": "Sensor notice acknowledged" })))
}

pub async fn clear_events(
    State(state): State<AppState>,
    OperatorTenant(_tenant): OperatorTenant,
) -> AppResult<Json<serde_json::Value>> {
    clear_all_sensor_events(&state.pool).await?;
    state.broadcast(RealtimeEvent::SensorEventAcknowledged {
        event_id: None,
        all: true,
    });
    broadcast_dashboard_snapshot(&state).await;
    Ok(Json(json!({ "success": "All active sensor alerts and notices cleared" })))
}
