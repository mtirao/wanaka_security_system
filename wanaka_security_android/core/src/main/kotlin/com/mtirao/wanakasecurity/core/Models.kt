package com.mtirao.wanakasecurity.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonPrimitive

// ---------------------------------------------------------------------------
// Domain Enums
// ---------------------------------------------------------------------------

@Serializable
enum class TenantRole {
    @SerialName("ADMIN") ADMIN,
    @SerialName("OPERATOR") OPERATOR,
    @SerialName("VIEWER") VIEWER;

    val displayName: String
        get() = when (this) {
            ADMIN -> "Admin"
            OPERATOR -> "Operator"
            VIEWER -> "Viewer"
        }

    val canOperate: Boolean get() = this == ADMIN || this == OPERATOR
    val isAdmin: Boolean get() = this == ADMIN
}

@Serializable
enum class ActivityContent {
    @SerialName("ARMED") ARMED,
    @SerialName("STAY") STAY,
    @SerialName("AWAY") AWAY,
    @SerialName("CUSTOM") CUSTOM,
    @SerialName("DISARMED") DISARMED;

    val isArmed: Boolean get() = this != DISARMED

    val displayName: String
        get() = when (this) {
            ARMED -> "Armed"
            STAY -> "Armed Stay"
            AWAY -> "Armed Away"
            CUSTOM -> "Armed Custom"
            DISARMED -> "Disarmed"
        }
}

@Serializable
enum class ZoneState {
    @SerialName("ENABLED") ENABLED,
    @SerialName("DISABLED") DISABLED;

    val displayName: String get() = if (this == ENABLED) "Enabled" else "Disabled"
}

@Serializable
enum class SensorType {
    @SerialName("DOOR") DOOR,
    @SerialName("WINDOW") WINDOW,
    @SerialName("MOTION") MOTION,
    @SerialName("SMOKE") SMOKE,
    @SerialName("SIREN") SIREN;

    val displayName: String
        get() = when (this) {
            DOOR -> "Door"
            WINDOW -> "Window"
            MOTION -> "Motion"
            SMOKE -> "Smoke"
            SIREN -> "Siren"
        }

    val defaultArmStay: Boolean get() = this != MOTION
}

@Serializable
enum class SensorStatus {
    @SerialName("ACTIVE") ACTIVE,
    @SerialName("INACTIVE") INACTIVE,
    @SerialName("TRIGGERED") TRIGGERED,
    @SerialName("MALFUNCTIONING") MALFUNCTIONING;

    val displayName: String
        get() = when (this) {
            ACTIVE -> "Active"
            INACTIVE -> "Inactive"
            TRIGGERED -> "Triggered"
            MALFUNCTIONING -> "Malfunctioning"
        }
}

@Serializable
enum class SensorEventTopic {
    @SerialName("ALERT") ALERT,
    @SerialName("WARN") WARN,
    @SerialName("FAIL") FAIL;

    val displayName: String
        get() = when (this) {
            ALERT -> "Alert"
            WARN -> "Warning"
            FAIL -> "Failure"
        }
}

@Serializable
enum class SensorEventSeverity {
    @SerialName("CRITICAL") CRITICAL,
    @SerialName("WARNING") WARNING
}

@Serializable
enum class MessageType {
    @SerialName("INFO") INFO,
    @SerialName("ERROR") ERROR,
    @SerialName("WARN") WARN,
    @SerialName("ALERT") ALERT;

    val displayName: String
        get() = when (this) {
            INFO -> "Info"
            ERROR -> "Error"
            WARN -> "Warn"
            ALERT -> "Alert"
        }
}

// ---------------------------------------------------------------------------
// Core DTOs
// ---------------------------------------------------------------------------

@Serializable
data class HealthResponse(
    val status: String,
    val service: String,
    val version: String,
    val mqttConnected: Boolean = false
)

@Serializable
data class UserSummary(
    val id: String,
    val username: String,
    val role: TenantRole,
    val status: String,
    val createdAt: String
) {
    val isEnabled: Boolean get() = status.equals("enabled", ignoreCase = true)
}

@Serializable
data class LoginResponse(
    val accesstoken: String,
    val tokentype: String,
    val refreshtoken: String = "",
    val user: UserSummary
)

@Serializable
data class ProfileDto(
    val cellphone: String = "",
    val email: String = "",
    val firstname: String = "",
    val lastname: String = "",
    val phone: String = "",
    val gender: String = "",
    val address: String = "",
    val city: String = "",
    val profileid: String? = null
)

@Serializable
data class MeResponse(
    val user: UserSummary,
    val profile: ProfileDto? = null
)

@Serializable
data class ZoneDto(
    val id: String,
    val name: String,
    val state: ZoneState,
    val armStay: Boolean = false,
    val armAway: Boolean = true,
    val sensorIds: List<String> = emptyList(),
    val createdAt: String = ""
)

@Serializable
data class SensorDto(
    val id: String,
    val sensorId: String,
    val name: String? = null,
    val type: SensorType,
    val location: String,
    val status: SensorStatus,
    val armStay: Boolean = false,
    val armAway: Boolean = true,
    val zoneIds: List<String> = emptyList(),
    val createdAt: String = ""
) {
    val displayName: String
        get() = name?.takeIf { it.isNotBlank() } ?: location
}

@Serializable
data class SensorEventDto(
    val id: String,
    val sensorId: String? = null,
    val hardwareSensorId: String? = null,
    val sensorName: String,
    val sensorLocation: String = "",
    val eventTopic: SensorEventTopic,
    val severity: SensorEventSeverity,
    val content: String,
    val sirenFired: Boolean = false,
    val acknowledged: Boolean = false,
    val acknowledgedAt: String? = null,
    val createdAt: String
)

@Serializable
data class AuditMessageDto(
    val messageId: String? = null,
    val messageContent: String,
    val messageDate: Long? = null,
    val messageType: MessageType,
    val createdAt: String? = null
)

@Serializable
data class ArmSensorTargetDto(
    val id: String,
    val sensorId: String,
    val name: String,
    val location: String,
    val status: String, // "PENDING" | "CONFIRMED" | "FAILED"
    val error: String? = null
)

@Serializable
data class ArmStatusResponse(
    val state: String, // "IDLE" | "PENDING" | "COMPLETED" | "COMPLETED_WITH_ERRORS"
    val mode: ActivityContent? = null,
    val requestId: String? = null,
    val confirmedCount: Int? = null,
    val failedCount: Int? = null,
    val totalCount: Int? = null,
    val remainingSeconds: Long? = null,
    val confirmedUuids: List<String>? = null,
    val failedUuids: List<String>? = null,
    val targets: List<ArmSensorTargetDto>? = null,
    val summaryMessage: String? = null
) {
    val isPending: Boolean get() = state == "PENDING"
    val isIdle: Boolean get() = state == "IDLE"
    val hasErrors: Boolean get() = state == "COMPLETED_WITH_ERRORS"
}

@Serializable
data class DiscoveryStatusDto(
    val active: Boolean,
    val requestId: String? = null,
    val expiresAt: String? = null,
    val expiresAtUnix: Long? = null
)

@Serializable
data class PresetSummaryDto(
    val zoneCount: Int,
    val sensorCount: Int,
    val zoneIds: List<String> = emptyList(),
    val sensorIds: List<String> = emptyList()
)

@Serializable
data class DashboardCountsDto(
    val zones: Long,
    val sensors: Long,
    val activeAlerts: Int,
    val activeWarnings: Int,
    val activeFailures: Int,
    val criticalEvents: Int,
    val warningEvents: Int
)

@Serializable
data class DashboardResponse(
    val isArmed: Boolean,
    val mode: ActivityContent,
    val armedSince: String? = null,
    val armedZones: List<ZoneDto> = emptyList(),
    val armedSensors: List<SensorDto> = emptyList(),
    val armCommand: ArmStatusResponse,
    val activeEvents: List<SensorEventDto> = emptyList(),
    val sirenActive: Boolean = false,
    val stayPreview: PresetSummaryDto,
    val awayPreview: PresetSummaryDto,
    val discovery: DiscoveryStatusDto,
    val mqttConnected: Boolean = false,
    val counts: DashboardCountsDto
)

// ---------------------------------------------------------------------------
// Mutation Requests & Simple Responses
// ---------------------------------------------------------------------------

@Serializable
data class LoginRequest(val username: String, val password: String)

@Serializable
data class ChangeOwnPasswordRequest(val currentPassword: String, val newPassword: String)

@Serializable
data class CreateZoneRequest(
    val name: String,
    val state: ZoneState = ZoneState.ENABLED,
    val armStay: Boolean = false,
    val armAway: Boolean = true
)

@Serializable
data class UpdateZoneRequest(
    val name: String? = null,
    val state: ZoneState? = null,
    val armStay: Boolean? = null,
    val armAway: Boolean? = null
)

@Serializable
data class CreateSensorRequest(
    val sensorId: String? = null,
    val name: String? = null,
    val type: SensorType,
    val location: String,
    val status: SensorStatus = SensorStatus.ACTIVE,
    val armStay: Boolean? = null,
    val armAway: Boolean? = null,
    val zoneIds: List<String> = emptyList()
)

@Serializable
data class UpdateSensorRequest(
    val name: String? = null,
    val location: String? = null,
    val type: SensorType? = null,
    val status: SensorStatus? = null,
    val armStay: Boolean? = null,
    val armAway: Boolean? = null
)

@Serializable
data class ArmCustomRequest(
    val zoneIds: List<String>,
    val sensorIds: List<String>
)

@Serializable
data class CreateUserRequest(
    val username: String,
    val password: String,
    val role: TenantRole
)

@Serializable
data class UpdateUserRoleRequest(val role: TenantRole)

@Serializable
data class UpdateUserStatusRequest(val status: String)

@Serializable
data class ResetPasswordRequest(val password: String)

@Serializable
data class CreatedIdResponse(
    val success: String,
    val id: String? = null,
    val sensorId: String? = null
)

@Serializable
data class SuccessMessageResponse(val success: String)

@Serializable
internal data class ErrorEnvelope(val error: String)

// ---------------------------------------------------------------------------
// Real-time WebSocket Events
// ---------------------------------------------------------------------------

sealed interface RealtimeEvent {
    data class Connected(val serverTime: String, val mqttConnected: Boolean) : RealtimeEvent
    data class DashboardUpdated(
        val isArmed: Boolean,
        val mode: ActivityContent,
        val activeAlerts: Int,
        val activeWarnings: Int,
        val activeFailures: Int,
        val sirenActive: Boolean
    ) : RealtimeEvent
    data class SensorEventCreated(val event: SensorEventDto) : RealtimeEvent
    data class SensorEventAcknowledged(val eventId: String?, val all: Boolean) : RealtimeEvent
    data class ArmStatusChanged(val status: ArmStatusResponse) : RealtimeEvent
    data class SirenStateChanged(
        val active: Boolean,
        val triggeredBy: String?,
        val message: String?
    ) : RealtimeEvent
    data class SensorUpserted(val sensor: SensorDto, val created: Boolean) : RealtimeEvent
    data class ZoneUpdated(val zoneId: String) : RealtimeEvent
    data class MqttStatusChanged(val connected: Boolean) : RealtimeEvent
    data class Unknown(val rawType: String) : RealtimeEvent

    companion object {
        fun parse(json: Json, payload: String): RealtimeEvent? {
            val obj = runCatching { json.parseToJsonElement(payload) as? JsonObject }.getOrNull() ?: return null
            val type = obj["type"]?.jsonPrimitive?.contentOrNull ?: return null
            return when (type) {
                "connected" -> Connected(
                    serverTime = obj["serverTime"]?.jsonPrimitive?.contentOrNull.orEmpty(),
                    mqttConnected = obj["mqttConnected"]?.jsonPrimitive?.booleanOrNull ?: false
                )
                "dashboard_updated" -> {
                    val modeRaw = obj["mode"]?.jsonPrimitive?.contentOrNull ?: "DISARMED"
                    val mode = runCatching { ActivityContent.valueOf(modeRaw) }.getOrDefault(ActivityContent.DISARMED)
                    DashboardUpdated(
                        isArmed = obj["isArmed"]?.jsonPrimitive?.booleanOrNull ?: false,
                        mode = mode,
                        activeAlerts = obj["activeAlerts"]?.jsonPrimitive?.intOrNull ?: 0,
                        activeWarnings = obj["activeWarnings"]?.jsonPrimitive?.intOrNull ?: 0,
                        activeFailures = obj["activeFailures"]?.jsonPrimitive?.intOrNull ?: 0,
                        sirenActive = obj["sirenActive"]?.jsonPrimitive?.booleanOrNull ?: false
                    )
                }
                "sensor_event_created" -> {
                    val evEl = obj["event"] ?: return null
                    val ev = runCatching { json.decodeFromJsonElement(SensorEventDto.serializer(), evEl) }.getOrNull() ?: return null
                    SensorEventCreated(ev)
                }
                "sensor_event_acknowledged" -> SensorEventAcknowledged(
                    eventId = obj["eventId"]?.jsonPrimitive?.contentOrNull,
                    all = obj["all"]?.jsonPrimitive?.booleanOrNull ?: false
                )
                "arm_status_changed" -> {
                    val stEl = obj["status"] ?: return null
                    val st = runCatching { json.decodeFromJsonElement(ArmStatusResponse.serializer(), stEl) }.getOrNull() ?: return null
                    ArmStatusChanged(st)
                }
                "siren_state_changed" -> SirenStateChanged(
                    active = obj["active"]?.jsonPrimitive?.booleanOrNull ?: false,
                    triggeredBy = obj["triggeredBy"]?.jsonPrimitive?.contentOrNull,
                    message = obj["message"]?.jsonPrimitive?.contentOrNull
                )
                "sensor_upserted" -> {
                    val sEl = obj["sensor"] ?: return null
                    val s = runCatching { json.decodeFromJsonElement(SensorDto.serializer(), sEl) }.getOrNull() ?: return null
                    SensorUpserted(s, obj["created"]?.jsonPrimitive?.booleanOrNull ?: false)
                }
                "zone_updated" -> ZoneUpdated(obj["zoneId"]?.jsonPrimitive?.contentOrNull.orEmpty())
                "mqtt_status_changed" -> MqttStatusChanged(obj["connected"]?.jsonPrimitive?.booleanOrNull ?: false)
                else -> Unknown(type)
            }
        }
    }
}
