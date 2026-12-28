import Foundation

// MARK: - Domain Enums

public enum TenantRole: String, Codable, CaseIterable, Sendable, Identifiable {
    case admin = "ADMIN"
    case `operator` = "OPERATOR"
    case viewer = "VIEWER"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .admin: return "Admin"
        case .operator: return "Operator"
        case .viewer: return "Viewer"
        }
    }

    public var canOperate: Bool {
        self == .admin || self == .operator
    }

    public var isAdmin: Bool {
        self == .admin
    }
}

public enum ActivityContent: String, Codable, CaseIterable, Sendable, Identifiable {
    case armed = "ARMED"
    case stay = "STAY"
    case away = "AWAY"
    case custom = "CUSTOM"
    case disarmed = "DISARMED"

    public var id: String { rawValue }

    public var isArmed: Bool {
        self != .disarmed
    }

    public var displayName: String {
        switch self {
        case .armed: return "Armed"
        case .stay: return "Armed Stay"
        case .away: return "Armed Away"
        case .custom: return "Armed Custom"
        case .disarmed: return "Disarmed"
        }
    }

    public var shortLabel: String {
        switch self {
        case .armed: return "ARMED"
        case .stay: return "STAY"
        case .away: return "AWAY"
        case .custom: return "CUSTOM"
        case .disarmed: return "DISARMED"
        }
    }
}

public enum ZoneState: String, Codable, CaseIterable, Sendable, Identifiable {
    case enabled = "ENABLED"
    case disabled = "DISABLED"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .enabled: return "Enabled"
        case .disabled: return "Disabled"
        }
    }
}

public enum SensorType: String, Codable, CaseIterable, Sendable, Identifiable {
    case door = "DOOR"
    case window = "WINDOW"
    case motion = "MOTION"
    case smoke = "SMOKE"
    case siren = "SIREN"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .door: return "Door"
        case .window: return "Window"
        case .motion: return "Motion"
        case .smoke: return "Smoke"
        case .siren: return "Siren"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .door: return "door.left.hand.closed"
        case .window: return "window.vertical.closed"
        case .motion: return "figure.walk.motion"
        case .smoke: return "smoke.fill"
        case .siren: return "light.beacon.max.fill"
        }
    }

    public var defaultArmStay: Bool {
        self != .motion
    }
}

public enum SensorStatus: String, Codable, CaseIterable, Sendable, Identifiable {
    case active = "ACTIVE"
    case inactive = "INACTIVE"
    case triggered = "TRIGGERED"
    case malfunctioning = "MALFUNCTIONING"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .active: return "Active"
        case .inactive: return "Inactive"
        case .triggered: return "Triggered"
        case .malfunctioning: return "Malfunctioning"
        }
    }
}

public enum SensorEventTopic: String, Codable, CaseIterable, Sendable {
    case alert = "ALERT"
    case warn = "WARN"
    case fail = "FAIL"

    public var displayName: String {
        switch self {
        case .alert: return "Alert"
        case .warn: return "Warning"
        case .fail: return "Failure"
        }
    }
}

public enum SensorEventSeverity: String, Codable, CaseIterable, Sendable {
    case critical = "CRITICAL"
    case warning = "WARNING"
}

public enum MessageType: String, Codable, CaseIterable, Sendable, Identifiable {
    case info = "INFO"
    case error = "ERROR"
    case warn = "WARN"
    case alert = "ALERT"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .info: return "Info"
        case .error: return "Error"
        case .warn: return "Warn"
        case .alert: return "Alert"
        }
    }
}

// MARK: - Core DTOs

public struct HealthResponse: Codable, Sendable, Equatable {
    public let status: String
    public let service: String
    public let version: String
    public let mqttConnected: Bool
}

public struct UserSummary: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let username: String
    public let role: TenantRole
    public let status: String
    public let createdAt: Date

    public var isEnabled: Bool {
        status.lowercased() == "enabled"
    }
}

public struct LoginResponse: Codable, Sendable, Equatable {
    public let accesstoken: String
    public let tokentype: String
    public let refreshtoken: String
    public let user: UserSummary
}

public struct ProfileDTO: Codable, Sendable, Equatable {
    public var cellphone: String
    public var email: String
    public var firstname: String
    public var lastname: String
    public var phone: String
    public var gender: String
    public var address: String
    public var city: String
    public var profileid: UUID?

    public init(
        cellphone: String = "",
        email: String = "",
        firstname: String = "",
        lastname: String = "",
        phone: String = "",
        gender: String = "",
        address: String = "",
        city: String = "",
        profileid: UUID? = nil
    ) {
        self.cellphone = cellphone
        self.email = email
        self.firstname = firstname
        self.lastname = lastname
        self.phone = phone
        self.gender = gender
        self.address = address
        self.city = city
        self.profileid = profileid
    }
}

public struct MeResponse: Codable, Sendable, Equatable {
    public let user: UserSummary
    public let profile: ProfileDTO?
}

public struct ZoneDTO: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let name: String
    public let state: ZoneState
    public let armStay: Bool
    public let armAway: Bool
    public let sensorIds: [UUID]
    public let createdAt: Date
}

public struct SensorDTO: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let sensorId: UUID
    public let name: String?
    public let type: SensorType
    public let location: String
    public let status: SensorStatus
    public let armStay: Bool
    public let armAway: Bool
    public let zoneIds: [UUID]
    public let createdAt: Date

    public var displayName: String {
        if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return name
        }
        return location
    }
}

public struct SensorEventDTO: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let sensorId: UUID?
    public let hardwareSensorId: UUID?
    public let sensorName: String
    public let sensorLocation: String
    public let eventTopic: SensorEventTopic
    public let severity: SensorEventSeverity
    public let content: String
    public let sirenFired: Bool
    public let acknowledged: Bool
    public let acknowledgedAt: Date?
    public let createdAt: Date
}

public struct AuditMessageDTO: Codable, Sendable, Equatable, Identifiable {
    public let messageId: UUID?
    public let messageContent: String
    public let messageDate: Int64?
    public let messageType: MessageType
    public let createdAt: Date?

    public var id: String {
        if let messageId { return messageId.uuidString }
        return "\(messageDate ?? 0)-\(messageContent)"
    }

    public var resolvedDate: Date {
        if let createdAt { return createdAt }
        if let messageDate { return Date(timeIntervalSince1970: TimeInterval(messageDate)) }
        return .now
    }
}

public struct ArmSensorTargetDTO: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let sensorId: UUID
    public let name: String
    public let location: String
    public let status: String // "PENDING" | "CONFIRMED" | "FAILED"
    public let error: String?
}

public struct ArmStatusResponse: Codable, Sendable, Equatable {
    public let state: String // "IDLE" | "PENDING" | "COMPLETED" | "COMPLETED_WITH_ERRORS"
    public let mode: ActivityContent?
    public let requestId: UUID?
    public let confirmedCount: Int?
    public let failedCount: Int?
    public let totalCount: Int?
    public let remainingSeconds: Int64?
    public let confirmedUuids: [UUID]?
    public let failedUuids: [UUID]?
    public let targets: [ArmSensorTargetDTO]?
    public let summaryMessage: String?

    public var isPending: Bool { state == "PENDING" }
    public var isIdle: Bool { state == "IDLE" }
    public var hasErrors: Bool { state == "COMPLETED_WITH_ERRORS" }
}

public struct DiscoveryStatusDTO: Codable, Sendable, Equatable {
    public let active: Bool
    public let requestId: UUID?
    public let expiresAt: Date?
    public let expiresAtUnix: Int64?
}

public struct PresetSummaryDTO: Codable, Sendable, Equatable {
    public let zoneCount: Int
    public let sensorCount: Int
    public let zoneIds: [UUID]
    public let sensorIds: [UUID]
}

public struct DashboardCountsDTO: Codable, Sendable, Equatable {
    public let zones: Int64
    public let sensors: Int64
    public let activeAlerts: Int
    public let activeWarnings: Int
    public let activeFailures: Int
    public let criticalEvents: Int
    public let warningEvents: Int
}

public struct DashboardResponse: Codable, Sendable, Equatable {
    public let isArmed: Bool
    public let mode: ActivityContent
    public let armedSince: Date?
    public let armedZones: [ZoneDTO]
    public let armedSensors: [SensorDTO]
    public let armCommand: ArmStatusResponse
    public let activeEvents: [SensorEventDTO]
    public let sirenActive: Bool
    public let stayPreview: PresetSummaryDTO
    public let awayPreview: PresetSummaryDTO
    public let discovery: DiscoveryStatusDTO
    public let mqttConnected: Bool
    public let counts: DashboardCountsDTO

    public func withArmCommand(_ command: ArmStatusResponse) -> DashboardResponse {
        DashboardResponse(
            isArmed: isArmed,
            mode: mode,
            armedSince: armedSince,
            armedZones: armedZones,
            armedSensors: armedSensors,
            armCommand: command,
            activeEvents: activeEvents,
            sirenActive: sirenActive,
            stayPreview: stayPreview,
            awayPreview: awayPreview,
            discovery: discovery,
            mqttConnected: mqttConnected,
            counts: counts
        )
    }
}

// MARK: - Mutation Requests

public struct CreateZoneRequest: Codable, Sendable {
    public let name: String
    public let state: ZoneState
    public let armStay: Bool
    public let armAway: Bool

    public init(name: String, state: ZoneState = .enabled, armStay: Bool = false, armAway: Bool = true) {
        self.name = name
        self.state = state
        self.armStay = armStay
        self.armAway = armAway
    }
}

public struct UpdateZoneRequest: Codable, Sendable {
    public let name: String?
    public let state: ZoneState?
    public let armStay: Bool?
    public let armAway: Bool?

    public init(name: String? = nil, state: ZoneState? = nil, armStay: Bool? = nil, armAway: Bool? = nil) {
        self.name = name
        self.state = state
        self.armStay = armStay
        self.armAway = armAway
    }
}

public struct CreateSensorRequest: Codable, Sendable {
    public let sensorId: UUID?
    public let name: String?
    public let type: SensorType
    public let location: String
    public let status: SensorStatus
    public let armStay: Bool?
    public let armAway: Bool?
    public let zoneIds: [UUID]

    public init(
        sensorId: UUID? = nil,
        name: String? = nil,
        type: SensorType,
        location: String,
        status: SensorStatus = .active,
        armStay: Bool? = nil,
        armAway: Bool? = nil,
        zoneIds: [UUID] = []
    ) {
        self.sensorId = sensorId
        self.name = name
        self.type = type
        self.location = location
        self.status = status
        self.armStay = armStay
        self.armAway = armAway
        self.zoneIds = zoneIds
    }
}

public struct UpdateSensorRequest: Codable, Sendable {
    public let name: String?
    public let location: String?
    public let type: SensorType?
    public let status: SensorStatus?
    public let armStay: Bool?
    public let armAway: Bool?

    public init(
        name: String? = nil,
        location: String? = nil,
        type: SensorType? = nil,
        status: SensorStatus? = nil,
        armStay: Bool? = nil,
        armAway: Bool? = nil
    ) {
        self.name = name
        self.location = location
        self.type = type
        self.status = status
        self.armStay = armStay
        self.armAway = armAway
    }
}

public struct ArmCustomRequest: Codable, Sendable {
    public let zoneIds: [UUID]
    public let sensorIds: [UUID]

    public init(zoneIds: [UUID], sensorIds: [UUID]) {
        self.zoneIds = zoneIds
        self.sensorIds = sensorIds
    }
}

public struct CreateUserRequest: Codable, Sendable {
    public let username: String
    public let password: String
    public let role: TenantRole

    public init(username: String, password: String, role: TenantRole) {
        self.username = username
        self.password = password
        self.role = role
    }
}

public struct CreatedIDResponse: Codable, Sendable {
    public let success: String
    public let id: UUID?
    public let sensorId: UUID?
}

public struct SuccessMessageResponse: Codable, Sendable {
    public let success: String
}

// MARK: - Real-Time Events (WebSocket / SSE)

public enum RealtimeEvent: Sendable, Equatable {
    case connected(serverTime: Date, mqttConnected: Bool)
    case dashboardUpdated(
        isArmed: Bool,
        mode: ActivityContent,
        activeAlerts: Int,
        activeWarnings: Int,
        activeFailures: Int,
        sirenActive: Bool
    )
    case sensorEventCreated(event: SensorEventDTO)
    case sensorEventAcknowledged(eventId: UUID?, all: Bool)
    case armStatusChanged(status: ArmStatusResponse)
    case sirenStateChanged(active: Bool, triggeredBy: UUID?, message: String?)
    case sensorUpserted(sensor: SensorDTO, created: Bool)
    case zoneUpdated(zoneId: UUID)
    case mqttStatusChanged(connected: Bool)
    case unknown(String)
}

extension RealtimeEvent: Decodable {
    private enum CodingKeys: String, CodingKey {
        case type
        case serverTime, mqttConnected
        case isArmed, mode, activeAlerts, activeWarnings, activeFailures, sirenActive
        case event
        case eventId, all
        case status
        case active, triggeredBy, message
        case sensor, created
        case zoneId
        case connected
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "connected":
            self = .connected(
                serverTime: try c.decode(Date.self, forKey: .serverTime),
                mqttConnected: try c.decode(Bool.self, forKey: .mqttConnected)
            )
        case "dashboard_updated":
            self = .dashboardUpdated(
                isArmed: try c.decode(Bool.self, forKey: .isArmed),
                mode: try c.decode(ActivityContent.self, forKey: .mode),
                activeAlerts: try c.decode(Int.self, forKey: .activeAlerts),
                activeWarnings: try c.decode(Int.self, forKey: .activeWarnings),
                activeFailures: try c.decode(Int.self, forKey: .activeFailures),
                sirenActive: try c.decode(Bool.self, forKey: .sirenActive)
            )
        case "sensor_event_created":
            self = .sensorEventCreated(event: try c.decode(SensorEventDTO.self, forKey: .event))
        case "sensor_event_acknowledged":
            self = .sensorEventAcknowledged(
                eventId: try c.decodeIfPresent(UUID.self, forKey: .eventId),
                all: try c.decode(Bool.self, forKey: .all)
            )
        case "arm_status_changed":
            self = .armStatusChanged(status: try c.decode(ArmStatusResponse.self, forKey: .status))
        case "siren_state_changed":
            self = .sirenStateChanged(
                active: try c.decode(Bool.self, forKey: .active),
                triggeredBy: try c.decodeIfPresent(UUID.self, forKey: .triggeredBy),
                message: try c.decodeIfPresent(String.self, forKey: .message)
            )
        case "sensor_upserted":
            self = .sensorUpserted(
                sensor: try c.decode(SensorDTO.self, forKey: .sensor),
                created: try c.decode(Bool.self, forKey: .created)
            )
        case "zone_updated":
            self = .zoneUpdated(zoneId: try c.decode(UUID.self, forKey: .zoneId))
        case "mqtt_status_changed":
            self = .mqttStatusChanged(connected: try c.decode(Bool.self, forKey: .connected))
        default:
            self = .unknown(type)
        }
    }
}
