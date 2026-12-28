use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

// ---------------------------------------------------------------------------
// Domain Enums
// ---------------------------------------------------------------------------

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "UPPERCASE")]
pub enum TenantRole {
    Admin,
    Operator,
    Viewer,
}

impl TenantRole {
    pub fn as_db_str(self) -> &'static str {
        match self {
            Self::Admin => "ADMIN",
            Self::Operator => "OPERATOR",
            Self::Viewer => "VIEWER",
        }
    }

    pub fn parse(raw: &str) -> Option<Self> {
        match raw.trim().to_uppercase().as_str() {
            "ADMIN" | "ROLE_ADMIN" => Some(Self::Admin),
            "OPERATOR" | "ROLE_OPERATOR" => Some(Self::Operator),
            "VIEWER" | "ROLE_VIEWER" => Some(Self::Viewer),
            _ => None,
        }
    }

    pub fn can_operate(self) -> bool {
        matches!(self, Self::Admin | Self::Operator)
    }

    pub fn is_admin(self) -> bool {
        matches!(self, Self::Admin)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "UPPERCASE")]
pub enum ActivityContent {
    Armed,
    Stay,
    Away,
    Custom,
    Disarmed,
}

impl ActivityContent {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Armed => "ARMED",
            Self::Stay => "STAY",
            Self::Away => "AWAY",
            Self::Custom => "CUSTOM",
            Self::Disarmed => "DISARMED",
        }
    }

    pub fn parse(raw: &str) -> Option<Self> {
        match raw.trim().to_uppercase().as_str() {
            "ARMED" => Some(Self::Armed),
            "STAY" => Some(Self::Stay),
            "AWAY" => Some(Self::Away),
            "CUSTOM" => Some(Self::Custom),
            "DISARMED" => Some(Self::Disarmed),
            _ => None,
        }
    }

    pub fn is_armed(self) -> bool {
        !matches!(self, Self::Disarmed)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MessageType {
    Info,
    Fail,
    Warn,
    Alert,
}

impl MessageType {
    pub fn as_db_str(self) -> &'static str {
        match self {
            Self::Info => "INFO",
            Self::Fail => "FAIL",
            Self::Warn => "WARN",
            Self::Alert => "ALERT",
        }
    }

    /// Preserves legacy JSON wire format ("ERROR" for Fail).
    pub fn as_api_str(self) -> &'static str {
        match self {
            Self::Info => "INFO",
            Self::Fail => "ERROR",
            Self::Warn => "WARN",
            Self::Alert => "ALERT",
        }
    }

    pub fn parse(raw: &str) -> Option<Self> {
        match raw.trim().to_uppercase().as_str() {
            "INFO" => Some(Self::Info),
            "ERROR" | "FAIL" => Some(Self::Fail),
            "WARN" | "WARNING" => Some(Self::Warn),
            "ALERT" => Some(Self::Alert),
            _ => None,
        }
    }

    pub fn from_topic(topic: &str) -> Self {
        match topic {
            "alert" => Self::Alert,
            "fail" => Self::Fail,
            "warn" => Self::Warn,
            _ => Self::Info,
        }
    }
}

impl Serialize for MessageType {
    fn serialize<S: serde::Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.serialize_str(self.as_api_str())
    }
}

impl<'de> Deserialize<'de> for MessageType {
    fn deserialize<D: serde::Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let s = String::deserialize(deserializer)?;
        Self::parse(&s)
            .ok_or_else(|| serde::de::Error::custom(format!("Unknown MessageType: {s}")))
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "UPPERCASE")]
pub enum ZoneState {
    Enabled,
    Disabled,
}

impl ZoneState {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Enabled => "ENABLED",
            Self::Disabled => "DISABLED",
        }
    }

    pub fn parse(raw: &str) -> Option<Self> {
        match raw.trim().to_uppercase().as_str() {
            "ENABLED" => Some(Self::Enabled),
            "DISABLED" => Some(Self::Disabled),
            _ => None,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "UPPERCASE")]
pub enum SensorType {
    Door,
    Window,
    Motion,
    Smoke,
    Siren,
}

impl SensorType {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Door => "DOOR",
            Self::Window => "WINDOW",
            Self::Motion => "MOTION",
            Self::Smoke => "SMOKE",
            Self::Siren => "SIREN",
        }
    }

    pub fn parse(raw: &str) -> Option<Self> {
        match raw.trim().to_uppercase().as_str() {
            "DOOR" => Some(Self::Door),
            "WINDOW" => Some(Self::Window),
            "MOTION" => Some(Self::Motion),
            "SMOKE" => Some(Self::Smoke),
            "SIREN" => Some(Self::Siren),
            _ => None,
        }
    }

    /// Sensible defaults when registering a new sensor:
    /// Perimeter (Door, Window), Smoke, and Siren default to STAY+AWAY;
    /// Interior Motion sensors default to AWAY only.
    pub fn default_arm_stay(self) -> bool {
        !matches!(self, Self::Motion)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "UPPERCASE")]
pub enum SensorStatus {
    Active,
    Inactive,
    Triggered,
    Malfunctioning,
}

impl SensorStatus {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Active => "ACTIVE",
            Self::Inactive => "INACTIVE",
            Self::Triggered => "TRIGGERED",
            Self::Malfunctioning => "MALFUNCTIONING",
        }
    }

    pub fn parse(raw: &str) -> Option<Self> {
        match raw.trim().to_uppercase().as_str() {
            "ACTIVE" => Some(Self::Active),
            "INACTIVE" => Some(Self::Inactive),
            "TRIGGERED" => Some(Self::Triggered),
            "MALFUNCTIONING" => Some(Self::Malfunctioning),
            _ => None,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "UPPERCASE")]
pub enum SensorEventTopic {
    Alert,
    Warn,
    Fail,
}

impl SensorEventTopic {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Alert => "ALERT",
            Self::Warn => "WARN",
            Self::Fail => "FAIL",
        }
    }

    pub fn parse(raw: &str) -> Option<Self> {
        match raw.trim().to_uppercase().as_str() {
            "ALERT" => Some(Self::Alert),
            "WARN" => Some(Self::Warn),
            "FAIL" => Some(Self::Fail),
            _ => None,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "UPPERCASE")]
pub enum SensorEventSeverity {
    Critical,
    Warning,
}

impl SensorEventSeverity {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Critical => "CRITICAL",
            Self::Warning => "WARNING",
        }
    }

    pub fn parse(raw: &str) -> Option<Self> {
        match raw.trim().to_uppercase().as_str() {
            "CRITICAL" => Some(Self::Critical),
            "WARNING" => Some(Self::Warning),
            _ => None,
        }
    }
}

// ---------------------------------------------------------------------------
// Core Entities (DB Models)
// ---------------------------------------------------------------------------

#[derive(Clone, Debug)]
pub struct Tenant {
    pub id: Uuid,
    pub username: String,
    pub password_hash: String,
    pub role: TenantRole,
    pub status: String,
    pub created_at: DateTime<Utc>,
}

#[derive(Clone, Debug)]
pub struct Profile {
    pub id: Uuid,
    pub tenant_id: Uuid,
    pub cell_phone: String,
    pub email: String,
    pub first_name: String,
    pub last_name: String,
    pub phone: String,
    pub gender: String,
    pub address: String,
    pub city: String,
}

#[derive(Clone, Debug)]
pub struct Activity {
    pub id: Uuid,
    pub content: ActivityContent,
    pub tenant_id: Option<Uuid>,
    pub created_at: DateTime<Utc>,
}

#[derive(Clone, Debug)]
pub struct Message {
    pub id: Uuid,
    pub content: String,
    pub message_type: MessageType,
    pub created_at: DateTime<Utc>,
}

#[derive(Clone, Debug)]
pub struct Zone {
    pub id: Uuid,
    pub name: String,
    pub state: ZoneState,
    pub arm_stay: bool,
    pub arm_away: bool,
    pub created_at: DateTime<Utc>,
}

#[derive(Clone, Debug)]
pub struct Sensor {
    pub id: Uuid,
    pub sensor_id: Uuid,
    pub name: String,
    pub sensor_type: SensorType,
    pub location: String,
    pub status: SensorStatus,
    pub arm_stay: bool,
    pub arm_away: bool,
    pub created_at: DateTime<Utc>,
}

impl Sensor {
    pub fn display_name(&self) -> &str {
        if self.name.trim().is_empty() {
            &self.location
        } else {
            &self.name
        }
    }
}

#[derive(Clone, Debug)]
pub struct ZoneSensor {
    pub id: Uuid,
    pub zone_id: Uuid,
    pub sensor_id: Uuid,
}

#[derive(Clone, Debug)]
pub struct SensorEvent {
    pub id: Uuid,
    pub sensor_id: Option<Uuid>,
    pub hardware_sensor_id: Option<Uuid>,
    pub sensor_name: String,
    pub sensor_location: String,
    pub event_topic: SensorEventTopic,
    pub severity: SensorEventSeverity,
    pub content: String,
    pub siren_fired: bool,
    pub acknowledged: bool,
    pub acknowledged_at: Option<DateTime<Utc>>,
    pub created_at: DateTime<Utc>,
}

// ---------------------------------------------------------------------------
// API DTOs (preserving legacy /api/wanaka/* field names + native app fields)
// ---------------------------------------------------------------------------

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct UserSummaryDto {
    pub id: Uuid,
    pub username: String,
    pub role: TenantRole,
    pub status: String,
    #[serde(rename = "createdAt")]
    pub created_at: DateTime<Utc>,
}

impl From<&Tenant> for UserSummaryDto {
    fn from(t: &Tenant) -> Self {
        Self {
            id: t.id,
            username: t.username.clone(),
            role: t.role,
            status: t.status.clone(),
            created_at: t.created_at,
        }
    }
}

#[derive(Clone, Debug, Serialize)]
pub struct TokenResponse {
    pub accesstoken: String,
    pub tokentype: String,
    pub refreshtoken: String,
    pub user: UserSummaryDto,
}

#[derive(Clone, Debug, Deserialize)]
pub struct TenantCreateRequest {
    pub user: String,
    pub password: String,
}

#[derive(Clone, Debug, Deserialize)]
pub struct JsonLoginRequest {
    #[serde(alias = "user")]
    pub username: String,
    pub password: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ProfileDto {
    pub cellphone: String,
    pub email: String,
    pub firstname: String,
    pub lastname: String,
    #[serde(default)]
    pub phone: String,
    #[serde(default)]
    pub gender: String,
    #[serde(default)]
    pub address: String,
    #[serde(default)]
    pub city: String,
    #[serde(default, alias = "profileId")]
    pub profileid: Option<Uuid>,
}

impl From<&Profile> for ProfileDto {
    fn from(p: &Profile) -> Self {
        Self {
            cellphone: p.cell_phone.clone(),
            email: p.email.clone(),
            firstname: p.first_name.clone(),
            lastname: p.last_name.clone(),
            phone: p.phone.clone(),
            gender: p.gender.clone(),
            address: p.address.clone(),
            city: p.city.clone(),
            profileid: Some(p.tenant_id),
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ActivityDto {
    #[serde(rename = "activityId")]
    pub activity_id: Option<Uuid>,
    #[serde(rename = "activityContent")]
    pub activity_content: ActivityContent,
    #[serde(rename = "activityDate")]
    pub activity_date: Option<i64>,
}

impl From<&Activity> for ActivityDto {
    fn from(a: &Activity) -> Self {
        Self {
            activity_id: Some(a.id),
            activity_content: a.content,
            activity_date: Some(a.created_at.timestamp()),
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct MessageDto {
    #[serde(rename = "messageId")]
    pub message_id: Option<Uuid>,
    #[serde(rename = "messageContent")]
    pub message_content: String,
    #[serde(rename = "messageDate")]
    pub message_date: Option<i64>,
    #[serde(rename = "messageType")]
    pub message_type: MessageType,
    #[serde(rename = "createdAt", skip_serializing_if = "Option::is_none")]
    pub created_at: Option<DateTime<Utc>>,
}

impl From<&Message> for MessageDto {
    fn from(m: &Message) -> Self {
        Self {
            message_id: Some(m.id),
            message_content: m.content.clone(),
            message_date: Some(m.created_at.timestamp()),
            message_type: m.message_type,
            created_at: Some(m.created_at),
        }
    }
}

#[derive(Clone, Debug, Serialize)]
pub struct ZoneDto {
    pub id: Uuid,
    pub name: String,
    pub state: ZoneState,
    #[serde(rename = "armStay")]
    pub arm_stay: bool,
    #[serde(rename = "armAway")]
    pub arm_away: bool,
    #[serde(rename = "sensorIds")]
    pub sensor_ids: Vec<Uuid>,
    #[serde(rename = "createdAt")]
    pub created_at: DateTime<Utc>,
}

impl ZoneDto {
    pub fn from_zone(z: &Zone, sensor_ids: Vec<Uuid>) -> Self {
        Self {
            id: z.id,
            name: z.name.clone(),
            state: z.state,
            arm_stay: z.arm_stay,
            arm_away: z.arm_away,
            sensor_ids,
            created_at: z.created_at,
        }
    }
}

#[derive(Clone, Debug, Serialize)]
pub struct SensorDto {
    pub id: Uuid,
    #[serde(rename = "sensorId")]
    pub sensor_id: Uuid,
    pub name: Option<String>,
    #[serde(rename = "type")]
    pub sensor_type: SensorType,
    pub location: String,
    pub status: SensorStatus,
    #[serde(rename = "armStay")]
    pub arm_stay: bool,
    #[serde(rename = "armAway")]
    pub arm_away: bool,
    #[serde(rename = "zoneIds")]
    pub zone_ids: Vec<Uuid>,
    #[serde(rename = "createdAt")]
    pub created_at: DateTime<Utc>,
}

impl SensorDto {
    pub fn from_sensor(s: &Sensor, zone_ids: Vec<Uuid>) -> Self {
        Self {
            id: s.id,
            sensor_id: s.sensor_id,
            name: if s.name.is_empty() {
                None
            } else {
                Some(s.name.clone())
            },
            sensor_type: s.sensor_type,
            location: s.location.clone(),
            status: s.status,
            arm_stay: s.arm_stay,
            arm_away: s.arm_away,
            zone_ids,
            created_at: s.created_at,
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct RelationDto {
    pub zone: Uuid,
    pub sensor: Uuid,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct SensorEventDto {
    pub id: Uuid,
    #[serde(rename = "sensorId")]
    pub sensor_id: Option<Uuid>,
    #[serde(rename = "hardwareSensorId")]
    pub hardware_sensor_id: Option<Uuid>,
    #[serde(rename = "sensorName")]
    pub sensor_name: String,
    #[serde(rename = "sensorLocation")]
    pub sensor_location: String,
    #[serde(rename = "eventTopic")]
    pub event_topic: SensorEventTopic,
    pub severity: SensorEventSeverity,
    pub content: String,
    #[serde(rename = "sirenFired")]
    pub siren_fired: bool,
    pub acknowledged: bool,
    #[serde(rename = "acknowledgedAt")]
    pub acknowledged_at: Option<DateTime<Utc>>,
    #[serde(rename = "createdAt")]
    pub created_at: DateTime<Utc>,
}

impl From<&SensorEvent> for SensorEventDto {
    fn from(e: &SensorEvent) -> Self {
        Self {
            id: e.id,
            sensor_id: e.sensor_id,
            hardware_sensor_id: e.hardware_sensor_id,
            sensor_name: e.sensor_name.clone(),
            sensor_location: e.sensor_location.clone(),
            event_topic: e.event_topic,
            severity: e.severity,
            content: e.content.clone(),
            siren_fired: e.siren_fired,
            acknowledged: e.acknowledged,
            acknowledged_at: e.acknowledged_at,
            created_at: e.created_at,
        }
    }
}

#[derive(Clone, Debug, Serialize)]
pub struct ArmSensorTargetDto {
    pub id: Uuid,
    #[serde(rename = "sensorId")]
    pub sensor_id: Uuid,
    pub name: String,
    pub location: String,
    pub status: String, // "PENDING" | "CONFIRMED" | "FAILED"
    pub error: Option<String>,
}

#[derive(Clone, Debug, Serialize)]
pub struct ArmStatusResponse {
    pub state: String, // "IDLE" | "PENDING" | "COMPLETED" | "COMPLETED_WITH_ERRORS"
    #[serde(skip_serializing_if = "Option::is_none")]
    pub mode: Option<ActivityContent>,
    #[serde(rename = "requestId", skip_serializing_if = "Option::is_none")]
    pub request_id: Option<Uuid>,
    #[serde(rename = "confirmedCount", skip_serializing_if = "Option::is_none")]
    pub confirmed_count: Option<usize>,
    #[serde(rename = "failedCount", skip_serializing_if = "Option::is_none")]
    pub failed_count: Option<usize>,
    #[serde(rename = "totalCount", skip_serializing_if = "Option::is_none")]
    pub total_count: Option<usize>,
    #[serde(rename = "remainingSeconds", skip_serializing_if = "Option::is_none")]
    pub remaining_seconds: Option<i64>,
    #[serde(rename = "confirmedUuids", skip_serializing_if = "Option::is_none")]
    pub confirmed_uuids: Option<Vec<Uuid>>,
    #[serde(rename = "failedUuids", skip_serializing_if = "Option::is_none")]
    pub failed_uuids: Option<Vec<Uuid>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub targets: Option<Vec<ArmSensorTargetDto>>,
    #[serde(rename = "summaryMessage", skip_serializing_if = "Option::is_none")]
    pub summary_message: Option<String>,
}

impl ArmStatusResponse {
    pub fn idle() -> Self {
        Self {
            state: "IDLE".to_string(),
            mode: None,
            request_id: None,
            confirmed_count: None,
            failed_count: None,
            total_count: None,
            remaining_seconds: None,
            confirmed_uuids: None,
            failed_uuids: None,
            targets: None,
            summary_message: None,
        }
    }
}

#[derive(Clone, Debug, Serialize)]
pub struct DiscoveryStatusDto {
    pub active: bool,
    #[serde(rename = "requestId", skip_serializing_if = "Option::is_none")]
    pub request_id: Option<Uuid>,
    #[serde(rename = "expiresAt", skip_serializing_if = "Option::is_none")]
    pub expires_at: Option<DateTime<Utc>>,
    #[serde(rename = "expiresAtUnix", skip_serializing_if = "Option::is_none")]
    pub expires_at_unix: Option<i64>,
}

// ---------------------------------------------------------------------------
// Real-time Broadcast Events (SSE + WebSocket)
// ---------------------------------------------------------------------------

#[derive(Clone, Debug, Serialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum RealtimeEvent {
    Connected {
        #[serde(rename = "serverTime")]
        server_time: DateTime<Utc>,
        #[serde(rename = "mqttConnected")]
        mqtt_connected: bool,
    },
    DashboardUpdated {
        #[serde(rename = "isArmed")]
        is_armed: bool,
        mode: ActivityContent,
        #[serde(rename = "activeAlerts")]
        active_alerts: usize,
        #[serde(rename = "activeWarnings")]
        active_warnings: usize,
        #[serde(rename = "activeFailures")]
        active_failures: usize,
        #[serde(rename = "sirenActive")]
        siren_active: bool,
    },
    SensorEventCreated {
        event: SensorEventDto,
    },
    SensorEventAcknowledged {
        #[serde(rename = "eventId")]
        event_id: Option<Uuid>,
        all: bool,
    },
    ArmStatusChanged {
        status: ArmStatusResponse,
    },
    SirenStateChanged {
        active: bool,
        #[serde(rename = "triggeredBy")]
        triggered_by: Option<Uuid>,
        message: Option<String>,
    },
    SensorUpserted {
        sensor: SensorDto,
        created: bool,
    },
    ZoneUpdated {
        #[serde(rename = "zoneId")]
        zone_id: Uuid,
    },
    MqttStatusChanged {
        connected: bool,
    },
}
