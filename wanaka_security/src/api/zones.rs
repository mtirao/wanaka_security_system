use std::collections::HashMap;

use axum::{
    Json,
    extract::{Path, State},
    http::StatusCode,
    response::IntoResponse,
};
use chrono::Utc;
use serde::Deserialize;
use serde_json::json;
use uuid::Uuid;

use crate::{
    auth::{AuthTenant, OperatorTenant},
    db::{fetch_all_zone_sensors, format_ts, parse_uuid, row_to_zone},
    error::{AppError, AppResult},
    models::{RealtimeEvent, ZoneDto, ZoneState},
    state::AppState,
};

pub async fn list_zones(
    State(state): State<AppState>,
    AuthTenant(_tenant): AuthTenant,
) -> AppResult<Json<Vec<ZoneDto>>> {
    let rows = sqlx::query(
        "SELECT id, name, state, arm_stay, arm_away, created_at FROM zones ORDER BY name ASC",
    )
    .fetch_all(&state.pool)
    .await?;

    let links = fetch_all_zone_sensors(&state.pool).await?;
    let mut zone_to_sensors: HashMap<Uuid, Vec<Uuid>> = HashMap::new();
    for l in links {
        zone_to_sensors.entry(l.zone_id).or_default().push(l.sensor_id);
    }

    let zones: Vec<ZoneDto> = rows
        .iter()
        .map(row_to_zone)
        .collect::<AppResult<Vec<_>>>()?
        .iter()
        .map(|z| ZoneDto::from_zone(z, zone_to_sensors.get(&z.id).cloned().unwrap_or_default()))
        .collect();

    Ok(Json(zones))
}

#[derive(Deserialize)]
pub struct CreateZoneRequest {
    pub name: String,
    #[serde(default = "default_zone_state")]
    pub state: ZoneState,
    #[serde(rename = "armStay", default)]
    pub arm_stay: bool,
    #[serde(rename = "armAway", default = "default_true")]
    pub arm_away: bool,
}

fn default_zone_state() -> ZoneState {
    ZoneState::Enabled
}

fn default_true() -> bool {
    true
}

pub async fn create_zone(
    State(state): State<AppState>,
    OperatorTenant(_tenant): OperatorTenant,
    Json(req): Json<CreateZoneRequest>,
) -> AppResult<impl IntoResponse> {
    let name = req.name.trim();
    if name.is_empty() {
        return Err(AppError::bad_request("Zone name cannot be empty"));
    }

    let id = Uuid::new_v4();
    let now = Utc::now();

    sqlx::query(
        "INSERT INTO zones (id, name, state, arm_stay, arm_away, created_at)
         VALUES (?, ?, ?, ?, ?, ?)",
    )
    .bind(id.to_string())
    .bind(name)
    .bind(req.state.as_str())
    .bind(i64::from(req.arm_stay))
    .bind(i64::from(req.arm_away))
    .bind(format_ts(now))
    .execute(&state.pool)
    .await?;

    state.broadcast(RealtimeEvent::ZoneUpdated { zone_id: id });

    Ok((StatusCode::CREATED, Json(json!({ "success": id.to_string(), "id": id }))))
}

#[derive(Deserialize)]
pub struct UpdateZoneRequest {
    pub name: Option<String>,
    pub state: Option<ZoneState>,
    #[serde(rename = "armStay")]
    pub arm_stay: Option<bool>,
    #[serde(rename = "armAway")]
    pub arm_away: Option<bool>,
}

pub async fn update_zone(
    State(state): State<AppState>,
    OperatorTenant(_tenant): OperatorTenant,
    Path(id_raw): Path<String>,
    Json(req): Json<UpdateZoneRequest>,
) -> AppResult<Json<ZoneDto>> {
    let zone_id = parse_uuid(&id_raw)?;
    let row = sqlx::query(
        "SELECT id, name, state, arm_stay, arm_away, created_at FROM zones WHERE id = ?",
    )
    .bind(zone_id.to_string())
    .fetch_optional(&state.pool)
    .await?
    .ok_or_else(|| AppError::not_found("Zone not found"))?;

    let mut zone = row_to_zone(&row)?;
    if let Some(name) = req.name {
        let trimmed = name.trim();
        if trimmed.is_empty() {
            return Err(AppError::bad_request("Zone name cannot be empty"));
        }
        zone.name = trimmed.to_string();
    }
    if let Some(st) = req.state {
        zone.state = st;
    }
    if let Some(arm_stay) = req.arm_stay {
        zone.arm_stay = arm_stay;
    }
    if let Some(arm_away) = req.arm_away {
        zone.arm_away = arm_away;
    }

    sqlx::query("UPDATE zones SET name = ?, state = ?, arm_stay = ?, arm_away = ? WHERE id = ?")
        .bind(&zone.name)
        .bind(zone.state.as_str())
        .bind(i64::from(zone.arm_stay))
        .bind(i64::from(zone.arm_away))
        .bind(zone.id.to_string())
        .execute(&state.pool)
        .await?;

    let sensor_rows: Vec<(String,)> =
        sqlx::query_as("SELECT sensor_id FROM zone_sensors WHERE zone_id = ?")
            .bind(zone.id.to_string())
            .fetch_all(&state.pool)
            .await?;
    let sensor_ids: Vec<Uuid> = sensor_rows
        .iter()
        .filter_map(|(s,)| Uuid::parse_str(s).ok())
        .collect();

    state.broadcast(RealtimeEvent::ZoneUpdated { zone_id: zone.id });

    Ok(Json(ZoneDto::from_zone(&zone, sensor_ids)))
}

pub async fn delete_zone(
    State(state): State<AppState>,
    OperatorTenant(_tenant): OperatorTenant,
    Path(id_raw): Path<String>,
) -> AppResult<impl IntoResponse> {
    let zone_id = parse_uuid(&id_raw)?;
    let res = sqlx::query("DELETE FROM zones WHERE id = ?")
        .bind(zone_id.to_string())
        .execute(&state.pool)
        .await?;
    if res.rows_affected() == 0 {
        return Err(AppError::not_found("Zone not found"));
    }
    state.broadcast(RealtimeEvent::ZoneUpdated { zone_id });
    Ok(StatusCode::NO_CONTENT)
}

pub async fn attach_sensor(
    State(state): State<AppState>,
    OperatorTenant(_tenant): OperatorTenant,
    Path((zone_raw, sensor_raw)): Path<(String, String)>,
) -> AppResult<impl IntoResponse> {
    let zone_id = parse_uuid(&zone_raw)?;
    let sensor_id = parse_uuid(&sensor_raw)?;

    let z_exists: Option<(String,)> = sqlx::query_as("SELECT id FROM zones WHERE id = ?")
        .bind(zone_id.to_string())
        .fetch_optional(&state.pool)
        .await?;
    if z_exists.is_none() {
        return Err(AppError::not_found("Zone not found"));
    }
    let s_exists: Option<(String,)> = sqlx::query_as("SELECT id FROM sensors WHERE id = ?")
        .bind(sensor_id.to_string())
        .fetch_optional(&state.pool)
        .await?;
    if s_exists.is_none() {
        return Err(AppError::not_found("Sensor not found"));
    }

    sqlx::query(
        "INSERT OR IGNORE INTO zone_sensors (id, zone_id, sensor_id) VALUES (?, ?, ?)",
    )
    .bind(Uuid::new_v4().to_string())
    .bind(zone_id.to_string())
    .bind(sensor_id.to_string())
    .execute(&state.pool)
    .await?;

    state.broadcast(RealtimeEvent::ZoneUpdated { zone_id });
    Ok((StatusCode::CREATED, Json(json!({ "success": "Sensor assigned to zone" }))))
}

pub async fn detach_sensor(
    State(state): State<AppState>,
    OperatorTenant(_tenant): OperatorTenant,
    Path((zone_raw, sensor_raw)): Path<(String, String)>,
) -> AppResult<impl IntoResponse> {
    let zone_id = parse_uuid(&zone_raw)?;
    let sensor_id = parse_uuid(&sensor_raw)?;

    sqlx::query("DELETE FROM zone_sensors WHERE zone_id = ? AND sensor_id = ?")
        .bind(zone_id.to_string())
        .bind(sensor_id.to_string())
        .execute(&state.pool)
        .await?;

    state.broadcast(RealtimeEvent::ZoneUpdated { zone_id });
    Ok(StatusCode::NO_CONTENT)
}
