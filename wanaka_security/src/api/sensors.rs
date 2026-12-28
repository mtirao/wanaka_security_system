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
    db::{fetch_all_zone_sensors, format_ts, parse_uuid, row_to_sensor},
    error::{AppError, AppResult},
    models::{DiscoveryStatusDto, RealtimeEvent, SensorDto, SensorStatus, SensorType},
    mqtt::{get_active_discovery_status, publish_sensor_discovery},
    state::AppState,
};

pub async fn list_sensors(
    State(state): State<AppState>,
    AuthTenant(_tenant): AuthTenant,
) -> AppResult<Json<Vec<SensorDto>>> {
    let rows = sqlx::query(
        "SELECT id, sensor_id, name, sensor_type, location, status, arm_stay, arm_away, created_at
         FROM sensors ORDER BY created_at DESC",
    )
    .fetch_all(&state.pool)
    .await?;

    let links = fetch_all_zone_sensors(&state.pool).await?;
    let mut sensor_to_zones: HashMap<Uuid, Vec<Uuid>> = HashMap::new();
    for l in links {
        sensor_to_zones
            .entry(l.sensor_id)
            .or_default()
            .push(l.zone_id);
    }

    let sensors: Vec<SensorDto> = rows
        .iter()
        .map(row_to_sensor)
        .collect::<AppResult<Vec<_>>>()?
        .iter()
        .map(|s| {
            SensorDto::from_sensor(s, sensor_to_zones.get(&s.id).cloned().unwrap_or_default())
        })
        .collect();

    Ok(Json(sensors))
}

pub async fn list_sensors_by_zone(
    State(state): State<AppState>,
    AuthTenant(_tenant): AuthTenant,
    Path(zone_raw): Path<String>,
) -> AppResult<Json<Vec<SensorDto>>> {
    let zone_id = parse_uuid(&zone_raw)?;
    let rows = sqlx::query(
        "SELECT s.id, s.sensor_id, s.name, s.sensor_type, s.location, s.status, s.arm_stay, s.arm_away, s.created_at
         FROM sensors s
         INNER JOIN zone_sensors zs ON zs.sensor_id = s.id
         WHERE zs.zone_id = ?
         ORDER BY s.location ASC",
    )
    .bind(zone_id.to_string())
    .fetch_all(&state.pool)
    .await?;

    let links = fetch_all_zone_sensors(&state.pool).await?;
    let mut sensor_to_zones: HashMap<Uuid, Vec<Uuid>> = HashMap::new();
    for l in links {
        sensor_to_zones
            .entry(l.sensor_id)
            .or_default()
            .push(l.zone_id);
    }

    let sensors: Vec<SensorDto> = rows
        .iter()
        .map(row_to_sensor)
        .collect::<AppResult<Vec<_>>>()?
        .iter()
        .map(|s| {
            SensorDto::from_sensor(s, sensor_to_zones.get(&s.id).cloned().unwrap_or_default())
        })
        .collect();

    Ok(Json(sensors))
}

#[derive(Deserialize)]
pub struct CreateSensorRequest {
    #[serde(rename = "sensorId")]
    pub sensor_id: Option<Uuid>,
    pub name: Option<String>,
    #[serde(rename = "type")]
    pub sensor_type: SensorType,
    pub location: String,
    #[serde(default = "default_sensor_status")]
    pub status: SensorStatus,
    #[serde(rename = "armStay")]
    pub arm_stay: Option<bool>,
    #[serde(rename = "armAway")]
    pub arm_away: Option<bool>,
    #[serde(rename = "zoneIds", default)]
    pub zone_ids: Vec<Uuid>,
}

fn default_sensor_status() -> SensorStatus {
    SensorStatus::Active
}

pub async fn create_sensor(
    State(state): State<AppState>,
    OperatorTenant(_tenant): OperatorTenant,
    Json(req): Json<CreateSensorRequest>,
) -> AppResult<impl IntoResponse> {
    let location = req.location.trim();
    if location.is_empty() {
        return Err(AppError::bad_request("Sensor location is required"));
    }

    let hw_uuid = req.sensor_id.unwrap_or_else(Uuid::new_v4);
    let existing: Option<(String,)> =
        sqlx::query_as("SELECT id FROM sensors WHERE sensor_id = ? LIMIT 1")
            .bind(hw_uuid.to_string())
            .fetch_optional(&state.pool)
            .await?;
    if existing.is_some() {
        return Err(AppError::conflict(
            "A sensor with that physical sensorId UUID already exists",
        ));
    }

    let name = req
        .name
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or(location)
        .to_string();
    let arm_stay = req
        .arm_stay
        .unwrap_or_else(|| req.sensor_type.default_arm_stay());
    let arm_away = req.arm_away.unwrap_or(true);
    let id = Uuid::new_v4();
    let now = Utc::now();

    let mut tx = state.pool.begin().await?;
    sqlx::query(
        "INSERT INTO sensors (id, sensor_id, name, sensor_type, location, status, arm_stay, arm_away, created_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
    )
    .bind(id.to_string())
    .bind(hw_uuid.to_string())
    .bind(&name)
    .bind(req.sensor_type.as_str())
    .bind(location)
    .bind(req.status.as_str())
    .bind(i64::from(arm_stay))
    .bind(i64::from(arm_away))
    .bind(format_ts(now))
    .execute(&mut *tx)
    .await?;

    for z_id in &req.zone_ids {
        sqlx::query(
            "INSERT OR IGNORE INTO zone_sensors (id, zone_id, sensor_id) VALUES (?, ?, ?)",
        )
        .bind(Uuid::new_v4().to_string())
        .bind(z_id.to_string())
        .bind(id.to_string())
        .execute(&mut *tx)
        .await?;
    }
    tx.commit().await?;

    let dto = SensorDto {
        id,
        sensor_id: hw_uuid,
        name: Some(name),
        sensor_type: req.sensor_type,
        location: location.to_string(),
        status: req.status,
        arm_stay,
        arm_away,
        zone_ids: req.zone_ids,
        created_at: now,
    };
    state.broadcast(RealtimeEvent::SensorUpserted {
        sensor: dto,
        created: true,
    });

    Ok((
        StatusCode::CREATED,
        Json(json!({ "success": id.to_string(), "id": id, "sensorId": hw_uuid })),
    ))
}

#[derive(Deserialize)]
pub struct UpdateSensorRequest {
    pub name: Option<String>,
    pub location: Option<String>,
    #[serde(rename = "type")]
    pub sensor_type: Option<SensorType>,
    pub status: Option<SensorStatus>,
    #[serde(rename = "armStay")]
    pub arm_stay: Option<bool>,
    #[serde(rename = "armAway")]
    pub arm_away: Option<bool>,
}

pub async fn update_sensor(
    State(state): State<AppState>,
    OperatorTenant(_tenant): OperatorTenant,
    Path(id_raw): Path<String>,
    Json(req): Json<UpdateSensorRequest>,
) -> AppResult<Json<SensorDto>> {
    let id = parse_uuid(&id_raw)?;
    let row = sqlx::query(
        "SELECT id, sensor_id, name, sensor_type, location, status, arm_stay, arm_away, created_at
         FROM sensors WHERE id = ?",
    )
    .bind(id.to_string())
    .fetch_optional(&state.pool)
    .await?
    .ok_or_else(|| AppError::not_found("Sensor not found"))?;

    let mut sensor = row_to_sensor(&row)?;
    if let Some(name) = req.name {
        sensor.name = name.trim().to_string();
    }
    if let Some(loc) = req.location {
        let trimmed = loc.trim();
        if trimmed.is_empty() {
            return Err(AppError::bad_request("Sensor location cannot be empty"));
        }
        sensor.location = trimmed.to_string();
    }
    if let Some(st) = req.sensor_type {
        sensor.sensor_type = st;
    }
    if let Some(status) = req.status {
        sensor.status = status;
    }
    if let Some(arm_stay) = req.arm_stay {
        sensor.arm_stay = arm_stay;
    }
    if let Some(arm_away) = req.arm_away {
        sensor.arm_away = arm_away;
    }

    sqlx::query(
        "UPDATE sensors SET name = ?, location = ?, sensor_type = ?, status = ?, arm_stay = ?, arm_away = ?
         WHERE id = ?",
    )
    .bind(&sensor.name)
    .bind(&sensor.location)
    .bind(sensor.sensor_type.as_str())
    .bind(sensor.status.as_str())
    .bind(i64::from(sensor.arm_stay))
    .bind(i64::from(sensor.arm_away))
    .bind(sensor.id.to_string())
    .execute(&state.pool)
    .await?;

    let zone_rows: Vec<(String,)> =
        sqlx::query_as("SELECT zone_id FROM zone_sensors WHERE sensor_id = ?")
            .bind(sensor.id.to_string())
            .fetch_all(&state.pool)
            .await?;
    let zone_ids: Vec<Uuid> = zone_rows
        .iter()
        .filter_map(|(z,)| Uuid::parse_str(z).ok())
        .collect();

    let dto = SensorDto::from_sensor(&sensor, zone_ids);
    state.broadcast(RealtimeEvent::SensorUpserted {
        sensor: dto.clone(),
        created: false,
    });

    Ok(Json(dto))
}

pub async fn delete_sensor(
    State(state): State<AppState>,
    OperatorTenant(_tenant): OperatorTenant,
    Path(id_raw): Path<String>,
) -> AppResult<impl IntoResponse> {
    let id = parse_uuid(&id_raw)?;
    let res = sqlx::query("DELETE FROM sensors WHERE id = ?")
        .bind(id.to_string())
        .execute(&state.pool)
        .await?;
    if res.rows_affected() == 0 {
        return Err(AppError::not_found("Sensor not found"));
    }
    Ok(StatusCode::NO_CONTENT)
}

pub async fn get_auto_configure(
    State(state): State<AppState>,
    AuthTenant(_tenant): AuthTenant,
) -> Json<DiscoveryStatusDto> {
    Json(get_active_discovery_status(&state).await)
}

pub async fn start_auto_configure(
    State(state): State<AppState>,
    OperatorTenant(_tenant): OperatorTenant,
) -> AppResult<Json<DiscoveryStatusDto>> {
    let status = publish_sensor_discovery(&state)
        .await
        .map_err(AppError::internal)?;
    Ok(Json(status))
}
