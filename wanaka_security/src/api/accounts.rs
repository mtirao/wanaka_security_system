use axum::{
    Json,
    body::Bytes,
    extract::State,
    http::{HeaderMap, StatusCode},
    response::IntoResponse,
};
use chrono::Utc;
use serde::{Deserialize, Serialize};
use serde_json::json;
use uuid::Uuid;

use crate::{
    auth::{
        AuthTenant, create_jwt_token, extract_basic_auth, hash_password, verify_password,
    },
    db::{fetch_tenant_by_username, format_ts, row_to_profile},
    error::{AppError, AppResult},
    models::{
        JsonLoginRequest, ProfileDto, TenantCreateRequest, TokenResponse, UserSummaryDto,
    },
    state::AppState,
};

pub async fn create_tenant(
    State(state): State<AppState>,
    Json(req): Json<TenantCreateRequest>,
) -> AppResult<impl IntoResponse> {
    let username = req.user.trim();
    if username.is_empty() || req.password.len() < 6 {
        return Err(AppError::bad_request(
            "Username is required and password must be at least 6 characters",
        ));
    }

    if fetch_tenant_by_username(&state.pool, username)
        .await?
        .is_some()
    {
        return Err(AppError::conflict("Tenant username already exists"));
    }

    let hashed = hash_password(req.password).await?;
    let id = Uuid::new_v4();
    let now = format_ts(Utc::now());

    sqlx::query(
        "INSERT INTO tenants (id, username, password_hash, role, status, created_at)
         VALUES (?, ?, ?, 'VIEWER', 'enabled', ?)",
    )
    .bind(id.to_string())
    .bind(username)
    .bind(&hashed)
    .bind(&now)
    .execute(&state.pool)
    .await?;

    Ok(StatusCode::NO_CONTENT)
}

/// Accepts either HTTP Basic Auth (`Authorization: Basic ...`) or a JSON body `{"username", "password"}`.
pub async fn login(
    State(state): State<AppState>,
    headers: HeaderMap,
    body: Bytes,
) -> AppResult<Json<TokenResponse>> {
    let (username, password) = if let Some(creds) = extract_basic_auth(&headers) {
        creds
    } else if !body.is_empty() {
        let req: JsonLoginRequest = serde_json::from_slice(&body)
            .map_err(|_| AppError::unauthorized("Missing or invalid credentials"))?;
        (req.username, req.password)
    } else {
        return Err(AppError::unauthorized(
            "Missing or invalid Basic Authorization header or JSON credentials",
        ));
    };

    let tenant = fetch_tenant_by_username(&state.pool, username.trim())
        .await?
        .ok_or_else(|| AppError::forbidden("Invalid credentials"))?;

    if tenant.status != "enabled" {
        return Err(AppError::forbidden("Account is disabled"));
    }

    if !verify_password(password, tenant.password_hash.clone()).await? {
        return Err(AppError::forbidden("Invalid credentials"));
    }

    let token = create_jwt_token(&state.config.jwt_secret, tenant.id)?;

    Ok(Json(TokenResponse {
        accesstoken: token,
        tokentype: "JWT".to_string(),
        refreshtoken: String::new(),
        user: UserSummaryDto::from(&tenant),
    }))
}

#[derive(Serialize)]
pub struct MeResponse {
    pub user: UserSummaryDto,
    pub profile: Option<ProfileDto>,
}

pub async fn get_me(
    State(state): State<AppState>,
    AuthTenant(tenant): AuthTenant,
) -> AppResult<Json<MeResponse>> {
    let row = sqlx::query(
        "SELECT id, tenant_id, cell_phone, email, first_name, last_name, phone, gender, address, city
         FROM profiles WHERE tenant_id = ?",
    )
    .bind(tenant.id.to_string())
    .fetch_optional(&state.pool)
    .await?;

    let profile = row
        .as_ref()
        .map(row_to_profile)
        .transpose()?
        .as_ref()
        .map(ProfileDto::from);

    Ok(Json(MeResponse {
        user: UserSummaryDto::from(&tenant),
        profile,
    }))
}

#[derive(Deserialize)]
pub struct ChangeOwnPasswordRequest {
    #[serde(rename = "currentPassword")]
    pub current_password: String,
    #[serde(rename = "newPassword")]
    pub new_password: String,
}

pub async fn change_own_password(
    State(state): State<AppState>,
    AuthTenant(tenant): AuthTenant,
    Json(req): Json<ChangeOwnPasswordRequest>,
) -> AppResult<Json<serde_json::Value>> {
    if req.new_password.len() < 6 {
        return Err(AppError::bad_request(
            "New password must be at least 6 characters",
        ));
    }
    if !verify_password(req.current_password, tenant.password_hash).await? {
        return Err(AppError::forbidden("Current password is incorrect"));
    }

    let hashed = hash_password(req.new_password).await?;
    sqlx::query("UPDATE tenants SET password_hash = ? WHERE id = ?")
        .bind(&hashed)
        .bind(tenant.id.to_string())
        .execute(&state.pool)
        .await?;

    Ok(Json(json!({ "success": "Password updated" })))
}
