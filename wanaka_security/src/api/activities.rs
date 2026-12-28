use axum::{
    Json,
    extract::{Path, State},
    http::StatusCode,
    response::IntoResponse,
};
use chrono::Utc;
use serde_json::json;
use uuid::Uuid;

use crate::{
    arming::broadcast_dashboard_snapshot,
    auth::{AuthTenant, OperatorTenant},
    db::{format_ts, parse_uuid, row_to_activity},
    error::{AppError, AppResult},
    models::ActivityDto,
    state::AppState,
};

pub async fn list_activities(
    State(state): State<AppState>,
    AuthTenant(_tenant): AuthTenant,
) -> AppResult<Json<Vec<ActivityDto>>> {
    let rows = sqlx::query(
        "SELECT id, content, tenant_id, created_at FROM activities ORDER BY created_at DESC",
    )
    .fetch_all(&state.pool)
    .await?;

    let activities: Vec<ActivityDto> = rows
        .iter()
        .map(row_to_activity)
        .collect::<AppResult<Vec<_>>>()?
        .iter()
        .map(ActivityDto::from)
        .collect();

    Ok(Json(activities))
}

pub async fn get_activity(
    State(state): State<AppState>,
    AuthTenant(_tenant): AuthTenant,
    Path(id_raw): Path<String>,
) -> AppResult<Json<ActivityDto>> {
    let id = parse_uuid(&id_raw)?;
    let row = sqlx::query(
        "SELECT id, content, tenant_id, created_at FROM activities WHERE id = ?",
    )
    .bind(id.to_string())
    .fetch_optional(&state.pool)
    .await?
    .ok_or_else(|| AppError::not_found("Activity not found"))?;

    let act = row_to_activity(&row)?;
    Ok(Json(ActivityDto::from(&act)))
}

pub async fn create_activity(
    State(state): State<AppState>,
    OperatorTenant(tenant): OperatorTenant,
    Json(payload): Json<ActivityDto>,
) -> AppResult<impl IntoResponse> {
    let mut tx = state.pool.begin().await?;
    sqlx::query("DELETE FROM activities")
        .execute(&mut *tx)
        .await?;

    let id = Uuid::new_v4();
    let now = Utc::now();
    sqlx::query(
        "INSERT INTO activities (id, content, tenant_id, created_at) VALUES (?, ?, ?, ?)",
    )
    .bind(id.to_string())
    .bind(payload.activity_content.as_str())
    .bind(tenant.id.to_string())
    .bind(format_ts(now))
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;

    broadcast_dashboard_snapshot(&state).await;

    Ok((StatusCode::CREATED, Json(json!({ "success": id.to_string() }))))
}

pub async fn delete_activity(
    State(state): State<AppState>,
    OperatorTenant(_tenant): OperatorTenant,
    Path(id_raw): Path<String>,
) -> AppResult<Json<Uuid>> {
    let id = parse_uuid(&id_raw)?;
    let res = sqlx::query("DELETE FROM activities WHERE id = ?")
        .bind(id.to_string())
        .execute(&state.pool)
        .await?;
    if res.rows_affected() == 0 {
        return Err(AppError::not_found("Activity not found"));
    }
    broadcast_dashboard_snapshot(&state).await;
    Ok(Json(id))
}
