use std::collections::{HashMap, HashSet};

use chrono::Utc;
use sqlx::SqlitePool;
use uuid::Uuid;

use crate::{
    db::{
        fetch_all_zone_sensors, format_ts, row_to_activity, row_to_sensor, row_to_sensor_event,
        row_to_zone,
    },
    error::AppResult,
    models::{
        Activity, ActivityContent, RealtimeEvent, Sensor, SensorEvent, SensorEventSeverity,
        SensorStatus, Tenant, Zone, ZoneState,
    },
    state::AppState,
};

#[derive(Clone, Debug)]
pub struct ArmedSnapshot {
    pub latest_activity: Option<Activity>,
    pub is_armed: bool,
    pub armed_zones: Vec<Zone>,
    pub armed_sensors: Vec<Sensor>,
}

#[derive(Clone, Debug)]
pub struct PresetPreview {
    pub preset_zones: Vec<Zone>,
    pub preset_sensors: Vec<Sensor>,
}

pub async fn fetch_current_armed_snapshot(pool: &SqlitePool) -> AppResult<ArmedSnapshot> {
    let latest_row = sqlx::query(
        "SELECT id, content, tenant_id, created_at FROM activities ORDER BY created_at DESC LIMIT 1",
    )
    .fetch_optional(pool)
    .await?;

    let Some(row) = latest_row else {
        return Ok(ArmedSnapshot {
            latest_activity: None,
            is_armed: false,
            armed_zones: vec![],
            armed_sensors: vec![],
        });
    };

    let activity = row_to_activity(&row)?;
    if !activity.content.is_armed() {
        return Ok(ArmedSnapshot {
            latest_activity: Some(activity),
            is_armed: false,
            armed_zones: vec![],
            armed_sensors: vec![],
        });
    }

    let zone_rows = sqlx::query(
        "SELECT z.id, z.name, z.state, z.arm_stay, z.arm_away, z.created_at
         FROM zones z
         INNER JOIN activity_zones az ON az.zone_id = z.id
         WHERE az.activity_id = ?
         ORDER BY z.name ASC",
    )
    .bind(activity.id.to_string())
    .fetch_all(pool)
    .await?;
    let armed_zones: Vec<Zone> = zone_rows
        .iter()
        .map(row_to_zone)
        .collect::<AppResult<_>>()?;

    let sensor_rows = sqlx::query(
        "SELECT s.id, s.sensor_id, s.name, s.sensor_type, s.location, s.status, s.arm_stay, s.arm_away, s.created_at
         FROM sensors s
         INNER JOIN activity_sensors a ON a.sensor_id = s.id
         WHERE a.activity_id = ?
         ORDER BY s.location ASC",
    )
    .bind(activity.id.to_string())
    .fetch_all(pool)
    .await?;
    let armed_sensors: Vec<Sensor> = sensor_rows
        .iter()
        .map(row_to_sensor)
        .collect::<AppResult<_>>()?;

    Ok(ArmedSnapshot {
        latest_activity: Some(activity),
        is_armed: true,
        armed_zones,
        armed_sensors,
    })
}

pub async fn compute_preset_preview(
    pool: &SqlitePool,
    mode: ActivityContent,
) -> AppResult<PresetPreview> {
    let zone_rows = sqlx::query(
        "SELECT id, name, state, arm_stay, arm_away, created_at FROM zones ORDER BY name ASC",
    )
    .fetch_all(pool)
    .await?;
    let all_zones: Vec<Zone> = zone_rows
        .iter()
        .map(row_to_zone)
        .collect::<AppResult<_>>()?;

    let sensor_rows = sqlx::query(
        "SELECT id, sensor_id, name, sensor_type, location, status, arm_stay, arm_away, created_at
         FROM sensors ORDER BY location ASC",
    )
    .fetch_all(pool)
    .await?;
    let all_sensors: Vec<Sensor> = sensor_rows
        .iter()
        .map(row_to_sensor)
        .collect::<AppResult<_>>()?;

    let all_links = fetch_all_zone_sensors(pool).await?;

    let is_enabled_zone = |z: &Zone| z.state == ZoneState::Enabled;
    let is_eligible_sensor = |s: &Sensor| s.status != SensorStatus::Inactive;

    let selected_zones: Vec<Zone> = all_zones
        .iter()
        .filter(|z| match mode {
            ActivityContent::Stay => is_enabled_zone(z) && z.arm_stay,
            ActivityContent::Away => is_enabled_zone(z) && z.arm_away,
            _ => is_enabled_zone(z),
        })
        .cloned()
        .collect();

    let selected_zone_ids: HashSet<Uuid> = selected_zones.iter().map(|z| z.id).collect();
    let enabled_zone_ids: HashSet<Uuid> = all_zones
        .iter()
        .filter(|z| is_enabled_zone(z))
        .map(|z| z.id)
        .collect();

    let mut sensor_zones: HashMap<Uuid, Vec<Uuid>> = HashMap::new();
    for link in &all_links {
        sensor_zones
            .entry(link.sensor_id)
            .or_default()
            .push(link.zone_id);
    }

    let selected_sensors: Vec<Sensor> = all_sensors
        .into_iter()
        .filter(|s| {
            let matches_mode = match mode {
                ActivityContent::Stay => is_eligible_sensor(s) && s.arm_stay,
                ActivityContent::Away => is_eligible_sensor(s) && s.arm_away,
                _ => is_eligible_sensor(s),
            };
            if !matches_mode {
                return false;
            }
            match sensor_zones.get(&s.id) {
                Some(zids) if !zids.is_empty() => {
                    let in_selected = zids.iter().any(|z| selected_zone_ids.contains(z));
                    let in_enabled = zids.iter().any(|z| enabled_zone_ids.contains(z));
                    in_selected || (in_enabled && selected_zone_ids.is_empty())
                }
                _ => true,
            }
        })
        .collect();

    Ok(PresetPreview {
        preset_zones: selected_zones,
        preset_sensors: selected_sensors,
    })
}

pub async fn resolve_custom_selection(
    pool: &SqlitePool,
    zone_ids: &[Uuid],
    explicit_sensor_ids: &[Uuid],
) -> AppResult<PresetPreview> {
    let uniq_zones: HashSet<Uuid> = zone_ids.iter().copied().collect();
    let mut selected_zones = Vec::new();
    if !uniq_zones.is_empty() {
        let rows = sqlx::query(
            "SELECT id, name, state, arm_stay, arm_away, created_at FROM zones ORDER BY name ASC",
        )
        .fetch_all(pool)
        .await?;
        for row in &rows {
            let z = row_to_zone(row)?;
            if uniq_zones.contains(&z.id) {
                selected_zones.push(z);
            }
        }
    }

    let mut all_sensor_ids: HashSet<Uuid> = explicit_sensor_ids.iter().copied().collect();
    if !uniq_zones.is_empty() {
        let links = fetch_all_zone_sensors(pool).await?;
        for link in links {
            if uniq_zones.contains(&link.zone_id) {
                all_sensor_ids.insert(link.sensor_id);
            }
        }
    }

    let mut selected_sensors = Vec::new();
    if !all_sensor_ids.is_empty() {
        let rows = sqlx::query(
            "SELECT id, sensor_id, name, sensor_type, location, status, arm_stay, arm_away, created_at
             FROM sensors ORDER BY location ASC",
        )
        .fetch_all(pool)
        .await?;
        for row in &rows {
            let s = row_to_sensor(row)?;
            if all_sensor_ids.contains(&s.id) && s.status != SensorStatus::Inactive {
                selected_sensors.push(s);
            }
        }
    }

    Ok(PresetPreview {
        preset_zones: selected_zones,
        preset_sensors: selected_sensors,
    })
}

pub async fn persist_armed_state(
    pool: &SqlitePool,
    tenant: &Tenant,
    mode: ActivityContent,
    zone_ids: &[Uuid],
    sensor_ids: &[Uuid],
) -> AppResult<Activity> {
    let mut tx = pool.begin().await?;
    sqlx::query("DELETE FROM activities")
        .execute(&mut *tx)
        .await?;

    let act_id = Uuid::new_v4();
    let now = Utc::now();
    let now_str = format_ts(now);

    sqlx::query(
        "INSERT INTO activities (id, content, tenant_id, created_at) VALUES (?, ?, ?, ?)",
    )
    .bind(act_id.to_string())
    .bind(mode.as_str())
    .bind(tenant.id.to_string())
    .bind(&now_str)
    .execute(&mut *tx)
    .await?;

    let mut uniq_zones = HashSet::new();
    for z_id in zone_ids {
        if uniq_zones.insert(*z_id) {
            sqlx::query(
                "INSERT OR IGNORE INTO activity_zones (id, activity_id, zone_id) VALUES (?, ?, ?)",
            )
            .bind(Uuid::new_v4().to_string())
            .bind(act_id.to_string())
            .bind(z_id.to_string())
            .execute(&mut *tx)
            .await?;
        }
    }

    let mut uniq_sensors = HashSet::new();
    for s_id in sensor_ids {
        if uniq_sensors.insert(*s_id) {
            sqlx::query(
                "INSERT OR IGNORE INTO activity_sensors (id, activity_id, sensor_id) VALUES (?, ?, ?)",
            )
            .bind(Uuid::new_v4().to_string())
            .bind(act_id.to_string())
            .bind(s_id.to_string())
            .execute(&mut *tx)
            .await?;
        }
    }

    let audit = format!(
        "System armed ({}) by {} — {} zone(s), {} sensor(s)",
        mode.as_str(),
        tenant.username,
        uniq_zones.len(),
        uniq_sensors.len()
    );
    sqlx::query("INSERT INTO messages (id, content, message_type, created_at) VALUES (?, ?, 'INFO', ?)")
        .bind(Uuid::new_v4().to_string())
        .bind(&audit)
        .bind(&now_str)
        .execute(&mut *tx)
        .await?;

    tx.commit().await?;

    Ok(Activity {
        id: act_id,
        content: mode,
        tenant_id: Some(tenant.id),
        created_at: now,
    })
}

pub async fn disarm_system(pool: &SqlitePool, tenant: &Tenant) -> AppResult<Activity> {
    let mut tx = pool.begin().await?;
    let now = Utc::now();
    let now_str = format_ts(now);

    sqlx::query("DELETE FROM activities")
        .execute(&mut *tx)
        .await?;

    let act_id = Uuid::new_v4();
    sqlx::query(
        "INSERT INTO activities (id, content, tenant_id, created_at) VALUES (?, 'DISARMED', ?, ?)",
    )
    .bind(act_id.to_string())
    .bind(tenant.id.to_string())
    .bind(&now_str)
    .execute(&mut *tx)
    .await?;

    sqlx::query(
        "UPDATE sensor_events SET acknowledged = 1, acknowledged_at = ?
         WHERE acknowledged = 0 AND event_topic = 'ALERT'",
    )
    .bind(&now_str)
    .execute(&mut *tx)
    .await?;

    sqlx::query("UPDATE sensors SET status = 'ACTIVE' WHERE status = 'TRIGGERED'")
        .execute(&mut *tx)
        .await?;

    let audit = format!("System disarmed by {}", tenant.username);
    sqlx::query("INSERT INTO messages (id, content, message_type, created_at) VALUES (?, ?, 'INFO', ?)")
        .bind(Uuid::new_v4().to_string())
        .bind(&audit)
        .bind(&now_str)
        .execute(&mut *tx)
        .await?;

    tx.commit().await?;

    Ok(Activity {
        id: act_id,
        content: ActivityContent::Disarmed,
        tenant_id: Some(tenant.id),
        created_at: now,
    })
}

pub async fn fetch_active_sensor_events(pool: &SqlitePool) -> AppResult<Vec<SensorEvent>> {
    let rows = sqlx::query(
        "SELECT id, sensor_id, hardware_sensor_id, sensor_name, sensor_location,
                event_topic, severity, content, siren_fired, acknowledged, acknowledged_at, created_at
         FROM sensor_events
         WHERE acknowledged = 0
         ORDER BY CASE WHEN severity = 'CRITICAL' THEN 0 ELSE 1 END ASC, created_at DESC",
    )
    .fetch_all(pool)
    .await?;

    rows.iter().map(row_to_sensor_event).collect()
}

pub async fn has_active_fired_siren(pool: &SqlitePool) -> AppResult<bool> {
    let row: Option<(i64,)> = sqlx::query_as(
        "SELECT 1 FROM sensor_events
         WHERE acknowledged = 0 AND event_topic = 'ALERT' AND siren_fired = 1
         LIMIT 1",
    )
    .fetch_optional(pool)
    .await?;

    Ok(row.is_some())
}

pub async fn acknowledge_sensor_event(pool: &SqlitePool, event_id: Uuid) -> AppResult<bool> {
    let row = sqlx::query(
        "SELECT id, sensor_id, hardware_sensor_id, sensor_name, sensor_location,
                event_topic, severity, content, siren_fired, acknowledged, acknowledged_at, created_at
         FROM sensor_events WHERE id = ?",
    )
    .bind(event_id.to_string())
    .fetch_optional(pool)
    .await?;

    let Some(row) = row else {
        return Ok(false);
    };
    let ev = row_to_sensor_event(&row)?;
    let now_str = format_ts(Utc::now());

    sqlx::query("UPDATE sensor_events SET acknowledged = 1, acknowledged_at = ? WHERE id = ?")
        .bind(&now_str)
        .bind(event_id.to_string())
        .execute(pool)
        .await?;

    if let Some(sensor_id) = ev.sensor_id {
        restore_sensor_status_if_clear(pool, sensor_id).await?;
    }

    Ok(true)
}

pub async fn clear_all_sensor_events(pool: &SqlitePool) -> AppResult<()> {
    let mut tx = pool.begin().await?;
    let now_str = format_ts(Utc::now());

    sqlx::query("UPDATE sensor_events SET acknowledged = 1, acknowledged_at = ? WHERE acknowledged = 0")
        .bind(&now_str)
        .execute(&mut *tx)
        .await?;

    sqlx::query(
        "UPDATE sensors SET status = 'ACTIVE' WHERE status IN ('TRIGGERED', 'MALFUNCTIONING')",
    )
    .execute(&mut *tx)
    .await?;

    tx.commit().await?;
    Ok(())
}

async fn restore_sensor_status_if_clear(pool: &SqlitePool, sensor_id: Uuid) -> AppResult<()> {
    let remaining: Option<(i64,)> = sqlx::query_as(
        "SELECT 1 FROM sensor_events
         WHERE sensor_id = ? AND acknowledged = 0 AND severity = 'CRITICAL'
         LIMIT 1",
    )
    .bind(sensor_id.to_string())
    .fetch_optional(pool)
    .await?;

    if remaining.is_none() {
        sqlx::query(
            "UPDATE sensors SET status = 'ACTIVE'
             WHERE id = ? AND status IN ('TRIGGERED', 'MALFUNCTIONING')",
        )
        .bind(sensor_id.to_string())
        .execute(pool)
        .await?;
    }

    Ok(())
}

pub async fn broadcast_dashboard_snapshot(state: &AppState) {
    let Ok(snap) = fetch_current_armed_snapshot(&state.pool).await else {
        return;
    };
    let Ok(events) = fetch_active_sensor_events(&state.pool).await else {
        return;
    };
    let siren_active = has_active_fired_siren(&state.pool).await.unwrap_or(false);
    let mode = snap
        .latest_activity
        .as_ref()
        .map(|a| a.content)
        .unwrap_or(ActivityContent::Disarmed);

    let active_alerts = events
        .iter()
        .filter(|e| e.event_topic == crate::models::SensorEventTopic::Alert)
        .count();
    let active_warnings = events
        .iter()
        .filter(|e| e.event_topic == crate::models::SensorEventTopic::Warn)
        .count();
    let active_failures = events
        .iter()
        .filter(|e| e.event_topic == crate::models::SensorEventTopic::Fail)
        .count();

    state.broadcast(RealtimeEvent::DashboardUpdated {
        is_armed: snap.is_armed,
        mode,
        active_alerts,
        active_warnings,
        active_failures,
        siren_active,
    });
}

pub fn count_by_severity(events: &[SensorEvent]) -> (usize, usize) {
    let critical = events
        .iter()
        .filter(|e| e.severity == SensorEventSeverity::Critical)
        .count();
    let warning = events
        .iter()
        .filter(|e| e.severity == SensorEventSeverity::Warning)
        .count();
    (critical, warning)
}
