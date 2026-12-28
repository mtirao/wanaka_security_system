package com.mtirao.wanakasecurity.state

import android.app.Application
import android.util.Log
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.mtirao.wanakasecurity.core.ApiClient
import com.mtirao.wanakasecurity.core.ApiException
import com.mtirao.wanakasecurity.core.ArmCustomRequest
import com.mtirao.wanakasecurity.core.AuditMessageDto
import com.mtirao.wanakasecurity.core.CreateSensorRequest
import com.mtirao.wanakasecurity.core.CreateUserRequest
import com.mtirao.wanakasecurity.core.CreateZoneRequest
import com.mtirao.wanakasecurity.core.DashboardResponse
import com.mtirao.wanakasecurity.core.HealthResponse
import com.mtirao.wanakasecurity.core.MessageType
import com.mtirao.wanakasecurity.core.ProfileDto
import com.mtirao.wanakasecurity.core.RealtimeClient
import com.mtirao.wanakasecurity.core.RealtimeConnectionState
import com.mtirao.wanakasecurity.core.RealtimeEvent
import com.mtirao.wanakasecurity.core.SensorDto
import com.mtirao.wanakasecurity.core.SensorEventDto
import com.mtirao.wanakasecurity.core.TenantRole
import com.mtirao.wanakasecurity.core.UpdateSensorRequest
import com.mtirao.wanakasecurity.core.UpdateZoneRequest
import com.mtirao.wanakasecurity.core.UserSummary
import com.mtirao.wanakasecurity.core.WanakaUrlUtil
import com.mtirao.wanakasecurity.core.ZoneDto
import com.mtirao.wanakasecurity.data.SavedSession
import com.mtirao.wanakasecurity.data.SessionStore
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

data class AppUiState(
    val serverUrl: String = SessionStore.DEFAULT_SERVER_URL,
    val isRestoringSession: Boolean = true,
    val isAuthenticated: Boolean = false,
    val currentUser: UserSummary? = null,
    val currentProfile: ProfileDto? = null,
    val realtimeState: RealtimeConnectionState = RealtimeConnectionState.DISCONNECTED,
    val dashboard: DashboardResponse? = null,
    val zones: List<ZoneDto> = emptyList(),
    val sensors: List<SensorDto> = emptyList(),
    val sensorEvents: List<SensorEventDto> = emptyList(),
    val auditMessages: List<AuditMessageDto> = emptyList(),
    val users: List<UserSummary> = emptyList(),
    val isRefreshing: Boolean = false,
    val isArmBusy: Boolean = false,
    val bannerMessage: String? = null,
    val bannerIsSuccess: Boolean = false,
    val lastError: String? = null
) {
    val canOperate: Boolean get() = currentUser?.role?.canOperate == true
    val isAdmin: Boolean get() = currentUser?.role?.isAdmin == true
}

class AppViewModel(application: Application) : AndroidViewModel(application) {
    private val sessionStore = SessionStore(application)
    private var api: ApiClient
    private val realtime = RealtimeClient()
    private var debounceJob: Job? = null

    private val _uiState = MutableStateFlow(
        AppUiState(serverUrl = sessionStore.loadSession()?.serverUrl ?: sessionStore.loadLastServerUrl())
    )
    val uiState: StateFlow<AppUiState> = _uiState.asStateFlow()

    init {
        val initialUrl = _uiState.value.serverUrl
        val safeUrl = runCatching { WanakaUrlUtil.normalizeBaseUrl(initialUrl) }
            .getOrDefault(SessionStore.DEFAULT_SERVER_URL)
        api = ApiClient(safeUrl)
        restoreSession()
    }

    override fun onCleared() {
        realtime.stop()
        super.onCleared()
    }

    private fun restoreSession() {
        viewModelScope.launch {
            val saved = sessionStore.loadSession()
            if (saved == null) {
                _uiState.update { it.copy(isRestoringSession = false) }
                return@launch
            }
            val normalized = runCatching { WanakaUrlUtil.normalizeBaseUrl(saved.serverUrl) }.getOrNull()
            if (normalized == null) {
                _uiState.update { it.copy(isRestoringSession = false) }
                return@launch
            }

            api = ApiClient(normalized, saved.token)
            try {
                val me = api.fetchMe()
                _uiState.update {
                    it.copy(
                        serverUrl = normalized,
                        isRestoringSession = false,
                        isAuthenticated = true,
                        currentUser = me.user,
                        currentProfile = me.profile
                    )
                }
                refreshAll()
                startRealtime(normalized, saved.token)
            } catch (e: Exception) {
                if (e is ApiException.Unauthorized) {
                    sessionStore.clearSession()
                }
                _uiState.update {
                    it.copy(
                        isRestoringSession = false,
                        isAuthenticated = false,
                        currentUser = null
                    )
                }
            }
        }
    }

    suspend fun testConnection(rawUrl: String): HealthResponse {
        val normalized = WanakaUrlUtil.normalizeBaseUrl(rawUrl)
        return ApiClient(normalized).checkHealth()
    }

    suspend fun signIn(rawServerUrl: String, username: String, password: String) {
        val normalized = WanakaUrlUtil.normalizeBaseUrl(rawServerUrl)
        val client = ApiClient(normalized)
        val login = client.login(username.trim(), password)
        api = client

        sessionStore.saveSession(
            SavedSession(
                token = login.accesstoken,
                username = login.user.username,
                serverUrl = normalized
            )
        )

        val me = runCatching { client.fetchMe() }.getOrNull()
        _uiState.update {
            it.copy(
                serverUrl = normalized,
                isAuthenticated = true,
                currentUser = me?.user ?: login.user,
                currentProfile = me?.profile,
                lastError = null
            )
        }
        refreshAll()
        startRealtime(normalized, login.accesstoken)
    }

    fun signOut() {
        realtime.stop()
        debounceJob?.cancel()
        sessionStore.clearSession()
        val lastUrl = _uiState.value.serverUrl
        _uiState.value = AppUiState(
            serverUrl = lastUrl,
            isRestoringSession = false,
            isAuthenticated = false
        )
    }

    private fun startRealtime(baseUrl: String, token: String) {
        realtime.start(
            scope = viewModelScope,
            baseUrl = baseUrl,
            token = token,
            onStateChange = { st ->
                _uiState.update { it.copy(realtimeState = st) }
            },
            onEvent = { ev ->
                handleRealtimeEvent(ev)
            },
            onError = { msg ->
                Log.w("WanakaRealtime", msg)
            }
        )
    }

    private fun handleRealtimeEvent(event: RealtimeEvent) {
        when (event) {
            is RealtimeEvent.ArmStatusChanged -> {
                _uiState.update { state ->
                    state.copy(dashboard = state.dashboard?.copy(armCommand = event.status))
                }
                if (!event.status.isPending) {
                    scheduleDebouncedRefresh()
                }
            }
            is RealtimeEvent.Unknown -> Unit
            else -> scheduleDebouncedRefresh()
        }
    }

    private fun scheduleDebouncedRefresh() {
        debounceJob?.cancel()
        debounceJob = viewModelScope.launch {
            delay(200)
            refreshDashboardAndDevices()
        }
    }

    fun refreshAll() {
        viewModelScope.launch {
            _uiState.update { it.copy(isRefreshing = true) }
            try {
                refreshDashboardAndDevices()
                refreshActivityLog()
                if (_uiState.value.isAdmin) {
                    refreshUsers()
                }
            } finally {
                _uiState.update { it.copy(isRefreshing = false) }
            }
        }
    }

    suspend fun refreshDashboardAndDevices() {
        try {
            coroutineScope {
                val dashDeferred = async { api.fetchDashboard() }
                val zonesDeferred = async { api.fetchZones() }
                val sensorsDeferred = async { api.fetchSensors() }
                val dash = dashDeferred.await()
                val zones = zonesDeferred.await()
                val sensors = sensorsDeferred.await()
                _uiState.update {
                    it.copy(
                        dashboard = dash,
                        zones = zones,
                        sensors = sensors,
                        lastError = null
                    )
                }
            }
        } catch (e: Exception) {
            handleApiError(e)
        }
    }

    fun loadActivityLog(messageType: MessageType? = null) {
        viewModelScope.launch {
            refreshActivityLog(messageType)
        }
    }

    private suspend fun refreshActivityLog(messageType: MessageType? = null) {
        try {
            coroutineScope {
                val evDeferred = async { api.fetchEvents(includeAcknowledged = true, limit = 80) }
                val msgDeferred = async { api.fetchMessages(limit = 100, offset = 0, type = messageType) }
                _uiState.update {
                    it.copy(
                        sensorEvents = evDeferred.await(),
                        auditMessages = msgDeferred.await()
                    )
                }
            }
        } catch (e: Exception) {
            handleApiError(e)
        }
    }

    fun loadUsers() {
        viewModelScope.launch { refreshUsers() }
    }

    private suspend fun refreshUsers() {
        if (!_uiState.value.isAdmin) return
        try {
            val users = api.fetchUsers()
            _uiState.update { it.copy(users = users) }
        } catch (e: Exception) {
            handleApiError(e)
        }
    }

    // MARK: - Arm / Disarm & Events

    fun armStay() = runArmAction { api.armStay() }
    fun armAway() = runArmAction { api.armAway() }
    fun disarm() = runArmAction { api.disarm() }

    suspend fun armCustom(zoneIds: List<String>, sensorIds: List<String>) {
        api.armCustom(ArmCustomRequest(zoneIds, sensorIds))
        refreshDashboardAndDevices()
    }

    fun dismissArmBanner() {
        viewModelScope.launch {
            try {
                api.dismissArmBanner()
                refreshDashboardAndDevices()
            } catch (e: Exception) {
                showBanner(e.message ?: "Failed to dismiss", isSuccess = false)
            }
        }
    }

    fun acknowledgeEvent(id: String) {
        viewModelScope.launch {
            try {
                api.acknowledgeEvent(id)
                refreshDashboardAndDevices()
                refreshActivityLog()
            } catch (e: Exception) {
                showBanner(e.message ?: "Failed to acknowledge event", isSuccess = false)
            }
        }
    }

    fun clearAllEvents() {
        viewModelScope.launch {
            try {
                api.clearAllEvents()
                refreshDashboardAndDevices()
                refreshActivityLog()
                showBanner("All active sensor notices cleared.", isSuccess = true)
            } catch (e: Exception) {
                showBanner(e.message ?: "Failed to clear notices", isSuccess = false)
            }
        }
    }

    private fun runArmAction(block: suspend () -> Unit) {
        viewModelScope.launch {
            _uiState.update { it.copy(isArmBusy = true) }
            try {
                block()
                refreshDashboardAndDevices()
            } catch (e: Exception) {
                showBanner(e.message ?: "Alarm command failed", isSuccess = false)
            } finally {
                _uiState.update { it.copy(isArmBusy = false) }
            }
        }
    }

    // MARK: - Zones

    suspend fun createZone(req: CreateZoneRequest) {
        api.createZone(req)
        refreshDashboardAndDevices()
    }

    suspend fun updateZone(id: String, req: UpdateZoneRequest, desiredSensors: Set<String>?, currentSensors: Set<String>) {
        api.updateZone(id, req)
        if (desiredSensors != null) {
            for (add in desiredSensors - currentSensors) {
                api.attachSensor(id, add)
            }
            for (rem in currentSensors - desiredSensors) {
                api.detachSensor(id, rem)
            }
        }
        refreshDashboardAndDevices()
    }

    fun deleteZone(id: String) {
        viewModelScope.launch {
            try {
                api.deleteZone(id)
                refreshDashboardAndDevices()
            } catch (e: Exception) {
                showBanner(e.message ?: "Failed to delete zone", isSuccess = false)
            }
        }
    }

    // MARK: - Sensors & Auto Config

    suspend fun createSensor(req: CreateSensorRequest) {
        api.createSensor(req)
        refreshDashboardAndDevices()
    }

    suspend fun updateSensor(id: String, req: UpdateSensorRequest) {
        api.updateSensor(id, req)
        refreshDashboardAndDevices()
    }

    fun deleteSensor(id: String) {
        viewModelScope.launch {
            try {
                api.deleteSensor(id)
                refreshDashboardAndDevices()
            } catch (e: Exception) {
                showBanner(e.message ?: "Failed to delete sensor", isSuccess = false)
            }
        }
    }

    fun startAutoConfigure() {
        viewModelScope.launch {
            try {
                val disc = api.startAutoConfigure()
                refreshDashboardAndDevices()
                val shortId = disc.requestId?.take(8).orEmpty()
                showBanner("Auto Configuration broadcast sent (requestId: $shortId…).", isSuccess = true)
            } catch (e: Exception) {
                showBanner(e.message ?: "Auto Configuration failed", isSuccess = false)
            }
        }
    }

    // MARK: - Users (Admin)

    suspend fun createUser(req: CreateUserRequest) {
        api.createUser(req)
        refreshUsers()
    }

    fun updateUserRole(id: String, role: TenantRole) {
        viewModelScope.launch {
            try {
                api.updateUserRole(id, role)
                refreshUsers()
            } catch (e: Exception) {
                showBanner(e.message ?: "Failed to update role", isSuccess = false)
            }
        }
    }

    fun toggleUserStatus(user: UserSummary) {
        viewModelScope.launch {
            val next = if (user.isEnabled) "disabled" else "enabled"
            try {
                api.updateUserStatus(user.id, next)
                refreshUsers()
            } catch (e: Exception) {
                showBanner(e.message ?: "Failed to update user status", isSuccess = false)
            }
        }
    }

    suspend fun resetUserPassword(id: String, password: String) {
        api.resetUserPassword(id, password)
    }

    // MARK: - Profile & Password

    suspend fun saveProfile(profile: ProfileDto) {
        if (_uiState.value.currentProfile == null) {
            api.createProfile(profile)
        } else {
            api.updateProfile(profile)
        }
        val me = api.fetchMe()
        _uiState.update { it.copy(currentUser = me.user, currentProfile = me.profile) }
    }

    suspend fun changeOwnPassword(currentPassword: String, newPassword: String) {
        api.changeOwnPassword(currentPassword, newPassword)
    }

    fun showBanner(message: String, isSuccess: Boolean) {
        _uiState.update { it.copy(bannerMessage = message, bannerIsSuccess = isSuccess) }
    }

    fun clearBanner() {
        _uiState.update { it.copy(bannerMessage = null) }
    }

    private fun handleApiError(e: Exception) {
        if (e is ApiException.Unauthorized) {
            signOut()
        } else {
            _uiState.update { it.copy(lastError = e.message ?: "Unexpected error") }
        }
    }
}
