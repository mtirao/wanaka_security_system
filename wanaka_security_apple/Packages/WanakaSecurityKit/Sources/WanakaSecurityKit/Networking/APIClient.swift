import Foundation

public enum APIError: LocalizedError, Sendable, Equatable {
    case invalidServerURL(String)
    case unauthorized(String)
    case forbidden(String)
    case notFound(String)
    case serverError(statusCode: Int, message: String)
    case network(String)
    case decoding(String)

    public var errorDescription: String? {
        switch self {
        case .invalidServerURL(let s):
            return "Invalid server URL: \(s)"
        case .unauthorized(let msg):
            return msg.isEmpty ? "Session expired. Please sign in again." : msg
        case .forbidden(let msg):
            return msg.isEmpty ? "You do not have permission for this action." : msg
        case .notFound(let msg):
            return msg.isEmpty ? "Requested resource was not found." : msg
        case .serverError(_, let msg):
            return msg
        case .network(let msg):
            return "Connection error: \(msg)"
        case .decoding(let msg):
            return "Unexpected response from server: \(msg)"
        }
    }
}

public enum WanakaDateCoding {
    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let str = try container.decode(String.self)
            if let date = parseISO8601(str) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid ISO-8601 date: \(str)"
            )
        }
        return decoder
    }

    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    public static func parseISO8601(_ str: String) -> Date? {
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFrac.date(from: str) {
            return d
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: str)
    }

    public static func normalizeBaseURL(_ raw: String) throws -> URL {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        if !trimmed.contains("://") {
            trimmed = "http://" + trimmed
        }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              url.host != nil
        else {
            throw APIError.invalidServerURL(raw)
        }
        return url
    }

    public static func makeWebSocketURL(baseURL: URL, token: String) -> URL? {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        components.scheme = (baseURL.scheme?.lowercased() == "https") ? "wss" : "ws"
        let basePath = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.path = basePath + "/api/wanaka/ws"
        components.queryItems = [URLQueryItem(name: "token", value: token)]
        return components.url
    }
}

private struct ErrorEnvelope: Decodable {
    let error: String
}

private struct EmptyResponse: Decodable {}

public actor APIClient {
    private let session: URLSession
    private var baseURL: URL
    private var token: String?
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    public init(baseURL: URL, token: String? = nil, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.token = token
        self.session = session
        self.decoder = WanakaDateCoding.makeDecoder()
        self.encoder = WanakaDateCoding.makeEncoder()
    }

    public func updateServerURL(_ url: URL) {
        self.baseURL = url
    }

    public func updateToken(_ token: String?) {
        self.token = token
    }

    public func currentBaseURL() -> URL {
        baseURL
    }

    public func currentToken() -> String? {
        token
    }

    // MARK: - Health & Auth

    public func checkHealth() async throws -> HealthResponse {
        try await request(method: "GET", path: "/api/wanaka/health", requiresAuth: false)
    }

    public func login(username: String, password: String) async throws -> LoginResponse {
        struct Body: Encodable {
            let username: String
            let password: String
        }
        let resp: LoginResponse = try await request(
            method: "POST",
            path: "/api/wanaka/accounts/login",
            body: Body(username: username, password: password),
            requiresAuth: false
        )
        self.token = resp.accesstoken
        return resp
    }

    public func fetchMe() async throws -> MeResponse {
        try await request(method: "GET", path: "/api/wanaka/accounts/me")
    }

    public func changeOwnPassword(currentPassword: String, newPassword: String) async throws -> SuccessMessageResponse {
        struct Body: Encodable {
            let currentPassword: String
            let newPassword: String
        }
        return try await request(
            method: "POST",
            path: "/api/wanaka/accounts/password",
            body: Body(currentPassword: currentPassword, newPassword: newPassword)
        )
    }

    // MARK: - Profile

    public func fetchProfile() async throws -> ProfileDTO {
        try await request(method: "GET", path: "/api/wanaka/profile")
    }

    public func createProfile(_ profile: ProfileDTO) async throws {
        try await requestNoContent(method: "POST", path: "/api/wanaka/profile", body: profile)
    }

    public func updateProfile(_ profile: ProfileDTO) async throws {
        try await requestNoContent(method: "PUT", path: "/api/wanaka/profile", body: profile)
    }

    // MARK: - Dashboard, Arming & Events

    public func fetchDashboard() async throws -> DashboardResponse {
        try await request(method: "GET", path: "/api/wanaka/dashboard")
    }

    public func fetchArmStatus() async throws -> ArmStatusResponse {
        try await request(method: "GET", path: "/api/wanaka/arm/status")
    }

    public func armStay() async throws -> ArmStatusResponse {
        try await request(method: "POST", path: "/api/wanaka/arm/stay")
    }

    public func armAway() async throws -> ArmStatusResponse {
        try await request(method: "POST", path: "/api/wanaka/arm/away")
    }

    public func armCustom(_ payload: ArmCustomRequest) async throws -> ArmStatusResponse {
        try await request(method: "POST", path: "/api/wanaka/arm/custom", body: payload)
    }

    public func disarm() async throws -> ArmStatusResponse {
        try await request(method: "POST", path: "/api/wanaka/disarm")
    }

    public func dismissArmBanner() async throws -> ArmStatusResponse {
        try await request(method: "POST", path: "/api/wanaka/arm/dismiss")
    }

    public func fetchEvents(includeAcknowledged: Bool = false, limit: Int = 50) async throws -> [SensorEventDTO] {
        let query = [
            URLQueryItem(name: "includeAcknowledged", value: includeAcknowledged ? "true" : "false"),
            URLQueryItem(name: "limit", value: String(limit)),
        ]
        return try await request(method: "GET", path: "/api/wanaka/events", queryItems: query)
    }

    public func acknowledgeEvent(id: UUID) async throws -> SuccessMessageResponse {
        try await request(method: "POST", path: "/api/wanaka/events/\(id.uuidString.lowercased())/acknowledge")
    }

    public func clearAllEvents() async throws -> SuccessMessageResponse {
        try await request(method: "POST", path: "/api/wanaka/events/clear-all")
    }

    // MARK: - Zones

    public func fetchZones() async throws -> [ZoneDTO] {
        try await request(method: "GET", path: "/api/wanaka/zone")
    }

    public func createZone(_ payload: CreateZoneRequest) async throws -> CreatedIDResponse {
        try await request(method: "POST", path: "/api/wanaka/zone", body: payload)
    }

    public func updateZone(id: UUID, _ payload: UpdateZoneRequest) async throws -> ZoneDTO {
        try await request(method: "PATCH", path: "/api/wanaka/zone/\(id.uuidString.lowercased())", body: payload)
    }

    public func deleteZone(id: UUID) async throws {
        try await requestNoContent(method: "DELETE", path: "/api/wanaka/zone/\(id.uuidString.lowercased())")
    }

    public func attachSensor(zoneId: UUID, sensorId: UUID) async throws -> SuccessMessageResponse {
        try await request(
            method: "POST",
            path: "/api/wanaka/zone/\(zoneId.uuidString.lowercased())/sensors/\(sensorId.uuidString.lowercased())"
        )
    }

    public func detachSensor(zoneId: UUID, sensorId: UUID) async throws {
        try await requestNoContent(
            method: "DELETE",
            path: "/api/wanaka/zone/\(zoneId.uuidString.lowercased())/sensors/\(sensorId.uuidString.lowercased())"
        )
    }

    // MARK: - Sensors & Auto Configuration

    public func fetchSensors() async throws -> [SensorDTO] {
        try await request(method: "GET", path: "/api/wanaka/sensor")
    }

    public func createSensor(_ payload: CreateSensorRequest) async throws -> CreatedIDResponse {
        try await request(method: "POST", path: "/api/wanaka/sensor", body: payload)
    }

    public func updateSensor(id: UUID, _ payload: UpdateSensorRequest) async throws -> SensorDTO {
        try await request(method: "PATCH", path: "/api/wanaka/sensor/\(id.uuidString.lowercased())", body: payload)
    }

    public func deleteSensor(id: UUID) async throws {
        try await requestNoContent(method: "DELETE", path: "/api/wanaka/sensor/\(id.uuidString.lowercased())")
    }

    public func fetchAutoConfigureStatus() async throws -> DiscoveryStatusDTO {
        try await request(method: "GET", path: "/api/wanaka/sensor/auto-configure")
    }

    public func startAutoConfigure() async throws -> DiscoveryStatusDTO {
        try await request(method: "POST", path: "/api/wanaka/sensor/auto-configure")
    }

    // MARK: - Messages (Audit Log)

    public func fetchMessages(limit: Int = 100, offset: Int = 0, type: MessageType? = nil) async throws -> [AuditMessageDTO] {
        var items = [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(offset)),
        ]
        if let type {
            items.append(URLQueryItem(name: "type", value: type.rawValue))
        }
        return try await request(method: "GET", path: "/api/wanaka/message", queryItems: items)
    }

    // MARK: - Users (Admin)

    public func fetchUsers() async throws -> [UserSummary] {
        try await request(method: "GET", path: "/api/wanaka/users")
    }

    public func createUser(_ payload: CreateUserRequest) async throws -> UserSummary {
        try await request(method: "POST", path: "/api/wanaka/users", body: payload)
    }

    public func updateUserRole(id: UUID, role: TenantRole) async throws -> UserSummary {
        struct Body: Encodable { let role: TenantRole }
        return try await request(
            method: "PATCH",
            path: "/api/wanaka/users/\(id.uuidString.lowercased())/role",
            body: Body(role: role)
        )
    }

    public func updateUserStatus(id: UUID, status: String) async throws -> UserSummary {
        struct Body: Encodable { let status: String }
        return try await request(
            method: "PATCH",
            path: "/api/wanaka/users/\(id.uuidString.lowercased())/status",
            body: Body(status: status)
        )
    }

    public func resetUserPassword(id: UUID, password: String) async throws -> SuccessMessageResponse {
        struct Body: Encodable { let password: String }
        return try await request(
            method: "POST",
            path: "/api/wanaka/users/\(id.uuidString.lowercased())/password",
            body: Body(password: password)
        )
    }

    // MARK: - Request Plumbing

    private func buildURL(path: String, queryItems: [URLQueryItem] = []) throws -> URL {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw APIError.invalidServerURL(baseURL.absoluteString)
        }
        let basePath = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.path = basePath + path
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let finalURL = components.url else {
            throw APIError.invalidServerURL(baseURL.absoluteString + path)
        }
        return finalURL
    }

    private func request<T: Decodable>(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        requiresAuth: Bool = true
    ) async throws -> T {
        let (data, _) = try await executeRaw(
            method: method,
            path: path,
            queryItems: queryItems,
            bodyData: nil,
            requiresAuth: requiresAuth
        )
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIError.decoding(error.localizedDescription)
        }
    }

    private func request<B: Encodable, T: Decodable>(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: B,
        requiresAuth: Bool = true
    ) async throws -> T {
        let bodyData = try encoder.encode(body)
        let (data, _) = try await executeRaw(
            method: method,
            path: path,
            queryItems: queryItems,
            bodyData: bodyData,
            requiresAuth: requiresAuth
        )
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIError.decoding(error.localizedDescription)
        }
    }

    private func requestNoContent(
        method: String,
        path: String,
        requiresAuth: Bool = true
    ) async throws {
        _ = try await executeRaw(
            method: method,
            path: path,
            queryItems: [],
            bodyData: nil,
            requiresAuth: requiresAuth
        )
    }

    private func requestNoContent<B: Encodable>(
        method: String,
        path: String,
        body: B,
        requiresAuth: Bool = true
    ) async throws {
        let bodyData = try encoder.encode(body)
        _ = try await executeRaw(
            method: method,
            path: path,
            queryItems: [],
            bodyData: bodyData,
            requiresAuth: requiresAuth
        )
    }

    private func executeRaw(
        method: String,
        path: String,
        queryItems: [URLQueryItem],
        bodyData: Data?,
        requiresAuth: Bool
    ) async throws -> (Data, HTTPURLResponse) {
        let url = try buildURL(path: path, queryItems: queryItems)
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bodyData {
            req.httpBody = bodyData
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if requiresAuth {
            guard let token, !token.isEmpty else {
                throw APIError.unauthorized("Please sign in to continue.")
            }
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw APIError.network(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw APIError.network("Invalid HTTP response")
        }

        guard (200..<300).contains(http.statusCode) else {
            let serverMsg = (try? decoder.decode(ErrorEnvelope.self, from: data).error)
                ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            switch http.statusCode {
            case 401:
                throw APIError.unauthorized(serverMsg)
            case 403:
                throw APIError.forbidden(serverMsg)
            case 404:
                throw APIError.notFound(serverMsg)
            default:
                throw APIError.serverError(statusCode: http.statusCode, message: serverMsg)
            }
        }

        return (data, http)
    }
}
