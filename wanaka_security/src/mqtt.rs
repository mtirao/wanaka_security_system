use std::time::Duration;

use chrono::{DateTime, Duration as ChronoDuration, Utc};
use rumqttc::{AsyncClient, Event, Incoming, MqttOptions, QoS};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use url::Url;
use uuid::Uuid;

use crate::{
    arming::{
        ArmedSnapshot, broadcast_dashboard_snapshot, disarm_system, fetch_current_armed_snapshot,
        has_active_fired_siren, persist_armed_state,
    },
    db::{format_ts, insert_message, row_to_sensor},
    error::AppResult,
    models::{
        ActivityContent, ArmStatusResponse, DiscoveryStatusDto, Message, MessageType,
        RealtimeEvent, Sensor, SensorDto, SensorEvent, SensorEventDto, SensorEventSeverity,
        SensorEventTopic, SensorStatus, SensorType, Tenant,
    },
    state::{AppState, ArmCommandTracker, CommandSensorTarget, CommandState, DiscoverySession},
};

// ---------------------------------------------------------------------------
// MQTT JSON Wire Payloads (100% compatible with wanaka_sensor ESP32-C6)
// ---------------------------------------------------------------------------

#[derive(Debug, Serialize)]
struct MqttDiscoveryRequest {
    action: &'static str,
    #[serde(rename = "requestId")]
    request_id: Uuid,
    timestamp: i64,
}

#[derive(Debug, Serialize)]
struct MqttArmCommand {
    action: &'static str,
    mode: &'static str,
    #[serde(rename = "requestId")]
    request_id: Uuid,
    sensors: Vec<Uuid>,
    timestamp: i64,
}

#[derive(Debug, Serialize)]
struct MqttSirenCommand {
    action: &'static str,
    sirens: Vec<Uuid>,
    #[serde(rename = "triggeredBy", skip_serializing_if = "Option::is_none")]
    triggered_by: Option<Uuid>,
    #[serde(rename = "sensorName", skip_serializing_if = "Option::is_none")]
    sensor_name: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    location: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    message: Option<String>,
    timestamp: i64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MqttSensorAck {
    pub request_id: Uuid,
    pub sensor_id: Uuid,
    pub ok: bool,
    pub error: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MqttSensorRegistration {
    pub request_id: Uuid,
    pub sensor_id: Uuid,
    pub name: String,
    pub sensor_type: SensorType,
    pub location: String,
    pub status: Option<SensorStatus>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MqttSensorEvent {
    pub sensor_id: Uuid,
    pub message: Option<String>,
}

#[derive(Debug, Deserialize)]
struct RawAckPayload {
    action: String,
    #[serde(rename = "requestId")]
    request_id: Uuid,
    id: Option<Uuid>,
    #[serde(rename = "sensorId")]
    sensor_id: Option<Uuid>,
    status: Option<String>,
    error: Option<String>,
}

#[derive(Debug, Deserialize)]
struct RawRegisterPayload {
    action: Option<String>,
    #[serde(rename = "requestId")]
    request_id: Uuid,
    id: Option<Uuid>,
    #[serde(rename = "sensorId")]
    sensor_id: Option<Uuid>,
    name: Option<String>,
    #[serde(rename = "type")]
    sensor_type: String,
    location: String,
    status: Option<String>,
}

#[derive(Debug, Deserialize)]
struct RawEventPayload {
    id: Option<Uuid>,
    #[serde(rename = "sensorId")]
    sensor_id: Option<Uuid>,
    message: Option<String>,
    msg: Option<String>,
    content: Option<String>,
}

pub fn parse_sensor_ack(payload: &str) -> Option<MqttSensorAck> {
    let raw: RawAckPayload = serde_json::from_str(payload).ok()?;
    let act = raw.action.trim().to_lowercase();
    if act != "ack" && act != "confirm" {
        return None;
    }
    let hw_uuid = raw.id.or(raw.sensor_id)?;
    let status_str = raw
        .status
        .unwrap_or_else(|| "ok".to_string())
        .trim()
        .to_lowercase();
    let ok = match status_str.as_str() {
        "ok" | "success" | "confirmed" => true,
        "error" | "fail" | "failed" => false,
        _ => return None,
    };
    Some(MqttSensorAck {
        request_id: raw.request_id,
        sensor_id: hw_uuid,
        ok,
        error: raw.error,
    })
}

pub fn parse_sensor_registration(payload: &str) -> Option<MqttSensorRegistration> {
    let raw: RawRegisterPayload = serde_json::from_str(payload).ok()?;
    if let Some(act) = &raw.action {
        let lower = act.trim().to_lowercase();
        if matches!(
            lower.as_str(),
            "discover" | "arm" | "disarm" | "ack" | "confirm" | "fire" | "silence"
        ) {
            return None;
        }
    }
    let hw_uuid = raw.id.or(raw.sensor_id)?;
    let sensor_type = SensorType::parse(&raw.sensor_type)?;
    let location = raw.location.trim().to_string();
    if location.is_empty() {
        return None;
    }
    let trimmed_name = raw.name.unwrap_or_default().trim().to_string();
    let name = if trimmed_name.is_empty() {
        location.clone()
    } else {
        trimmed_name
    };
    let status = match raw.status {
        Some(s) => Some(SensorStatus::parse(&s)?),
        None => None,
    };
    Some(MqttSensorRegistration {
        request_id: raw.request_id,
        sensor_id: hw_uuid,
        name,
        sensor_type,
        location,
        status,
    })
}

pub fn parse_sensor_event(payload: &str) -> Option<MqttSensorEvent> {
    let raw: RawEventPayload = serde_json::from_str(payload).ok()?;
    let hw_uuid = raw.id.or(raw.sensor_id)?;
    let msg = raw
        .message
        .or(raw.msg)
        .or(raw.content)
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());
    Some(MqttSensorEvent {
        sensor_id: hw_uuid,
        message: msg,
    })
}

fn payload_action_lower(payload: &str) -> Option<String> {
    let val: Value = serde_json::from_str(payload).ok()?;
    val.get("action")
        .and_then(|a| a.as_str())
        .map(|s| s.trim().to_lowercase())
}

// ---------------------------------------------------------------------------
// Discovery Session Management (3-hour window, multi-sensor)
// ---------------------------------------------------------------------------

pub async fn get_active_discovery_status(state: &AppState) -> DiscoveryStatusDto {
    let now = Utc::now();
    let mut guard = state.discovery_session.write().await;
    match guard.as_ref() {
        Some(sess) if now <= sess.expires_at => DiscoveryStatusDto {
            active: true,
            request_id: Some(sess.request_id),
            expires_at: Some(sess.expires_at),
            expires_at_unix: Some(sess.expires_at.timestamp()),
        },
        Some(_) => {
            *guard = None;
            DiscoveryStatusDto {
                active: false,
                request_id: None,
                expires_at: None,
                expires_at_unix: None,
            }
        }
        None => DiscoveryStatusDto {
            active: false,
            request_id: None,
            expires_at: None,
            expires_at_unix: None,
        },
    }
}

pub async fn is_valid_discovery_request(state: &AppState, candidate: Uuid) -> bool {
    let status = get_active_discovery_status(state).await;
    status.active && status.request_id == Some(candidate)
}

pub async fn set_discovery_session_for_test(
    state: &AppState,
    request_id: Uuid,
    expires_at: DateTime<Utc>,
) {
    *state.discovery_session.write().await = Some(DiscoverySession {
        request_id,
        expires_at,
    });
}

pub async fn publish_sensor_discovery(state: &AppState) -> Result<DiscoveryStatusDto, String> {
    let request_id = Uuid::new_v4();
    let expires_at = Utc::now() + ChronoDuration::seconds(state.config.discovery_window_seconds);
    let expires_unix = expires_at.timestamp();

    *state.discovery_session.write().await = Some(DiscoverySession {
        request_id,
        expires_at,
    });

    let payload = serde_json::to_string(&MqttDiscoveryRequest {
        action: "discover",
        request_id,
        timestamp: expires_unix,
    })
    .map_err(|e| format!("Failed to serialize discovery request: {e}"))?;

    if let Err(err) = state.mqtt_publisher.publish("info", payload).await {
        *state.discovery_session.write().await = None;
        return Err(format!("Could not publish to Mosquitto: {err}"));
    }

    Ok(DiscoveryStatusDto {
        active: true,
        request_id: Some(request_id),
        expires_at: Some(expires_at),
        expires_at_unix: Some(expires_unix),
    })
}

pub async fn upsert_auto_registered_sensor(
    state: &AppState,
    reg: &MqttSensorRegistration,
) -> AppResult<(Sensor, bool)> {
    let existing_row = sqlx::query(
        "SELECT id, sensor_id, name, sensor_type, location, status, arm_stay, arm_away, created_at
         FROM sensors WHERE sensor_id = ?",
    )
    .bind(reg.sensor_id.to_string())
    .fetch_optional(&state.pool)
    .await?;

    if let Some(row) = existing_row {
        let mut sensor = row_to_sensor(&row)?;
        let next_status = reg.status.unwrap_or(sensor.status);
        sqlx::query(
            "UPDATE sensors SET name = ?, sensor_type = ?, location = ?, status = ? WHERE id = ?",
        )
        .bind(&reg.name)
        .bind(reg.sensor_type.as_str())
        .bind(&reg.location)
        .bind(next_status.as_str())
        .bind(sensor.id.to_string())
        .execute(&state.pool)
        .await?;

        sensor.name = reg.name.clone();
        sensor.sensor_type = reg.sensor_type;
        sensor.location = reg.location.clone();
        sensor.status = next_status;
        return Ok((sensor, false));
    }

    let id = Uuid::new_v4();
    let now = Utc::now();
    let status = reg.status.unwrap_or(SensorStatus::Active);
    let arm_stay = reg.sensor_type.default_arm_stay();

    sqlx::query(
        "INSERT INTO sensors (id, sensor_id, name, sensor_type, location, status, arm_stay, arm_away, created_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, 1, ?)",
    )
    .bind(id.to_string())
    .bind(reg.sensor_id.to_string())
    .bind(&reg.name)
    .bind(reg.sensor_type.as_str())
    .bind(&reg.location)
    .bind(status.as_str())
    .bind(i64::from(arm_stay))
    .bind(format_ts(now))
    .execute(&state.pool)
    .await?;

    let created = Sensor {
        id,
        sensor_id: reg.sensor_id,
        name: reg.name.clone(),
        sensor_type: reg.sensor_type,
        location: reg.location.clone(),
        status,
        arm_stay,
        arm_away: true,
        created_at: now,
    };

    Ok((created, true))
}

// ---------------------------------------------------------------------------
// Arm / Disarm Confirmation State Machine
// ---------------------------------------------------------------------------

fn operation_verb(mode: ActivityContent) -> String {
    match mode {
        ActivityContent::Disarmed => "Disarm".to_string(),
        other => format!("Arm {}", other.as_str()),
    }
}

fn sensor_to_target(s: &Sensor) -> CommandSensorTarget {
    CommandSensorTarget {
        sensor_db_id: s.id,
        sensor_uuid: s.sensor_id,
        sensor_name: s.display_name().to_string(),
        sensor_location: s.location.clone(),
    }
}

pub async fn get_arm_status(state: &AppState) -> ArmStatusResponse {
    let guard = state.arm_tracker.lock().await;
    match guard.as_ref() {
        Some(tr) => tr.to_status_response(Utc::now()),
        None => ArmStatusResponse::idle(),
    }
}

pub async fn dismiss_arm_tracker(state: &AppState) -> ArmStatusResponse {
    let mut guard = state.arm_tracker.lock().await;
    if let Some(tr) = guard.as_ref()
        && tr.state != CommandState::Pending
    {
        *guard = None;
    }
    let resp = match guard.as_ref() {
        Some(tr) => tr.to_status_response(Utc::now()),
        None => ArmStatusResponse::idle(),
    };
    drop(guard);
    state.broadcast(RealtimeEvent::ArmStatusChanged {
        status: resp.clone(),
    });
    resp
}

pub async fn start_arm_command(
    state: &AppState,
    tenant: Tenant,
    mode: ActivityContent,
    zone_ids: Vec<Uuid>,
    target_sensors: Vec<Sensor>,
) -> AppResult<ArmStatusResponse> {
    start_operation(state, tenant, mode, zone_ids, target_sensors).await
}

pub async fn start_disarm_command(
    state: &AppState,
    tenant: Tenant,
    target_sensors: Vec<Sensor>,
) -> AppResult<ArmStatusResponse> {
    publish_siren_silence_if_needed(state).await;
    start_operation(state, tenant, ActivityContent::Disarmed, vec![], target_sensors).await
}

async fn start_operation(
    state: &AppState,
    tenant: Tenant,
    mode: ActivityContent,
    zone_ids: Vec<Uuid>,
    target_sensors: Vec<Sensor>,
) -> AppResult<ArmStatusResponse> {
    let mut seen_hw = std::collections::HashSet::new();
    let targets: Vec<CommandSensorTarget> = target_sensors
        .iter()
        .filter(|s| seen_hw.insert(s.sensor_id))
        .map(sensor_to_target)
        .collect();

    let req_id = Uuid::new_v4();
    let now = Utc::now();
    let timeout_secs = state.config.arm_timeout_seconds;
    let expires_at = now + ChronoDuration::seconds(timeout_secs as i64);

    if targets.is_empty() {
        finalize_db_action(state, &tenant, mode, &zone_ids, &[]).await?;
        let completed = ArmCommandTracker {
            request_id: req_id,
            mode,
            initiated_by: tenant,
            zone_ids,
            targets: vec![],
            confirmed_uuids: vec![],
            failed_sensors: vec![],
            started_at: now,
            expires_at,
            state: CommandState::Completed,
            summary_message: Some(format!(
                "{} completed (no sensors required confirmation).",
                operation_verb(mode)
            )),
        };
        let status = completed.to_status_response(Utc::now());
        *state.arm_tracker.lock().await = Some(completed);
        state.broadcast(RealtimeEvent::ArmStatusChanged {
            status: status.clone(),
        });
        broadcast_dashboard_snapshot(state).await;
        return Ok(status);
    }

    let pending = ArmCommandTracker {
        request_id: req_id,
        mode,
        initiated_by: tenant.clone(),
        zone_ids: zone_ids.clone(),
        targets: targets.clone(),
        confirmed_uuids: vec![],
        failed_sensors: vec![],
        started_at: now,
        expires_at,
        state: CommandState::Pending,
        summary_message: None,
    };
    *state.arm_tracker.lock().await = Some(pending.clone());

    let cmd = MqttArmCommand {
        action: if mode == ActivityContent::Disarmed {
            "disarm"
        } else {
            "arm"
        },
        mode: mode.as_str(),
        request_id: req_id,
        sensors: targets.iter().map(|t| t.sensor_uuid).collect(),
        timestamp: expires_at.timestamp(),
    };
    let payload = serde_json::to_string(&cmd).unwrap_or_default();

    match state.mqtt_publisher.publish("info", payload).await {
        Err(err) => {
            let err_summary = format!(
                "{} continued, but failed to publish MQTT command to sensors: {err}",
                operation_verb(mode)
            );
            let sensor_db_ids: Vec<Uuid> = targets.iter().map(|t| t.sensor_db_id).collect();
            finalize_db_action(state, &tenant, mode, &zone_ids, &sensor_db_ids).await?;
            let _ = insert_message(&state.pool, MessageType::Fail, &err_summary).await;

            let failed = ArmCommandTracker {
                state: CommandState::CompletedWithErrors,
                summary_message: Some(err_summary),
                ..pending
            };
            let status = failed.to_status_response(Utc::now());
            *state.arm_tracker.lock().await = Some(failed);
            state.broadcast(RealtimeEvent::ArmStatusChanged {
                status: status.clone(),
            });
            broadcast_dashboard_snapshot(state).await;
            Ok(status)
        }
        Ok(()) => {
            let status = pending.to_status_response(Utc::now());
            state.broadcast(RealtimeEvent::ArmStatusChanged {
                status: status.clone(),
            });

            // Background timeout watchdog (default 10 minutes)
            let state_clone = state.clone();
            tokio::spawn(async move {
                tokio::time::sleep(Duration::from_secs(timeout_secs)).await;
                let _ = force_expire_arm_command(&state_clone, req_id).await;
            });

            Ok(status)
        }
    }
}

async fn finalize_db_action(
    state: &AppState,
    tenant: &Tenant,
    mode: ActivityContent,
    zone_ids: &[Uuid],
    sensor_ids: &[Uuid],
) -> AppResult<()> {
    match mode {
        ActivityContent::Disarmed => {
            publish_siren_silence_if_needed(state).await;
            disarm_system(&state.pool, tenant).await?;
        }
        _ => {
            persist_armed_state(&state.pool, tenant, mode, zone_ids, sensor_ids).await?;
        }
    }
    Ok(())
}

fn lookup_target_name(uuid: Uuid, targets: &[CommandSensorTarget]) -> String {
    targets
        .iter()
        .find(|t| t.sensor_uuid == uuid)
        .map(|t| t.sensor_name.clone())
        .unwrap_or_else(|| uuid.to_string())
}

fn build_final_outcome(tr: &ArmCommandTracker, timed_out: bool) -> (CommandState, String) {
    let missing: Vec<&CommandSensorTarget> = tr
        .targets
        .iter()
        .filter(|t| {
            !tr.confirmed_uuids.contains(&t.sensor_uuid)
                && !tr.failed_sensors.iter().any(|(u, _)| *u == t.sensor_uuid)
        })
        .collect();

    if tr.failed_sensors.is_empty() && missing.is_empty() {
        (
            CommandState::Completed,
            format!(
                "{} completed successfully — all {} sensor(s) confirmed.",
                operation_verb(tr.mode),
                tr.targets.len()
            ),
        )
    } else {
        let mut parts = Vec::new();
        if !missing.is_empty() {
            let names: Vec<String> = missing
                .iter()
                .map(|t| format!("{} ({})", t.sensor_name, t.sensor_uuid))
                .collect();
            let timeout_str = if timed_out { " before timeout" } else { "" };
            parts.push(format!(
                "No confirmation received{timeout_str} from: {}",
                names.join(", ")
            ));
        }
        if !tr.failed_sensors.is_empty() {
            let errs: Vec<String> = tr
                .failed_sensors
                .iter()
                .map(|(u, r)| format!("{} ({u}): {r}", lookup_target_name(*u, &tr.targets)))
                .collect();
            parts.push(format!("Sensor error(s): {}", errs.join("; ")));
        }
        let msg = format!(
            "{} completed with errors ({}/{} confirmed). {}.",
            operation_verb(tr.mode),
            tr.confirmed_uuids.len(),
            tr.targets.len(),
            parts.join(". ")
        );
        (CommandState::CompletedWithErrors, msg)
    }
}

pub async fn force_expire_arm_command(state: &AppState, req_id: Uuid) -> AppResult<bool> {
    let expired_tracker = {
        let mut guard = state.arm_tracker.lock().await;
        match guard.as_mut() {
            Some(tr) if tr.state == CommandState::Pending && tr.request_id == req_id => {
                let (final_state, summary) = build_final_outcome(tr, true);
                tr.state = final_state;
                tr.summary_message = Some(summary);
                Some(tr.clone())
            }
            _ => None,
        }
    };

    let Some(final_tr) = expired_tracker else {
        return Ok(false);
    };

    let sensor_db_ids: Vec<Uuid> = final_tr.targets.iter().map(|t| t.sensor_db_id).collect();
    finalize_db_action(
        state,
        &final_tr.initiated_by,
        final_tr.mode,
        &final_tr.zone_ids,
        &sensor_db_ids,
    )
    .await?;

    let summary = final_tr
        .summary_message
        .clone()
        .unwrap_or_else(|| format!("{} timed out waiting for sensor feedback.", operation_verb(final_tr.mode)));
    let msg_type = if final_tr.state == CommandState::Completed {
        MessageType::Info
    } else {
        MessageType::Fail
    };
    let _ = insert_message(&state.pool, msg_type, &summary).await;
    tracing::warn!(%summary, "Arm/disarm confirmation window expired");

    state.broadcast(RealtimeEvent::ArmStatusChanged {
        status: final_tr.to_status_response(Utc::now()),
    });
    broadcast_dashboard_snapshot(state).await;
    Ok(true)
}

async fn process_sensor_ack(state: &AppState, ack: &MqttSensorAck) -> AppResult<(MessageType, String)> {
    let transition = {
        let mut guard = state.arm_tracker.lock().await;
        match guard.as_mut() {
            Some(tr) if tr.state == CommandState::Pending && tr.request_id == ack.request_id => {
                let is_target = tr.targets.iter().any(|t| t.sensor_uuid == ack.sensor_id);
                if !is_target {
                    Err(format!(
                        "Ignored ACK from non-targeted sensor {}",
                        ack.sensor_id
                    ))
                } else {
                    if ack.ok {
                        if !tr.confirmed_uuids.contains(&ack.sensor_id) {
                            tr.confirmed_uuids.push(ack.sensor_id);
                        }
                        tr.failed_sensors.retain(|(u, _)| *u != ack.sensor_id);
                    } else {
                        tr.confirmed_uuids.retain(|u| *u != ack.sensor_id);
                        if !tr.failed_sensors.iter().any(|(u, _)| *u == ack.sensor_id) {
                            tr.failed_sensors.push((
                                ack.sensor_id,
                                ack.error
                                    .clone()
                                    .unwrap_or_else(|| "Sensor reported failure".to_string()),
                            ));
                        }
                    }

                    let responded = tr.confirmed_uuids.len() + tr.failed_sensors.len();
                    let all_responded = responded >= tr.targets.len();
                    if all_responded {
                        let (final_state, summary) = build_final_outcome(tr, false);
                        tr.state = final_state;
                        tr.summary_message = Some(summary);
                        Ok((Some(tr.clone()), tr.clone()))
                    } else {
                        Ok((None, tr.clone()))
                    }
                }
            }
            _ => Err(format!(
                "Ignored sensor ACK for inactive or mismatched requestId {}",
                ack.request_id
            )),
        }
    };

    match transition {
        Err(warn_msg) => {
            tracing::warn!(%warn_msg, "MQTT sensor ACK ignored");
            Ok((MessageType::Warn, warn_msg))
        }
        Ok((maybe_final, current_tr)) => {
            let label = lookup_target_name(ack.sensor_id, &current_tr.targets);
            let ack_log = if ack.ok {
                format!(
                    "Sensor '{label}' confirmed {} (requestId: {})",
                    operation_verb(current_tr.mode),
                    ack.request_id
                )
            } else {
                format!(
                    "Sensor '{label}' FAILED {}: {}",
                    operation_verb(current_tr.mode),
                    ack.error.as_deref().unwrap_or("unknown error")
                )
            };

            state.broadcast(RealtimeEvent::ArmStatusChanged {
                status: current_tr.to_status_response(Utc::now()),
            });

            if let Some(final_tr) = maybe_final {
                let sensor_db_ids: Vec<Uuid> =
                    final_tr.targets.iter().map(|t| t.sensor_db_id).collect();
                finalize_db_action(
                    state,
                    &final_tr.initiated_by,
                    final_tr.mode,
                    &final_tr.zone_ids,
                    &sensor_db_ids,
                )
                .await?;
                broadcast_dashboard_snapshot(state).await;
                let final_summary = final_tr.summary_message.unwrap_or(ack_log);
                let final_type = if final_tr.state == CommandState::Completed {
                    MessageType::Info
                } else {
                    MessageType::Fail
                };
                Ok((final_type, final_summary))
            } else {
                Ok((
                    if ack.ok {
                        MessageType::Info
                    } else {
                        MessageType::Fail
                    },
                    ack_log,
                ))
            }
        }
    }
}

// ---------------------------------------------------------------------------
// Siren Fire & Silence Helpers
// ---------------------------------------------------------------------------

async fn resolve_siren_targets(state: &AppState, snap: &ArmedSnapshot) -> AppResult<Vec<Sensor>> {
    let armed_sirens: Vec<Sensor> = snap
        .armed_sensors
        .iter()
        .filter(|s| s.sensor_type == SensorType::Siren && s.status != SensorStatus::Inactive)
        .cloned()
        .collect();
    if !armed_sirens.is_empty() {
        return Ok(armed_sirens);
    }

    let rows = sqlx::query(
        "SELECT id, sensor_id, name, sensor_type, location, status, arm_stay, arm_away, created_at
         FROM sensors WHERE sensor_type = 'SIREN' AND status != 'INACTIVE'",
    )
    .fetch_all(&state.pool)
    .await?;

    rows.iter().map(row_to_sensor).collect()
}

pub async fn publish_siren_silence_if_needed(state: &AppState) {
    let had_fired = has_active_fired_siren(&state.pool).await.unwrap_or(false);
    if !had_fired {
        return;
    }

    let rows = match sqlx::query(
        "SELECT id, sensor_id, name, sensor_type, location, status, arm_stay, arm_away, created_at
         FROM sensors WHERE sensor_type = 'SIREN' AND status != 'INACTIVE'",
    )
    .fetch_all(&state.pool)
    .await
    {
        Ok(r) => r,
        Err(e) => {
            tracing::error!(error = %e, "Failed to query sirens for silence");
            return;
        }
    };

    let active_sirens: Vec<Sensor> = rows
        .iter()
        .filter_map(|r| row_to_sensor(r).ok())
        .collect();
    if active_sirens.is_empty() {
        return;
    }

    let cmd = MqttSirenCommand {
        action: "silence",
        sirens: active_sirens.iter().map(|s| s.sensor_id).collect(),
        triggered_by: None,
        sensor_name: None,
        location: None,
        message: Some("System disarmed — silence siren".to_string()),
        timestamp: Utc::now().timestamp(),
    };
    let payload = serde_json::to_string(&cmd).unwrap_or_default();
    match state.mqtt_publisher.publish("info", payload).await {
        Ok(()) => {
            tracing::info!(
                count = active_sirens.len(),
                "Published Siren silence command"
            );
            state.broadcast(RealtimeEvent::SirenStateChanged {
                active: false,
                triggered_by: None,
                message: Some("System disarmed — silence siren".to_string()),
            });
        }
        Err(err) => {
            tracing::error!(%err, "Failed to publish Siren silence command");
        }
    }
}

// ---------------------------------------------------------------------------
// Inbound Message Handling (alert / warn / fail / info)
// ---------------------------------------------------------------------------

pub async fn handle_mqtt_message(
    state: &AppState,
    topic: &str,
    payload: &str,
) -> AppResult<(Message, bool)> {
    let (stored_type, content, alert_triggered) = match topic {
        "alert" | "warn" | "fail" => handle_sensor_topic_event(state, topic, payload).await?,
        "info" => {
            let (mt, txt) = handle_info_topic_message(state, payload).await?;
            (mt, txt, false)
        }
        _ => (MessageType::from_topic(topic), payload.to_string(), false),
    };

    let saved = insert_message(&state.pool, stored_type, &content).await?;
    Ok((saved, alert_triggered))
}

async fn handle_info_topic_message(
    state: &AppState,
    payload: &str,
) -> AppResult<(MessageType, String)> {
    if let Some(action) = payload_action_lower(payload) {
        match action.as_str() {
            "discover" => {
                return Ok((
                    MessageType::Info,
                    format!("MQTT sensor auto-configuration discovery broadcast: {payload}"),
                ));
            }
            "arm" | "disarm" => {
                return Ok((
                    MessageType::Info,
                    format!("MQTT arm/disarm command broadcast: {payload}"),
                ));
            }
            "fire" | "silence" => {
                return Ok((
                    MessageType::Info,
                    format!("MQTT siren command broadcast: {payload}"),
                ));
            }
            _ => {}
        }
    }

    if let Some(ack) = parse_sensor_ack(payload) {
        return process_sensor_ack(state, &ack).await;
    }

    if let Some(reg) = parse_sensor_registration(payload) {
        if is_valid_discovery_request(state, reg.request_id).await {
            let (sensor, created) = upsert_auto_registered_sensor(state, &reg).await?;
            let verb = if created {
                "Auto-registered sensor"
            } else {
                "Updated auto-configured sensor"
            };
            let summary = format!(
                "{verb} '{}' ({} @ {}, ID: {}, requestId: {})",
                sensor.name,
                sensor.sensor_type.as_str(),
                sensor.location,
                sensor.sensor_id,
                reg.request_id
            );
            tracing::info!(%summary, "MQTT auto-configuration");
            state.broadcast(RealtimeEvent::SensorUpserted {
                sensor: SensorDto::from_sensor(&sensor, vec![]),
                created,
            });
            return Ok((MessageType::Info, summary));
        } else {
            let warn_msg = format!(
                "Ignored sensor registration for '{}' (ID: {}): requestId '{}' does not match active discovery session.",
                reg.name, reg.sensor_id, reg.request_id
            );
            tracing::warn!(%warn_msg, "MQTT registration rejected");
            return Ok((MessageType::Warn, warn_msg));
        }
    }

    if payload_action_lower(payload).as_deref() == Some("register") {
        let warn_msg = format!(
            "Ignored invalid sensor registration payload on 'info' (missing or invalid requestId/id/type/location): {payload}"
        );
        return Ok((MessageType::Warn, warn_msg));
    }

    Ok((MessageType::Info, payload.to_string()))
}

async fn handle_sensor_topic_event(
    state: &AppState,
    topic: &str,
    payload: &str,
) -> AppResult<(MessageType, String, bool)> {
    let parsed = parse_sensor_event(payload);
    let hw_uuid = parsed.as_ref().map(|e| e.sensor_id);

    let sensor = if let Some(u) = hw_uuid {
        sqlx::query(
            "SELECT id, sensor_id, name, sensor_type, location, status, arm_stay, arm_away, created_at
             FROM sensors WHERE sensor_id = ?",
        )
        .bind(u.to_string())
        .fetch_optional(&state.pool)
        .await?
        .as_ref()
        .map(row_to_sensor)
        .transpose()?
    } else {
        None
    };

    let s_name = match &sensor {
        Some(s) => s.display_name().to_string(),
        None => hw_uuid
            .map(|u| format!("Sensor {}", &u.to_string()[..8]))
            .unwrap_or_else(|| "Unknown Sensor".to_string()),
    };
    let s_loc = sensor
        .as_ref()
        .map(|s| s.location.clone())
        .unwrap_or_default();
    let event_body = match parsed.and_then(|p| p.message) {
        Some(m) => m,
        None => {
            let stripped = payload.trim();
            if stripped.is_empty() || stripped.starts_with('{') {
                default_event_body(topic, &s_name)
            } else {
                stripped.to_string()
            }
        }
    };

    match topic {
        "alert" => {
            let snap = fetch_current_armed_snapshot(&state.pool).await?;
            let is_smoke = sensor
                .as_ref()
                .is_some_and(|s| s.sensor_type == SensorType::Smoke);
            let is_monitored = match &sensor {
                None => true,
                Some(s) => {
                    is_smoke
                        || snap.armed_sensors.is_empty()
                        || snap.armed_sensors.iter().any(|as_| as_.id == s.id)
                }
            };
            let should_trigger_alarm = is_smoke || (snap.is_armed && is_monitored);

            if should_trigger_alarm {
                if let Some(s) = &sensor {
                    sqlx::query("UPDATE sensors SET status = 'TRIGGERED' WHERE id = ?")
                        .bind(s.id.to_string())
                        .execute(&state.pool)
                        .await?;
                }
                let sirens = resolve_siren_targets(state, &snap).await?;
                let (siren_note, did_fire_siren) = if sirens.is_empty() {
                    (" (no active SIREN sensor configured)".to_string(), false)
                } else {
                    let cmd = MqttSirenCommand {
                        action: "fire",
                        sirens: sirens.iter().map(|s| s.sensor_id).collect(),
                        triggered_by: hw_uuid,
                        sensor_name: if s_name.is_empty() {
                            None
                        } else {
                            Some(s_name.clone())
                        },
                        location: if s_loc.is_empty() {
                            None
                        } else {
                            Some(s_loc.clone())
                        },
                        message: Some(event_body.clone()),
                        timestamp: Utc::now().timestamp(),
                    };
                    let cmd_json = serde_json::to_string(&cmd).unwrap_or_default();
                    match state.mqtt_publisher.publish("info", cmd_json).await {
                        Ok(()) => {
                            state.broadcast(RealtimeEvent::SirenStateChanged {
                                active: true,
                                triggered_by: hw_uuid,
                                message: Some(event_body.clone()),
                            });
                            (format!(" — Siren fired ({})", sirens.len()), true)
                        }
                        Err(err) => (format!(" — Siren MQTT publish failed: {err}"), false),
                    }
                };

                let ev = insert_sensor_event(
                    state,
                    sensor.as_ref().map(|s| s.id),
                    hw_uuid,
                    &s_name,
                    &s_loc,
                    SensorEventTopic::Alert,
                    SensorEventSeverity::Critical,
                    &event_body,
                    did_fire_siren,
                )
                .await?;
                state.broadcast(RealtimeEvent::SensorEventCreated {
                    event: SensorEventDto::from(&ev),
                });
                broadcast_dashboard_snapshot(state).await;

                let summary = format!(
                    "{}{}",
                    format_sensor_audit("ALARM FIRED", &s_name, &s_loc, hw_uuid, &event_body),
                    siren_note
                );
                Ok((MessageType::Alert, summary, true))
            } else {
                let ev = insert_sensor_event(
                    state,
                    sensor.as_ref().map(|s| s.id),
                    hw_uuid,
                    &s_name,
                    &s_loc,
                    SensorEventTopic::Alert,
                    SensorEventSeverity::Warning,
                    &event_body,
                    false,
                )
                .await?;
                state.broadcast(RealtimeEvent::SensorEventCreated {
                    event: SensorEventDto::from(&ev),
                });
                broadcast_dashboard_snapshot(state).await;

                let tag = if snap.is_armed {
                    "SENSOR FIRED (UNMONITORED)"
                } else {
                    "SENSOR FIRED (DISARMED)"
                };
                let summary = format_sensor_audit(tag, &s_name, &s_loc, hw_uuid, &event_body);
                Ok((MessageType::Alert, summary, false))
            }
        }
        "warn" => {
            let ev = insert_sensor_event(
                state,
                sensor.as_ref().map(|s| s.id),
                hw_uuid,
                &s_name,
                &s_loc,
                SensorEventTopic::Warn,
                SensorEventSeverity::Warning,
                &event_body,
                false,
            )
            .await?;
            state.broadcast(RealtimeEvent::SensorEventCreated {
                event: SensorEventDto::from(&ev),
            });
            broadcast_dashboard_snapshot(state).await;
            let summary = format_sensor_audit("WARN", &s_name, &s_loc, hw_uuid, &event_body);
            Ok((MessageType::Warn, summary, false))
        }
        "fail" => {
            if let Some(s) = &sensor {
                sqlx::query("UPDATE sensors SET status = 'MALFUNCTIONING' WHERE id = ?")
                    .bind(s.id.to_string())
                    .execute(&state.pool)
                    .await?;
            }
            let ev = insert_sensor_event(
                state,
                sensor.as_ref().map(|s| s.id),
                hw_uuid,
                &s_name,
                &s_loc,
                SensorEventTopic::Fail,
                SensorEventSeverity::Critical,
                &event_body,
                false,
            )
            .await?;
            state.broadcast(RealtimeEvent::SensorEventCreated {
                event: SensorEventDto::from(&ev),
            });
            broadcast_dashboard_snapshot(state).await;
            let summary = format_sensor_audit("FAIL", &s_name, &s_loc, hw_uuid, &event_body);
            Ok((MessageType::Fail, summary, false))
        }
        _ => Ok((MessageType::from_topic(topic), payload.to_string(), false)),
    }
}

#[allow(clippy::too_many_arguments)]
async fn insert_sensor_event(
    state: &AppState,
    sensor_id: Option<Uuid>,
    hardware_sensor_id: Option<Uuid>,
    sensor_name: &str,
    sensor_location: &str,
    event_topic: SensorEventTopic,
    severity: SensorEventSeverity,
    content: &str,
    siren_fired: bool,
) -> AppResult<SensorEvent> {
    let id = Uuid::new_v4();
    let now = Utc::now();
    sqlx::query(
        "INSERT INTO sensor_events
            (id, sensor_id, hardware_sensor_id, sensor_name, sensor_location,
             event_topic, severity, content, siren_fired, acknowledged, acknowledged_at, created_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 0, NULL, ?)",
    )
    .bind(id.to_string())
    .bind(sensor_id.map(|u| u.to_string()))
    .bind(hardware_sensor_id.map(|u| u.to_string()))
    .bind(sensor_name)
    .bind(sensor_location)
    .bind(event_topic.as_str())
    .bind(severity.as_str())
    .bind(content)
    .bind(i64::from(siren_fired))
    .bind(format_ts(now))
    .execute(&state.pool)
    .await?;

    Ok(SensorEvent {
        id,
        sensor_id,
        hardware_sensor_id,
        sensor_name: sensor_name.to_string(),
        sensor_location: sensor_location.to_string(),
        event_topic,
        severity,
        content: content.to_string(),
        siren_fired,
        acknowledged: false,
        acknowledged_at: None,
        created_at: now,
    })
}

fn default_event_body(topic: &str, sensor_name: &str) -> String {
    match topic {
        "alert" => format!("{sensor_name} triggered"),
        "warn" => format!("{sensor_name} reported a warning"),
        "fail" => format!("{sensor_name} reported a failure"),
        _ => sensor_name.to_string(),
    }
}

fn format_sensor_audit(
    label: &str,
    s_name: &str,
    s_loc: &str,
    hw_uuid: Option<Uuid>,
    msg: &str,
) -> String {
    let loc_part = if s_loc.is_empty() || s_loc == s_name {
        String::new()
    } else {
        format!(" @ {s_loc}")
    };
    let id_part = hw_uuid
        .map(|u| format!(" [{u}]"))
        .unwrap_or_default();
    format!("{label} · {s_name}{loc_part}{id_part}: {msg}")
}

// ---------------------------------------------------------------------------
// Supervised Mosquitto Background Task
// ---------------------------------------------------------------------------

fn build_mqtt_options(broker_uri: &str) -> Result<MqttOptions, String> {
    let url = Url::parse(broker_uri).map_err(|e| format!("Invalid MQTT_BROKER_URI: {e}"))?;
    let host = url
        .host_str()
        .ok_or_else(|| "MQTT_BROKER_URI is missing host".to_string())?;
    let port = url.port().unwrap_or(1883);
    let client_id = format!("wanaka-security-{}", &Uuid::new_v4().to_string()[..8]);

    let mut opts = MqttOptions::new(client_id, host, port);
    opts.set_keep_alive(Duration::from_secs(30));
    opts.set_clean_session(true);
    opts.set_max_packet_size(64 * 1024, 64 * 1024);

    if !url.username().is_empty() {
        let pass = url.password().unwrap_or("");
        opts.set_credentials(url.username(), pass);
    }

    Ok(opts)
}

pub fn spawn_mqtt_worker(state: AppState) -> tokio::task::JoinHandle<()> {
    tokio::spawn(async move {
        if !state.config.mqtt_enabled {
            tracing::info!("MQTT subscriber disabled via WANAKA_MQTT_ENABLED=false");
            return;
        }

        let mut backoff_secs: u64 = 1;
        loop {
            let opts = match build_mqtt_options(&state.config.mqtt_broker_uri) {
                Ok(o) => o,
                Err(err) => {
                    tracing::error!(%err, "MQTT subscriber disabled due to invalid URI");
                    return;
                }
            };

            tracing::info!(uri = %state.config.mqtt_broker_uri, "Connecting to Mosquitto MQTT broker");
            let (client, mut eventloop) = AsyncClient::new(opts, 64);
            state.mqtt_publisher.set_live_client(Some(client.clone())).await;

            loop {
                match eventloop.poll().await {
                    Ok(Event::Incoming(Incoming::ConnAck(_))) => {
                        backoff_secs = 1;
                        state.set_mqtt_connected(true);
                        tracing::info!("Connected to Mosquitto broker; subscribing to ESP32-C6 topics");
                        for topic in ["alert", "fail", "info", "warn"] {
                            if let Err(err) = client.subscribe(topic, QoS::AtLeastOnce).await {
                                tracing::error!(%topic, error = %err, "Failed to subscribe to MQTT topic");
                            }
                        }
                    }
                    Ok(Event::Incoming(Incoming::Publish(publish))) => {
                        let topic = publish.topic.clone();
                        let payload = String::from_utf8_lossy(&publish.payload).to_string();
                        let st = state.clone();
                        tokio::spawn(async move {
                            match handle_mqtt_message(&st, &topic, &payload).await {
                                Ok((msg, triggered)) => {
                                    tracing::debug!(
                                        id = %msg.id,
                                        %topic,
                                        alert_triggered = triggered,
                                        "Processed incoming MQTT message"
                                    );
                                }
                                Err(err) => {
                                    tracing::error!(%topic, error = %err, "Failed to process MQTT message");
                                }
                            }
                        });
                    }
                    Ok(_) => {}
                    Err(err) => {
                        state.set_mqtt_connected(false);
                        tracing::warn!(
                            error = %err,
                            retry_in_secs = backoff_secs,
                            "Mosquitto connection error; reconnecting"
                        );
                        break;
                    }
                }
            }

            state.mqtt_publisher.set_live_client(None).await;
            tokio::time::sleep(Duration::from_secs(backoff_secs)).await;
            backoff_secs = (backoff_secs * 2).min(30);
        }
    })
}
