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
    auth::{AdminTenant, hash_password},
    db::{fetch_tenant_by_id, fetch_tenant_by_username, format_ts, parse_uuid, row_to_tenant},
    error::{AppError, AppResult},
    models::{TenantRole, UserSummaryDto},
    state::AppState,
};

pub async fn list_users(
    State(state): State<AppState>,
    AdminTenant(_admin): AdminTenant,
) -> AppResult<Json<Vec<UserSummaryDto>>> {
    let rows = sqlx::query(
        "SELECT id, username, password_hash, role, status, created_at
         FROM tenants ORDER BY username ASC",
    )
    .fetch_all(&state.pool)
    .await?;

    let users: Vec<UserSummaryDto> = rows
        .iter()
        .map(row_to_tenant)
        .collect::<AppResult<Vec<_>>>()?
        .iter()
        .map(UserSummaryDto::from)
        .collect();

    Ok(Json(users))
}

#[derive(Deserialize)]
pub struct CreateUserRequest {
    pub username: String,
    pub password: String,
    #[serde(default = "default_operator_role")]
    pub role: TenantRole,
}

fn default_operator_role() -> TenantRole {
    TenantRole::Operator
}

pub async fn create_user(
    State(state): State<AppState>,
    AdminTenant(_admin): AdminTenant,
    Json(req): Json<CreateUserRequest>,
) -> AppResult<impl IntoResponse> {
    let username = req.username.trim();
    if username.is_empty() || req.password.len() < 6 {
        return Err(AppError::bad_request(
            "Username is required and password must be at least 6 characters",
        ));
    }
    if fetch_tenant_by_username(&state.pool, username)
        .await?
        .is_some()
    {
        return Err(AppError::conflict(format!(
            "Username '{username}' already exists"
        )));
    }

    let hashed = hash_password(req.password).await?;
    let id = Uuid::new_v4();
    let now = Utc::now();

    sqlx::query(
        "INSERT INTO tenants (id, username, password_hash, role, status, created_at)
         VALUES (?, ?, ?, ?, 'enabled', ?)",
    )
    .bind(id.to_string())
    .bind(username)
    .bind(&hashed)
    .bind(req.role.as_db_str())
    .bind(format_ts(now))
    .execute(&state.pool)
    .await?;

    Ok((
        StatusCode::CREATED,
        Json(UserSummaryDto {
            id,
            username: username.to_string(),
            role: req.role,
            status: "enabled".to_string(),
            created_at: now,
        }),
    ))
}

#[derive(Deserialize)]
pub struct UpdateUserRoleRequest {
    pub role: TenantRole,
}

pub async fn update_user_role(
    State(state): State<AppState>,
    AdminTenant(_admin): AdminTenant,
    Path(id_raw): Path<String>,
    Json(req): Json<UpdateUserRoleRequest>,
) -> AppResult<Json<UserSummaryDto>> {
    let target_id = parse_uuid(&id_raw)?;
    let mut target = fetch_tenant_by_id(&state.pool, target_id)
        .await?
        .ok_or_else(|| AppError::not_found("User not found"))?;

    if target.role == TenantRole::Admin && req.role != TenantRole::Admin {
        let (active_admins,): (i64,) = sqlx::query_as(
            "SELECT COUNT(*) FROM tenants WHERE role = 'ADMIN' AND status = 'enabled'",
        )
        .fetch_one(&state.pool)
        .await?;
        if active_admins <= 1 {
            return Err(AppError::bad_request(
                "Cannot demote the last active Admin account",
            ));
        }
    }

    sqlx::query("UPDATE tenants SET role = ? WHERE id = ?")
        .bind(req.role.as_db_str())
        .bind(target_id.to_string())
        .execute(&state.pool)
        .await?;

    target.role = req.role;
    Ok(Json(UserSummaryDto::from(&target)))
}

#[derive(Deserialize)]
pub struct UpdateUserStatusRequest {
    pub status: String,
}

pub async fn update_user_status(
    State(state): State<AppState>,
    AdminTenant(admin): AdminTenant,
    Path(id_raw): Path<String>,
    Json(req): Json<UpdateUserStatusRequest>,
) -> AppResult<Json<UserSummaryDto>> {
    let target_id = parse_uuid(&id_raw)?;
    let next_status = req.status.trim().to_lowercase();
    if next_status != "enabled" && next_status != "disabled" {
        return Err(AppError::bad_request(
            "Status must be 'enabled' or 'disabled'",
        ));
    }

    if target_id == admin.id && next_status == "disabled" {
        return Err(AppError::bad_request("You cannot disable your own account"));
    }

    let mut target = fetch_tenant_by_id(&state.pool, target_id)
        .await?
        .ok_or_else(|| AppError::not_found("User not found"))?;

    if target.role == TenantRole::Admin && next_status == "disabled" {
        let (active_admins,): (i64,) = sqlx::query_as(
            "SELECT COUNT(*) FROM tenants WHERE role = 'ADMIN' AND status = 'enabled'",
        )
        .fetch_one(&state.pool)
        .await?;
        if active_admins <= 1 {
            return Err(AppError::bad_request(
                "Cannot disable the last active Admin account",
            ));
        }
    }

    sqlx::query("UPDATE tenants SET status = ? WHERE id = ?")
        .bind(&next_status)
        .bind(target_id.to_string())
        .execute(&state.pool)
        .await?;

    target.status = next_status;
    Ok(Json(UserSummaryDto::from(&target)))
}

#[derive(Deserialize)]
pub struct ResetPasswordRequest {
    pub password: String,
}

pub async fn reset_user_password(
    State(state): State<AppState>,
    AdminTenant(_admin): AdminTenant,
    Path(id_raw): Path<String>,
    Json(req): Json<ResetPasswordRequest>,
) -> AppResult<Json<serde_json::Value>> {
    let target_id = parse_uuid(&id_raw)?;
    if req.password.len() < 6 {
        return Err(AppError::bad_request(
            "New password must be at least 6 characters",
        ));
    }

    let target = fetch_tenant_by_id(&state.pool, target_id)
        .await?
        .ok_or_else(|| AppError::not_found("User not found"))?;

    let hashed = hash_password(req.password).await?;
    sqlx::query("UPDATE tenants SET password_hash = ? WHERE id = ?")
        .bind(&hashed)
        .bind(target.id.to_string())
        .execute(&state.pool)
        .await?;

    Ok(Json(json!({ "success": format!("Password updated for '{}'", target.username) })))
}
