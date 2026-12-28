use std::sync::{
    Arc,
    atomic::{AtomicBool, Ordering},
};

use chrono::{DateTime, Utc};
use rumqttc::{AsyncClient, QoS};
use sqlx::SqlitePool;
use tokio::sync::{Mutex, RwLock, broadcast};
use uuid::Uuid;

use crate::{
    config::Config,
    models::{ActivityContent, ArmSensorTargetDto, ArmStatusResponse, RealtimeEvent, Tenant},
};

#[derive(Clone, Debug)]
pub struct DiscoverySession {
    pub request_id: Uuid,
    pub expires_at: DateTime<Utc>,
}

#[derive(Clone, Debug)]
pub struct CommandSensorTarget {
    pub sensor_db_id: Uuid,
    pub sensor_uuid: Uuid,
    pub sensor_name: String,
    pub sensor_location: String,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CommandState {
    Pending,
    Completed,
    CompletedWithErrors,
}

impl CommandState {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Pending => "PENDING",
            Self::Completed => "COMPLETED",
            Self::CompletedWithErrors => "COMPLETED_WITH_ERRORS",
        }
    }
}

#[derive(Clone, Debug)]
pub struct ArmCommandTracker {
    pub request_id: Uuid,
    pub mode: ActivityContent,
    pub initiated_by: Tenant,
    pub zone_ids: Vec<Uuid>,
    pub targets: Vec<CommandSensorTarget>,
    pub confirmed_uuids: Vec<Uuid>,
    pub failed_sensors: Vec<(Uuid, String)>,
    pub started_at: DateTime<Utc>,
    pub expires_at: DateTime<Utc>,
    pub state: CommandState,
    pub summary_message: Option<String>,
}

impl ArmCommandTracker {
    pub fn to_status_response(&self, now: DateTime<Utc>) -> ArmStatusResponse {
        let remaining = (self.expires_at - now).num_seconds().max(0);
        let targets = self
            .targets
            .iter()
            .map(|t| {
                if self.confirmed_uuids.contains(&t.sensor_uuid) {
                    ArmSensorTargetDto {
                        id: t.sensor_db_id,
                        sensor_id: t.sensor_uuid,
                        name: t.sensor_name.clone(),
                        location: t.sensor_location.clone(),
                        status: "CONFIRMED".to_string(),
                        error: None,
                    }
                } else if let Some((_, err)) =
                    self.failed_sensors.iter().find(|(u, _)| *u == t.sensor_uuid)
                {
                    ArmSensorTargetDto {
                        id: t.sensor_db_id,
                        sensor_id: t.sensor_uuid,
                        name: t.sensor_name.clone(),
                        location: t.sensor_location.clone(),
                        status: "FAILED".to_string(),
                        error: Some(err.clone()),
                    }
                } else {
                    ArmSensorTargetDto {
                        id: t.sensor_db_id,
                        sensor_id: t.sensor_uuid,
                        name: t.sensor_name.clone(),
                        location: t.sensor_location.clone(),
                        status: "PENDING".to_string(),
                        error: None,
                    }
                }
            })
            .collect();

        ArmStatusResponse {
            state: self.state.as_str().to_string(),
            mode: Some(self.mode),
            request_id: Some(self.request_id),
            confirmed_count: Some(self.confirmed_uuids.len()),
            failed_count: Some(self.failed_sensors.len()),
            total_count: Some(self.targets.len()),
            remaining_seconds: Some(remaining),
            confirmed_uuids: Some(self.confirmed_uuids.clone()),
            failed_uuids: Some(self.failed_sensors.iter().map(|(u, _)| *u).collect()),
            targets: Some(targets),
            summary_message: self.summary_message.clone(),
        }
    }
}

pub type MqttMockLog = Arc<Mutex<Vec<(String, String)>>>;

/// Abstracts MQTT publishing so tests can inspect outbound MQTT messages without a broker.
#[derive(Clone)]
pub enum MqttPublisher {
    Live(Arc<RwLock<Option<AsyncClient>>>),
    Mock(MqttMockLog),
}

impl MqttPublisher {
    pub fn live() -> Self {
        Self::Live(Arc::new(RwLock::new(None)))
    }

    pub fn mock() -> (Self, MqttMockLog) {
        let log = Arc::new(Mutex::new(Vec::new()));
        (Self::Mock(log.clone()), log)
    }

    pub async fn set_live_client(&self, client: Option<AsyncClient>) {
        if let Self::Live(slot) = self {
            *slot.write().await = client;
        }
    }

    pub async fn publish(&self, topic: &str, payload: String) -> Result<(), String> {
        match self {
            Self::Live(slot) => {
                let guard = slot.read().await;
                let client = guard
                    .as_ref()
                    .ok_or_else(|| "MQTT broker is not connected".to_string())?;
                client
                    .publish(topic, QoS::AtLeastOnce, false, payload.into_bytes())
                    .await
                    .map_err(|e| format!("MQTT publish failed: {e}"))
            }
            Self::Mock(log) => {
                log.lock().await.push((topic.to_string(), payload));
                Ok(())
            }
        }
    }
}

#[derive(Clone)]
pub struct AppState {
    pub pool: SqlitePool,
    pub config: Arc<Config>,
    pub mqtt_publisher: MqttPublisher,
    pub mqtt_connected: Arc<AtomicBool>,
    pub discovery_session: Arc<RwLock<Option<DiscoverySession>>>,
    pub arm_tracker: Arc<Mutex<Option<ArmCommandTracker>>>,
    pub events_tx: broadcast::Sender<RealtimeEvent>,
}

impl AppState {
    pub fn new(pool: SqlitePool, config: Config, mqtt_publisher: MqttPublisher) -> Self {
        let (events_tx, _) = broadcast::channel(256);
        Self {
            pool,
            config: Arc::new(config),
            mqtt_publisher,
            mqtt_connected: Arc::new(AtomicBool::new(false)),
            discovery_session: Arc::new(RwLock::new(None)),
            arm_tracker: Arc::new(Mutex::new(None)),
            events_tx,
        }
    }

    pub fn is_mqtt_connected(&self) -> bool {
        self.mqtt_connected.load(Ordering::Relaxed)
    }

    pub fn set_mqtt_connected(&self, connected: bool) {
        let prev = self.mqtt_connected.swap(connected, Ordering::Relaxed);
        if prev != connected {
            self.broadcast(RealtimeEvent::MqttStatusChanged { connected });
        }
    }

    pub fn broadcast(&self, event: RealtimeEvent) {
        let _ = self.events_tx.send(event);
    }
}
