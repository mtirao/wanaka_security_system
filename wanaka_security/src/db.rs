use std::{path::Path, str::FromStr, time::Duration};

use chrono::{DateTime, Utc};
use sqlx::{
    Row, SqlitePool,
    sqlite::{SqliteConnectOptions, SqliteJournalMode, SqlitePoolOptions, SqliteSynchronous},
};
use uuid::Uuid;

use crate::{
    auth::hash_password,
    config::Config,
    error::{AppError, AppResult},
    models::{
        Activity, ActivityContent, Message, MessageType, Profile, Sensor, SensorEvent,
        SensorEventSeverity, SensorEventTopic, SensorStatus, SensorType, Tenant, TenantRole, Zone,
        ZoneSensor, ZoneState,
    },
};

pub async fn init_pool(database_url: &str) -> AppResult<SqlitePool> {
    if let Some(file_path) = extract_sqlite_file_path(database_url)
        && let Some(parent) = Path::new(&file_path).parent()
        && !parent.as_os_str().is_empty()
    {
        std::fs::create_dir_all(parent)
            .map_err(|e| AppError::internal(format!("Failed to create SQLite directory: {e}")))?;
    }

    let opts = SqliteConnectOptions::from_str(database_url)
        .map_err(|e| AppError::internal(format!("Invalid DATABASE_URL '{database_url}': {e}")))?
        .create_if_missing(true)
        .foreign_keys(true)
        .journal_mode(SqliteJournalMode::Wal)
        .synchronous(SqliteSynchronous::Normal)
        .busy_timeout(Duration::from_secs(5))
        .pragma("cache_size", "-4000")
        .pragma("temp_store", "MEMORY");

    let max_conns = if database_url.contains(":memory:") {
        1
    } else {
        4
    };

    let pool = SqlitePoolOptions::new()
        .max_connections(max_conns)
        .connect_with(opts)
        .await?;

    sqlx::migrate!("./migrations")
        .run(&pool)
        .await
        .map_err(|e| AppError::internal(format!("Database migration failed: {e}")))?;

    Ok(pool)
}

fn extract_sqlite_file_path(database_url: &str) -> Option<String> {
    if database_url.contains(":memory:") {
        return None;
    }
    let stripped = database_url
        .strip_prefix("sqlite://")
        .or_else(|| database_url.strip_prefix("sqlite:"))?;
    let path_only = stripped.split('?').next().unwrap_or(stripped);
    if path_only.is_empty() || path_only == ":memory:" {
        None
    } else {
        Some(path_only.to_string())
    }
}

pub async fn ensure_admin_exists(pool: &SqlitePool, config: &Config) -> AppResult<()> {
    let existing_admin: Option<(String,)> =
        sqlx::query_as("SELECT id FROM tenants WHERE role = 'ADMIN' LIMIT 1")
            .fetch_optional(pool)
            .await?;

    if existing_admin.is_some() {
        return Ok(());
    }

    let admin_user = config.admin_user.trim();
    let existing_by_name: Option<(String,)> =
        sqlx::query_as("SELECT id FROM tenants WHERE username = ? LIMIT 1")
            .bind(admin_user)
            .fetch_optional(pool)
            .await?;

    if let Some((id,)) = existing_by_name {
        sqlx::query("UPDATE tenants SET role = 'ADMIN', status = 'enabled' WHERE id = ?")
            .bind(&id)
            .execute(pool)
            .await?;
        tracing::info!(username = %admin_user, "Promoted existing user to ADMIN");
        return Ok(());
    }

    let (password, is_default) = match &config.admin_password {
        Some(p) => (p.clone(), false),
        None => ("admin123".to_string(), true),
    };

    let hashed = hash_password(password).await?;
    let id = Uuid::new_v4().to_string();
    let now = format_ts(Utc::now());

    sqlx::query(
        "INSERT INTO tenants (id, username, password_hash, role, status, created_at)
         VALUES (?, ?, ?, 'ADMIN', 'enabled', ?)",
    )
    .bind(&id)
    .bind(admin_user)
    .bind(&hashed)
    .bind(&now)
    .execute(pool)
    .await?;

    if is_default {
        tracing::warn!(
            username = %admin_user,
            "Seeded initial ADMIN account with default password 'admin123'. Change it immediately or set WANAKA_ADMIN_PASSWORD."
        );
    } else {
        tracing::info!(
            username = %admin_user,
            "Seeded initial ADMIN account using WANAKA_ADMIN_PASSWORD."
        );
    }

    Ok(())
}

// ---------------------------------------------------------------------------
// Timestamp & UUID helpers
// ---------------------------------------------------------------------------

pub fn format_ts(dt: DateTime<Utc>) -> String {
    dt.to_rfc3339_opts(chrono::SecondsFormat::Micros, true)
}

pub fn parse_ts(raw: &str) -> DateTime<Utc> {
    DateTime::parse_from_rfc3339(raw)
        .map(|dt| dt.with_timezone(&Utc))
        .unwrap_or_else(|_| Utc::now())
}

pub fn parse_uuid(raw: &str) -> AppResult<Uuid> {
    Uuid::parse_str(raw.trim()).map_err(|_| AppError::bad_request("Invalid UUID format"))
}

// ---------------------------------------------------------------------------
// Row Mappers
// ---------------------------------------------------------------------------

pub fn row_to_tenant(row: &sqlx::sqlite::SqliteRow) -> AppResult<Tenant> {
    let id_str: String = row.try_get("id")?;
    let role_str: String = row.try_get("role")?;
    let created_str: String = row.try_get("created_at")?;
    Ok(Tenant {
        id: parse_uuid(&id_str)?,
        username: row.try_get("username")?,
        password_hash: row.try_get("password_hash")?,
        role: TenantRole::parse(&role_str).unwrap_or(TenantRole::Viewer),
        status: row.try_get("status")?,
        created_at: parse_ts(&created_str),
    })
}

pub fn row_to_profile(row: &sqlx::sqlite::SqliteRow) -> AppResult<Profile> {
    let id_str: String = row.try_get("id")?;
    let tenant_id_str: String = row.try_get("tenant_id")?;
    Ok(Profile {
        id: parse_uuid(&id_str)?,
        tenant_id: parse_uuid(&tenant_id_str)?,
        cell_phone: row.try_get("cell_phone")?,
        email: row.try_get("email")?,
        first_name: row.try_get("first_name")?,
        last_name: row.try_get("last_name")?,
        phone: row.try_get("phone")?,
        gender: row.try_get("gender")?,
        address: row.try_get("address")?,
        city: row.try_get("city")?,
    })
}

pub fn row_to_activity(row: &sqlx::sqlite::SqliteRow) -> AppResult<Activity> {
    let id_str: String = row.try_get("id")?;
    let content_str: String = row.try_get("content")?;
    let tenant_id_str: Option<String> = row.try_get("tenant_id")?;
    let created_str: String = row.try_get("created_at")?;
    Ok(Activity {
        id: parse_uuid(&id_str)?,
        content: ActivityContent::parse(&content_str).unwrap_or(ActivityContent::Disarmed),
        tenant_id: tenant_id_str.as_deref().and_then(|s| Uuid::parse_str(s).ok()),
        created_at: parse_ts(&created_str),
    })
}

pub fn row_to_message(row: &sqlx::sqlite::SqliteRow) -> AppResult<Message> {
    let id_str: String = row.try_get("id")?;
    let type_str: String = row.try_get("message_type")?;
    let created_str: String = row.try_get("created_at")?;
    Ok(Message {
        id: parse_uuid(&id_str)?,
        content: row.try_get("content")?,
        message_type: MessageType::parse(&type_str).unwrap_or(MessageType::Info),
        created_at: parse_ts(&created_str),
    })
}

pub fn row_to_zone(row: &sqlx::sqlite::SqliteRow) -> AppResult<Zone> {
    let id_str: String = row.try_get("id")?;
    let state_str: String = row.try_get("state")?;
    let arm_stay: i64 = row.try_get("arm_stay")?;
    let arm_away: i64 = row.try_get("arm_away")?;
    let created_str: String = row.try_get("created_at")?;
    Ok(Zone {
        id: parse_uuid(&id_str)?,
        name: row.try_get("name")?,
        state: ZoneState::parse(&state_str).unwrap_or(ZoneState::Enabled),
        arm_stay: arm_stay != 0,
        arm_away: arm_away != 0,
        created_at: parse_ts(&created_str),
    })
}

pub fn row_to_sensor(row: &sqlx::sqlite::SqliteRow) -> AppResult<Sensor> {
    let id_str: String = row.try_get("id")?;
    let sensor_id_str: String = row.try_get("sensor_id")?;
    let type_str: String = row.try_get("sensor_type")?;
    let status_str: String = row.try_get("status")?;
    let arm_stay: i64 = row.try_get("arm_stay")?;
    let arm_away: i64 = row.try_get("arm_away")?;
    let created_str: String = row.try_get("created_at")?;
    Ok(Sensor {
        id: parse_uuid(&id_str)?,
        sensor_id: parse_uuid(&sensor_id_str)?,
        name: row.try_get("name")?,
        sensor_type: SensorType::parse(&type_str).unwrap_or(SensorType::Door),
        location: row.try_get("location")?,
        status: SensorStatus::parse(&status_str).unwrap_or(SensorStatus::Active),
        arm_stay: arm_stay != 0,
        arm_away: arm_away != 0,
        created_at: parse_ts(&created_str),
    })
}

pub fn row_to_zone_sensor(row: &sqlx::sqlite::SqliteRow) -> AppResult<ZoneSensor> {
    let id_str: String = row.try_get("id")?;
    let zone_id_str: String = row.try_get("zone_id")?;
    let sensor_id_str: String = row.try_get("sensor_id")?;
    Ok(ZoneSensor {
        id: parse_uuid(&id_str)?,
        zone_id: parse_uuid(&zone_id_str)?,
        sensor_id: parse_uuid(&sensor_id_str)?,
    })
}

pub fn row_to_sensor_event(row: &sqlx::sqlite::SqliteRow) -> AppResult<SensorEvent> {
    let id_str: String = row.try_get("id")?;
    let sensor_id_str: Option<String> = row.try_get("sensor_id")?;
    let hw_id_str: Option<String> = row.try_get("hardware_sensor_id")?;
    let topic_str: String = row.try_get("event_topic")?;
    let sev_str: String = row.try_get("severity")?;
    let siren_fired: i64 = row.try_get("siren_fired")?;
    let acknowledged: i64 = row.try_get("acknowledged")?;
    let ack_at_str: Option<String> = row.try_get("acknowledged_at")?;
    let created_str: String = row.try_get("created_at")?;
    Ok(SensorEvent {
        id: parse_uuid(&id_str)?,
        sensor_id: sensor_id_str
            .as_deref()
            .and_then(|s| Uuid::parse_str(s).ok()),
        hardware_sensor_id: hw_id_str.as_deref().and_then(|s| Uuid::parse_str(s).ok()),
        sensor_name: row.try_get("sensor_name")?,
        sensor_location: row.try_get("sensor_location")?,
        event_topic: SensorEventTopic::parse(&topic_str).unwrap_or(SensorEventTopic::Alert),
        severity: SensorEventSeverity::parse(&sev_str).unwrap_or(SensorEventSeverity::Warning),
        content: row.try_get("content")?,
        siren_fired: siren_fired != 0,
        acknowledged: acknowledged != 0,
        acknowledged_at: ack_at_str.as_deref().map(parse_ts),
        created_at: parse_ts(&created_str),
    })
}

// ---------------------------------------------------------------------------
// Common Queries
// ---------------------------------------------------------------------------

pub async fn insert_message(
    pool: &SqlitePool,
    message_type: MessageType,
    content: &str,
) -> AppResult<Message> {
    let id = Uuid::new_v4();
    let now = Utc::now();
    sqlx::query(
        "INSERT INTO messages (id, content, message_type, created_at) VALUES (?, ?, ?, ?)",
    )
    .bind(id.to_string())
    .bind(content)
    .bind(message_type.as_db_str())
    .bind(format_ts(now))
    .execute(pool)
    .await?;

    Ok(Message {
        id,
        content: content.to_string(),
        message_type,
        created_at: now,
    })
}

pub async fn fetch_tenant_by_id(pool: &SqlitePool, id: Uuid) -> AppResult<Option<Tenant>> {
    let row = sqlx::query(
        "SELECT id, username, password_hash, role, status, created_at FROM tenants WHERE id = ?",
    )
    .bind(id.to_string())
    .fetch_optional(pool)
    .await?;

    row.as_ref().map(row_to_tenant).transpose()
}

pub async fn fetch_tenant_by_username(
    pool: &SqlitePool,
    username: &str,
) -> AppResult<Option<Tenant>> {
    let row = sqlx::query(
        "SELECT id, username, password_hash, role, status, created_at FROM tenants WHERE username = ?",
    )
    .bind(username)
    .fetch_optional(pool)
    .await?;

    row.as_ref().map(row_to_tenant).transpose()
}

pub async fn fetch_all_zone_sensors(pool: &SqlitePool) -> AppResult<Vec<ZoneSensor>> {
    let rows = sqlx::query("SELECT id, zone_id, sensor_id FROM zone_sensors")
        .fetch_all(pool)
        .await?;
    rows.iter().map(row_to_zone_sensor).collect()
}
