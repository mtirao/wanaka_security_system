use axum::{Json, extract::State, http::StatusCode, response::IntoResponse};
use uuid::Uuid;

use crate::{
    auth::AuthTenant,
    db::row_to_profile,
    error::{AppError, AppResult},
    models::ProfileDto,
    state::AppState,
};

pub async fn get_profile(
    State(state): State<AppState>,
    AuthTenant(tenant): AuthTenant,
) -> AppResult<Json<ProfileDto>> {
    let row = sqlx::query(
        "SELECT id, tenant_id, cell_phone, email, first_name, last_name, phone, gender, address, city
         FROM profiles WHERE tenant_id = ?",
    )
    .bind(tenant.id.to_string())
    .fetch_optional(&state.pool)
    .await?
    .ok_or_else(|| AppError::not_found("Profile not found"))?;

    let profile = row_to_profile(&row)?;
    Ok(Json(ProfileDto::from(&profile)))
}

pub async fn create_profile(
    State(state): State<AppState>,
    AuthTenant(tenant): AuthTenant,
    Json(payload): Json<ProfileDto>,
) -> AppResult<impl IntoResponse> {
    let existing: Option<(String,)> =
        sqlx::query_as("SELECT id FROM profiles WHERE tenant_id = ? LIMIT 1")
            .bind(tenant.id.to_string())
            .fetch_optional(&state.pool)
            .await?;

    if existing.is_some() {
        return Err(AppError::conflict(
            "Profile already exists for this tenant",
        ));
    }

    sqlx::query(
        "INSERT INTO profiles (id, tenant_id, cell_phone, email, first_name, last_name, phone, gender, address, city)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
    )
    .bind(Uuid::new_v4().to_string())
    .bind(tenant.id.to_string())
    .bind(payload.cellphone.trim())
    .bind(payload.email.trim())
    .bind(payload.firstname.trim())
    .bind(payload.lastname.trim())
    .bind(payload.phone.trim())
    .bind(payload.gender.trim())
    .bind(payload.address.trim())
    .bind(payload.city.trim())
    .execute(&state.pool)
    .await?;

    Ok(StatusCode::NO_CONTENT)
}

pub async fn update_profile(
    State(state): State<AppState>,
    AuthTenant(tenant): AuthTenant,
    Json(payload): Json<ProfileDto>,
) -> AppResult<impl IntoResponse> {
    let res = sqlx::query(
        "UPDATE profiles
         SET cell_phone = ?, email = ?, first_name = ?, last_name = ?,
             phone = ?, gender = ?, address = ?, city = ?
         WHERE tenant_id = ?",
    )
    .bind(payload.cellphone.trim())
    .bind(payload.email.trim())
    .bind(payload.firstname.trim())
    .bind(payload.lastname.trim())
    .bind(payload.phone.trim())
    .bind(payload.gender.trim())
    .bind(payload.address.trim())
    .bind(payload.city.trim())
    .bind(tenant.id.to_string())
    .execute(&state.pool)
    .await?;

    if res.rows_affected() == 0 {
        return Err(AppError::not_found("Profile not found"));
    }

    Ok(StatusCode::NO_CONTENT)
}
