use argon2::{
    Algorithm, Argon2, Params, PasswordHash, PasswordHasher, PasswordVerifier, Version,
    password_hash::SaltString,
};
use axum::{
    extract::FromRequestParts,
    http::{HeaderMap, header::AUTHORIZATION, request::Parts},
};
use base64::{Engine as _, engine::general_purpose::STANDARD as BASE64};
use chrono::Utc;
use jsonwebtoken::{Algorithm as JwtAlg, DecodingKey, EncodingKey, Header, Validation, decode, encode};
use rand_core::OsRng;
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::{
    db::fetch_tenant_by_id,
    error::{AppError, AppResult},
    models::Tenant,
    state::AppState,
};

/// 10-day token lifetime (preserving legacy behavior).
pub const DEFAULT_TOKEN_TTL_SECONDS: i64 = 864_000;

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct JwtClaims {
    pub user: String,
    pub exp: usize,
}

/// Argon2id tuned for Raspberry Pi Zero 2 W (19 MiB RAM, 2 iterations, 1 lane — OWASP minimum).
fn build_argon2() -> AppResult<Argon2<'static>> {
    let params = Params::new(19 * 1024, 2, 1, None)
        .map_err(|e| AppError::internal(format!("Invalid Argon2 params: {e}")))?;
    Ok(Argon2::new(Algorithm::Argon2id, Version::V0x13, params))
}

pub async fn hash_password(password: String) -> AppResult<String> {
    tokio::task::spawn_blocking(move || {
        let salt = SaltString::generate(&mut OsRng);
        let argon2 = build_argon2()?;
        argon2
            .hash_password(password.as_bytes(), &salt)
            .map(|h| h.to_string())
            .map_err(|e| AppError::internal(format!("Failed to hash password: {e}")))
    })
    .await
    .map_err(|e| AppError::internal(format!("Password hashing task failed: {e}")))?
}

pub async fn verify_password(password: String, hash: String) -> AppResult<bool> {
    tokio::task::spawn_blocking(move || {
        let parsed = match PasswordHash::new(&hash) {
            Ok(h) => h,
            Err(_) => return Ok(false),
        };
        let argon2 = build_argon2()?;
        Ok(argon2
            .verify_password(password.as_bytes(), &parsed)
            .is_ok())
    })
    .await
    .map_err(|e| AppError::internal(format!("Password verify task failed: {e}")))?
}

pub fn create_jwt_token(secret: &str, tenant_id: Uuid) -> AppResult<String> {
    let exp = (Utc::now().timestamp() + DEFAULT_TOKEN_TTL_SECONDS) as usize;
    let claims = JwtClaims {
        user: tenant_id.to_string(),
        exp,
    };
    encode(
        &Header::new(JwtAlg::HS256),
        &claims,
        &EncodingKey::from_secret(secret.as_bytes()),
    )
    .map_err(|e| AppError::internal(format!("Failed to sign JWT: {e}")))
}

pub fn decode_jwt_token(secret: &str, token: &str) -> Option<JwtClaims> {
    let mut validation = Validation::new(JwtAlg::HS256);
    validation.validate_exp = true;
    validation.leeway = 5;
    decode::<JwtClaims>(
        token,
        &DecodingKey::from_secret(secret.as_bytes()),
        &validation,
    )
    .ok()
    .map(|data| data.claims)
}

pub fn extract_bearer_from_headers(headers: &HeaderMap) -> Option<String> {
    let raw = headers.get(AUTHORIZATION)?.to_str().ok()?.trim();
    if let Some(rest) = raw.strip_prefix("Bearer ").or_else(|| raw.strip_prefix("bearer ")) {
        Some(rest.trim().to_string())
    } else if !raw.contains(' ') && !raw.is_empty() {
        Some(raw.to_string())
    } else {
        None
    }
}

pub fn extract_basic_auth(headers: &HeaderMap) -> Option<(String, String)> {
    let raw = headers.get(AUTHORIZATION)?.to_str().ok()?.trim();
    let encoded = raw.strip_prefix("Basic ").or_else(|| raw.strip_prefix("basic "))?;
    let decoded = BASE64.decode(encoded.trim()).ok()?;
    let creds = String::from_utf8(decoded).ok()?;
    let (user, pass) = creds.split_once(':')?;
    Some((user.to_string(), pass.to_string()))
}

pub async fn authenticate_token(state: &AppState, token: &str) -> AppResult<Tenant> {
    let claims = decode_jwt_token(&state.config.jwt_secret, token)
        .ok_or_else(|| AppError::unauthorized("Unauthorized"))?;
    let tenant_id =
        Uuid::parse_str(&claims.user).map_err(|_| AppError::unauthorized("Unauthorized"))?;
    let tenant = fetch_tenant_by_id(&state.pool, tenant_id)
        .await?
        .ok_or_else(|| AppError::unauthorized("Unauthorized"))?;
    if tenant.status != "enabled" {
        return Err(AppError::forbidden("Account is disabled"));
    }
    Ok(tenant)
}

// ---------------------------------------------------------------------------
// Axum RBAC Extractors
// ---------------------------------------------------------------------------

#[derive(Clone, Debug)]
pub struct AuthTenant(pub Tenant);

#[derive(Clone, Debug)]
pub struct OperatorTenant(pub Tenant);

#[derive(Clone, Debug)]
pub struct AdminTenant(pub Tenant);

impl FromRequestParts<AppState> for AuthTenant {
    type Rejection = AppError;

    async fn from_request_parts(
        parts: &mut Parts,
        state: &AppState,
    ) -> Result<Self, Self::Rejection> {
        let token = extract_bearer_from_headers(&parts.headers)
            .ok_or_else(|| AppError::unauthorized("Unauthorized"))?;
        let tenant = authenticate_token(state, &token).await?;
        Ok(Self(tenant))
    }
}

impl FromRequestParts<AppState> for OperatorTenant {
    type Rejection = AppError;

    async fn from_request_parts(
        parts: &mut Parts,
        state: &AppState,
    ) -> Result<Self, Self::Rejection> {
        let AuthTenant(tenant) = AuthTenant::from_request_parts(parts, state).await?;
        if !tenant.role.can_operate() {
            return Err(AppError::forbidden(
                "Operator or Admin privileges required",
            ));
        }
        Ok(Self(tenant))
    }
}

impl FromRequestParts<AppState> for AdminTenant {
    type Rejection = AppError;

    async fn from_request_parts(
        parts: &mut Parts,
        state: &AppState,
    ) -> Result<Self, Self::Rejection> {
        let AuthTenant(tenant) = AuthTenant::from_request_parts(parts, state).await?;
        if !tenant.role.is_admin() {
            return Err(AppError::forbidden("Administrator privileges required"));
        }
        Ok(Self(tenant))
    }
}
