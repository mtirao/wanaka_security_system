use axum::{Json, extract::State, http::StatusCode, response::IntoResponse};
use serde_json::json;
use uuid::Uuid;

use crate::{
    auth::{AuthTenant, OperatorTenant},
    db::fetch_all_zone_sensors,
    error::{AppError, AppResult},
    models::{RealtimeEvent, RelationDto},
    state::AppState,
};

pub async fn list_relations(
    State(state): State<AppState>,
    AuthTenant(_tenant): AuthTenant,
) -> AppResult<Json<Vec<RelationDto>>> {
    let links = fetch_all_zone_sensors(&state.pool).await?;
    let dtos: Vec<RelationDto> = links
        .into_iter()
        .map(|l| RelationDto {
            zone: l.zone_id,
            sensor: l.sensor_id,
        })
        .collect();
    Ok(Json(dtos))
}

pub async fn create_relation(
    State(state): State<AppState>,
    OperatorTenant(_tenant): OperatorTenant,
    Json(req): Json<RelationDto>,
) -> AppResult<impl IntoResponse> {
    let z_exists: Option<(String,)> = sqlx::query_as("SELECT id FROM zones WHERE id = ?")
        .bind(req.zone.to_string())
        .fetch_optional(&state.pool)
        .await?;
    if z_exists.is_none() {
        return Err(AppError::not_found("Zone not found"));
    }

    let s_exists: Option<(String,)> = sqlx::query_as("SELECT id FROM sensors WHERE id = ?")
        .bind(req.sensor.to_string())
        .fetch_optional(&state.pool)
        .await?;
    if s_exists.is_none() {
        return Err(AppError::not_found("Sensor not found"));
    }

    sqlx::query(
        "INSERT OR IGNORE INTO zone_sensors (id, zone_id, sensor_id) VALUES (?, ?, ?)",
    )
    .bind(Uuid::new_v4().to_string())
    .bind(req.zone.to_string())
    .bind(req.sensor.to_string())
    .execute(&state.pool)
    .await?;

    state.broadcast(RealtimeEvent::ZoneUpdated { zone_id: req.zone });

    Ok((StatusCode::CREATED, Json(json!({ "success": req.zone.to_string() }))))
}
