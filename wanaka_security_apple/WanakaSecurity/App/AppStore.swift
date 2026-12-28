import Foundation
import Observation
import WanakaSecurityKit

@Observable
@MainActor
final class AppStore {
    // MARK: - Auth & Connection State
    var serverURLText: String
    var isAuthenticated = false
    var isRestoringSession = true
    var currentUser: UserSummary?
    var currentProfile: ProfileDTO?
    var realtimeState: RealtimeConnectionState = .disconnected

    // MARK: - Domain Data
    var dashboard: DashboardResponse?
    var zones: [ZoneDTO] = []
    var sensors: [SensorDTO] = []
    var sensorEvents: [SensorEventDTO] = []
    var auditMessages: [AuditMessageDTO] = []
    var users: [UserSummary] = []

    // MARK: - Loading & Feedback
    var isRefreshing = false
    var isArmActionBusy = false
    var bannerMessage: String?
    var bannerIsError = false
    var lastError: String?

    private let sessionStore: SessionStoreProtocol
    private var api: APIClient
    private let realtime = RealtimeClient()
    private var refreshTask: Task<Void, Never>?

    init(sessionStore: SessionStoreProtocol = KeychainSessionStore()) {
        self.sessionStore = sessionStore
        let initialURLString = sessionStore.loadSession()?.serverURL ?? sessionStore.loadLastServerURL()
        self.serverURLText = initialURLString
        let parsedURL = (try? WanakaDateCoding.normalizeBaseURL(initialURLString))
            ?? URL(string: "http://wanaka.local:8000")!
        self.api = APIClient(baseURL: parsedURL)
    }

    var canOperate: Bool {
        currentUser?.role.canOperate ?? false
    }

    var isAdmin: Bool {
        currentUser?.role.isAdmin ?? false
    }

    // MARK: - Lifecycle & Authentication

    func restoreSessionIfAvailable() async {
        isRestoringSession = true
        defer { isRestoringSession = false }

        guard let saved = sessionStore.loadSession(),
              let url = try? WanakaDateCoding.normalizeBaseURL(saved.serverURL)
        else {
            return
        }

        serverURLText = saved.serverURL
        api = APIClient(baseURL: url, token: saved.token)

        do {
            let me = try await api.fetchMe()
            currentUser = me.user
            currentProfile = me.profile
            isAuthenticated = true
            await refreshAll()
            await startRealtime(baseURL: url, token: saved.token)
        } catch {
            if case APIError.unauthorized = error {
                sessionStore.clearSession()
            }
            isAuthenticated = false
            currentUser = nil
        }
    }

    func testConnection(rawURL: String) async throws -> HealthResponse {
        let url = try WanakaDateCoding.normalizeBaseURL(rawURL)
        let probe = APIClient(baseURL: url)
        return try await probe.checkHealth()
    }

    func signIn(rawServerURL: String, username: String, password: String) async throws {
        let url = try WanakaDateCoding.normalizeBaseURL(rawServerURL)
        let normalized = url.absoluteString
        let client = APIClient(baseURL: url)
        let loginResp = try await client.login(username: username.trimmingCharacters(in: .whitespacesAndNewlines), password: password)

        self.api = client
        self.serverURLText = normalized
        self.currentUser = loginResp.user
        self.isAuthenticated = true
        self.lastError = nil

        sessionStore.saveSession(
            SavedSession(token: loginResp.accesstoken, username: loginResp.user.username, serverURL: normalized)
        )

        if let me = try? await client.fetchMe() {
            self.currentUser = me.user
            self.currentProfile = me.profile
        }

        await refreshAll()
        await startRealtime(baseURL: url, token: loginResp.accesstoken)
    }

    func updateServerURL(_ rawServerURL: String) async throws {
        let url = try WanakaDateCoding.normalizeBaseURL(rawServerURL)
        let normalized = url.absoluteString
        _ = try await testConnection(rawURL: normalized)
        sessionStore.saveLastServerURL(normalized)
        serverURLText = normalized
        await signOut()
    }

    func signOut() async {
        await realtime.stop()
        refreshTask?.cancel()
        sessionStore.clearSession()
        isAuthenticated = false
        currentUser = nil
        currentProfile = nil
        dashboard = nil
        zones = []
        sensors = []
        sensorEvents = []
        auditMessages = []
        users = []
        realtimeState = .disconnected
    }

    // MARK: - Real-Time Stream

    private func startRealtime(baseURL: URL, token: String) async {
        await realtime.start(
            baseURL: baseURL,
            token: token,
            onStateChange: { [weak self] state in
                await MainActor.run {
                    self?.realtimeState = state
                }
            },
            onEvent: { [weak self] event in
                await MainActor.run {
                    self?.handleRealtimeEvent(event)
                }
            }
        )
    }

    private func handleRealtimeEvent(_ event: RealtimeEvent) {
        switch event {
        case .connected:
            scheduleDebouncedRefresh()
        case .armStatusChanged(let status):
            if let existing = dashboard {
                dashboard = existing.withArmCommand(status)
            }
            if !status.isPending {
                scheduleDebouncedRefresh()
            }
        case .dashboardUpdated, .sensorEventCreated, .sensorEventAcknowledged,
             .sirenStateChanged, .sensorUpserted, .zoneUpdated, .mqttStatusChanged:
            scheduleDebouncedRefresh()
        case .unknown:
            break
        }
    }

    private func scheduleDebouncedRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            await self?.refreshDashboardAndDevices()
        }
    }

    // MARK: - Refreshers

    func refreshAll() async {
        isRefreshing = true
        defer { isRefreshing = false }
        await refreshDashboardAndDevices()
        await refreshActivityLog()
        if isAdmin {
            await refreshUsers()
        }
    }

    func refreshDashboardAndDevices() async {
        do {
            async let dashTask = api.fetchDashboard()
            async let zonesTask = api.fetchZones()
            async let sensorsTask = api.fetchSensors()
            let (dash, z, s) = try await (dashTask, zonesTask, sensorsTask)
            self.dashboard = dash
            self.zones = z
            self.sensors = s
            self.lastError = nil
        } catch {
            handleAPIError(error)
        }
    }

    func refreshActivityLog(messageType: MessageType? = nil) async {
        do {
            async let evTask = api.fetchEvents(includeAcknowledged: true, limit: 80)
            async let msgTask = api.fetchMessages(limit: 100, offset: 0, type: messageType)
            let (ev, msgs) = try await (evTask, msgTask)
            self.sensorEvents = ev
            self.auditMessages = msgs
        } catch {
            handleAPIError(error)
        }
    }

    func refreshUsers() async {
        guard isAdmin else { return }
        do {
            self.users = try await api.fetchUsers()
        } catch {
            handleAPIError(error)
        }
    }

    // MARK: - Arm / Disarm & Events

    func armStay() async {
        isArmActionBusy = true
        defer { isArmActionBusy = false }
        do {
            _ = try await api.armStay()
            await refreshDashboardAndDevices()
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func armAway() async {
        isArmActionBusy = true
        defer { isArmActionBusy = false }
        do {
            _ = try await api.armAway()
            await refreshDashboardAndDevices()
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func armCustom(zoneIds: [UUID], sensorIds: [UUID]) async throws {
        _ = try await api.armCustom(ArmCustomRequest(zoneIds: zoneIds, sensorIds: sensorIds))
        await refreshDashboardAndDevices()
    }

    func disarm() async {
        isArmActionBusy = true
        defer { isArmActionBusy = false }
        do {
            _ = try await api.disarm()
            await refreshDashboardAndDevices()
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func dismissArmBanner() async {
        do {
            _ = try await api.dismissArmBanner()
            await refreshDashboardAndDevices()
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func acknowledgeEvent(id: UUID) async {
        do {
            _ = try await api.acknowledgeEvent(id: id)
            await refreshDashboardAndDevices()
            await refreshActivityLog()
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func clearAllEvents() async {
        do {
            _ = try await api.clearAllEvents()
            await refreshDashboardAndDevices()
            await refreshActivityLog()
            showBanner("All active sensor notices cleared.", isError: false)
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    // MARK: - Zones

    func createZone(_ req: CreateZoneRequest) async throws {
        _ = try await api.createZone(req)
        await refreshDashboardAndDevices()
    }

    func updateZone(id: UUID, _ req: UpdateZoneRequest) async throws {
        _ = try await api.updateZone(id: id, req)
        await refreshDashboardAndDevices()
    }

    func deleteZone(id: UUID) async {
        do {
            try await api.deleteZone(id: id)
            await refreshDashboardAndDevices()
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func setZoneSensors(zone: ZoneDTO, desiredSensorIds: Set<UUID>) async throws {
        let current = Set(zone.sensorIds)
        for toAdd in desiredSensorIds.subtracting(current) {
            _ = try await api.attachSensor(zoneId: zone.id, sensorId: toAdd)
        }
        for toRemove in current.subtracting(desiredSensorIds) {
            try await api.detachSensor(zoneId: zone.id, sensorId: toRemove)
        }
        await refreshDashboardAndDevices()
    }

    // MARK: - Sensors & Auto Config

    func createSensor(_ req: CreateSensorRequest) async throws {
        _ = try await api.createSensor(req)
        await refreshDashboardAndDevices()
    }

    func updateSensor(id: UUID, _ req: UpdateSensorRequest) async throws {
        _ = try await api.updateSensor(id: id, req)
        await refreshDashboardAndDevices()
    }

    func deleteSensor(id: UUID) async {
        do {
            try await api.deleteSensor(id: id)
            await refreshDashboardAndDevices()
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func startAutoConfigure() async {
        do {
            let disc = try await api.startAutoConfigure()
            await refreshDashboardAndDevices()
            if let reqId = disc.requestId {
                showBanner("Auto Configuration broadcast sent (requestId: \(reqId.uuidString.prefix(8))…).", isError: false)
            }
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    // MARK: - Users (Admin)

    func createUser(_ req: CreateUserRequest) async throws {
        _ = try await api.createUser(req)
        await refreshUsers()
    }

    func updateUserRole(id: UUID, role: TenantRole) async {
        do {
            _ = try await api.updateUserRole(id: id, role: role)
            await refreshUsers()
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func toggleUserStatus(user: UserSummary) async {
        let next = user.isEnabled ? "disabled" : "enabled"
        do {
            _ = try await api.updateUserStatus(id: user.id, status: next)
            await refreshUsers()
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func resetUserPassword(id: UUID, password: String) async throws {
        _ = try await api.resetUserPassword(id: id, password: password)
    }

    // MARK: - Profile & Own Password

    func saveProfile(_ profile: ProfileDTO) async throws {
        if currentProfile == nil {
            try await api.createProfile(profile)
        } else {
            try await api.updateProfile(profile)
        }
        let me = try await api.fetchMe()
        currentUser = me.user
        currentProfile = me.profile
    }

    func changeOwnPassword(currentPassword: String, newPassword: String) async throws {
        _ = try await api.changeOwnPassword(currentPassword: currentPassword, newPassword: newPassword)
    }

    // MARK: - Helpers

    func showBanner(_ message: String, isError: Bool) {
        bannerMessage = message
        bannerIsError = isError
    }

    func clearBanner() {
        bannerMessage = nil
    }

    private func handleAPIError(_ error: Error) {
        if case APIError.unauthorized = error {
            Task { await signOut() }
        } else {
            lastError = error.localizedDescription
        }
    }
}
