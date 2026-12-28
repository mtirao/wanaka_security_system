package com.mtirao.wanakasecurity.core

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.DeserializationStrategy
import kotlinx.serialization.SerializationStrategy
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException
import java.net.URLEncoder
import java.util.concurrent.TimeUnit

sealed class ApiException(message: String) : Exception(message) {
    class InvalidServerUrl(raw: String) : ApiException("Invalid server URL: $raw")
    class Unauthorized(msg: String) : ApiException(msg.ifBlank { "Session expired. Please sign in again." })
    class Forbidden(msg: String) : ApiException(msg.ifBlank { "You do not have permission for this action." })
    class NotFound(msg: String) : ApiException(msg.ifBlank { "Resource not found." })
    class ServerError(val code: Int, msg: String) : ApiException(msg)
    class Network(msg: String) : ApiException("Connection error: $msg")
}

object WanakaUrlUtil {
    fun normalizeBaseUrl(raw: String): String {
        var trimmed = raw.trim().trimEnd('/')
        if (trimmed.isEmpty()) throw ApiException.InvalidServerUrl(raw)
        if (!trimmed.contains("://")) {
            trimmed = "http://$trimmed"
        }
        val parsed = trimmed.toHttpUrlOrNull() ?: throw ApiException.InvalidServerUrl(raw)
        if (parsed.scheme != "http" && parsed.scheme != "https") {
            throw ApiException.InvalidServerUrl(raw)
        }
        return trimmed
    }

    fun makeWebSocketUrl(baseUrl: String, token: String): String {
        val normalized = normalizeBaseUrl(baseUrl)
        val wsBase = when {
            normalized.startsWith("https://") -> "wss://" + normalized.removePrefix("https://")
            normalized.startsWith("http://") -> "ws://" + normalized.removePrefix("http://")
            else -> throw ApiException.InvalidServerUrl(baseUrl)
        }
        val encodedToken = URLEncoder.encode(token, "UTF-8")
        return "$wsBase/api/wanaka/ws?token=$encodedToken"
    }
}

class ApiClient(
    baseUrl: String,
    @Volatile var token: String? = null,
    private val httpClient: OkHttpClient = defaultOkHttpClient()
) {
    @Volatile
    var baseUrl: String = WanakaUrlUtil.normalizeBaseUrl(baseUrl)
        private set

    val json: Json = Json {
        ignoreUnknownKeys = true
        encodeDefaults = true
        isLenient = true
    }

    fun updateServerUrl(raw: String) {
        baseUrl = WanakaUrlUtil.normalizeBaseUrl(raw)
    }

    // MARK: - Health & Auth

    suspend fun checkHealth(): HealthResponse =
        execute("GET", "/api/wanaka/health", requiresAuth = false, responseSerializer = HealthResponse.serializer())

    suspend fun login(username: String, password: String): LoginResponse {
        val resp = executeWithBody(
            method = "POST",
            path = "/api/wanaka/accounts/login",
            body = LoginRequest(username.trim(), password),
            bodySerializer = LoginRequest.serializer(),
            responseSerializer = LoginResponse.serializer(),
            requiresAuth = false
        )
        token = resp.accesstoken
        return resp
    }

    suspend fun fetchMe(): MeResponse =
        execute("GET", "/api/wanaka/accounts/me", responseSerializer = MeResponse.serializer())

    suspend fun changeOwnPassword(currentPassword: String, newPassword: String): SuccessMessageResponse =
        executeWithBody(
            method = "POST",
            path = "/api/wanaka/accounts/password",
            body = ChangeOwnPasswordRequest(currentPassword, newPassword),
            bodySerializer = ChangeOwnPasswordRequest.serializer(),
            responseSerializer = SuccessMessageResponse.serializer()
        )

    // MARK: - Profile

    suspend fun createProfile(profile: ProfileDto) =
        executeNoContent("POST", "/api/wanaka/profile", profile, ProfileDto.serializer())

    suspend fun updateProfile(profile: ProfileDto) =
        executeNoContent("PUT", "/api/wanaka/profile", profile, ProfileDto.serializer())

    // MARK: - Dashboard, Arming & Events

    suspend fun fetchDashboard(): DashboardResponse =
        execute("GET", "/api/wanaka/dashboard", responseSerializer = DashboardResponse.serializer())

    suspend fun armStay(): ArmStatusResponse =
        execute("POST", "/api/wanaka/arm/stay", responseSerializer = ArmStatusResponse.serializer())

    suspend fun armAway(): ArmStatusResponse =
        execute("POST", "/api/wanaka/arm/away", responseSerializer = ArmStatusResponse.serializer())

    suspend fun armCustom(req: ArmCustomRequest): ArmStatusResponse =
        executeWithBody(
            method = "POST",
            path = "/api/wanaka/arm/custom",
            body = req,
            bodySerializer = ArmCustomRequest.serializer(),
            responseSerializer = ArmStatusResponse.serializer()
        )

    suspend fun disarm(): ArmStatusResponse =
        execute("POST", "/api/wanaka/disarm", responseSerializer = ArmStatusResponse.serializer())

    suspend fun dismissArmBanner(): ArmStatusResponse =
        execute("POST", "/api/wanaka/arm/dismiss", responseSerializer = ArmStatusResponse.serializer())

    suspend fun fetchEvents(includeAcknowledged: Boolean = false, limit: Int = 80): List<SensorEventDto> =
        execute(
            method = "GET",
            path = "/api/wanaka/events?includeAcknowledged=$includeAcknowledged&limit=$limit",
            responseSerializer = ListSerializer(SensorEventDto.serializer())
        )

    suspend fun acknowledgeEvent(id: String): SuccessMessageResponse =
        execute("POST", "/api/wanaka/events/$id/acknowledge", responseSerializer = SuccessMessageResponse.serializer())

    suspend fun clearAllEvents(): SuccessMessageResponse =
        execute("POST", "/api/wanaka/events/clear-all", responseSerializer = SuccessMessageResponse.serializer())

    // MARK: - Zones

    suspend fun fetchZones(): List<ZoneDto> =
        execute("GET", "/api/wanaka/zone", responseSerializer = ListSerializer(ZoneDto.serializer()))

    suspend fun createZone(req: CreateZoneRequest): CreatedIdResponse =
        executeWithBody("POST", "/api/wanaka/zone", req, CreateZoneRequest.serializer(), CreatedIdResponse.serializer())

    suspend fun updateZone(id: String, req: UpdateZoneRequest): ZoneDto =
        executeWithBody("PATCH", "/api/wanaka/zone/$id", req, UpdateZoneRequest.serializer(), ZoneDto.serializer())

    suspend fun deleteZone(id: String) =
        executeNoContent("DELETE", "/api/wanaka/zone/$id")

    suspend fun attachSensor(zoneId: String, sensorId: String): SuccessMessageResponse =
        execute("POST", "/api/wanaka/zone/$zoneId/sensors/$sensorId", responseSerializer = SuccessMessageResponse.serializer())

    suspend fun detachSensor(zoneId: String, sensorId: String) =
        executeNoContent("DELETE", "/api/wanaka/zone/$zoneId/sensors/$sensorId")

    // MARK: - Sensors & Auto Configuration

    suspend fun fetchSensors(): List<SensorDto> =
        execute("GET", "/api/wanaka/sensor", responseSerializer = ListSerializer(SensorDto.serializer()))

    suspend fun createSensor(req: CreateSensorRequest): CreatedIdResponse =
        executeWithBody("POST", "/api/wanaka/sensor", req, CreateSensorRequest.serializer(), CreatedIdResponse.serializer())

    suspend fun updateSensor(id: String, req: UpdateSensorRequest): SensorDto =
        executeWithBody("PATCH", "/api/wanaka/sensor/$id", req, UpdateSensorRequest.serializer(), SensorDto.serializer())

    suspend fun deleteSensor(id: String) =
        executeNoContent("DELETE", "/api/wanaka/sensor/$id")

    suspend fun startAutoConfigure(): DiscoveryStatusDto =
        execute("POST", "/api/wanaka/sensor/auto-configure", responseSerializer = DiscoveryStatusDto.serializer())

    // MARK: - Audit Messages

    suspend fun fetchMessages(limit: Int = 100, offset: Int = 0, type: MessageType? = null): List<AuditMessageDto> {
        val typeQuery = type?.let { "&type=${it.name}" }.orEmpty()
        return execute(
            method = "GET",
            path = "/api/wanaka/message?limit=$limit&offset=$offset$typeQuery",
            responseSerializer = ListSerializer(AuditMessageDto.serializer())
        )
    }

    // MARK: - Users (Admin)

    suspend fun fetchUsers(): List<UserSummary> =
        execute("GET", "/api/wanaka/users", responseSerializer = ListSerializer(UserSummary.serializer()))

    suspend fun createUser(req: CreateUserRequest): UserSummary =
        executeWithBody("POST", "/api/wanaka/users", req, CreateUserRequest.serializer(), UserSummary.serializer())

    suspend fun updateUserRole(id: String, role: TenantRole): UserSummary =
        executeWithBody(
            "PATCH",
            "/api/wanaka/users/$id/role",
            UpdateUserRoleRequest(role),
            UpdateUserRoleRequest.serializer(),
            UserSummary.serializer()
        )

    suspend fun updateUserStatus(id: String, status: String): UserSummary =
        executeWithBody(
            "PATCH",
            "/api/wanaka/users/$id/status",
            UpdateUserStatusRequest(status),
            UpdateUserStatusRequest.serializer(),
            UserSummary.serializer()
        )

    suspend fun resetUserPassword(id: String, password: String): SuccessMessageResponse =
        executeWithBody(
            "POST",
            "/api/wanaka/users/$id/password",
            ResetPasswordRequest(password),
            ResetPasswordRequest.serializer(),
            SuccessMessageResponse.serializer()
        )

    // MARK: - Plumbing

    private suspend fun <T> execute(
        method: String,
        path: String,
        requiresAuth: Boolean = true,
        responseSerializer: DeserializationStrategy<T>
    ): T {
        val rawBody = performRequest(method, path, null, requiresAuth)
        return json.decodeFromString(responseSerializer, rawBody)
    }

    private suspend fun <B, T> executeWithBody(
        method: String,
        path: String,
        body: B,
        bodySerializer: SerializationStrategy<B>,
        responseSerializer: DeserializationStrategy<T>,
        requiresAuth: Boolean = true
    ): T {
        val payload = json.encodeToString(bodySerializer, body)
        val rawBody = performRequest(method, path, payload, requiresAuth)
        return json.decodeFromString(responseSerializer, rawBody)
    }

    private suspend fun executeNoContent(
        method: String,
        path: String,
        requiresAuth: Boolean = true
    ) {
        performRequest(method, path, null, requiresAuth)
    }

    private suspend fun <B> executeNoContent(
        method: String,
        path: String,
        body: B,
        bodySerializer: SerializationStrategy<B>,
        requiresAuth: Boolean = true
    ) {
        val payload = json.encodeToString(bodySerializer, body)
        performRequest(method, path, payload, requiresAuth)
    }

    private suspend fun performRequest(
        method: String,
        path: String,
        jsonBody: String?,
        requiresAuth: Boolean
    ): String = withContext(Dispatchers.IO) {
        val builder = Request.Builder()
            .url(baseUrl + path)
            .header("Accept", "application/json")

        if (requiresAuth) {
            val jwt = token?.takeIf { it.isNotBlank() }
                ?: throw ApiException.Unauthorized("Please sign in to continue.")
            builder.header("Authorization", "Bearer $jwt")
        }

        val mediaType = "application/json; charset=utf-8".toMediaType()
        val requestBody = when {
            jsonBody != null -> jsonBody.toRequestBody(mediaType)
            method == "POST" || method == "PUT" || method == "PATCH" -> ByteArray(0).toRequestBody(null)
            else -> null
        }
        builder.method(method, requestBody)

        val response = try {
            httpClient.newCall(builder.build()).execute()
        } catch (e: IOException) {
            throw ApiException.Network(e.message ?: "Unable to reach server")
        }

        response.use { resp ->
            val bodyString = resp.body?.string().orEmpty()
            if (!resp.isSuccessful) {
                val errMsg = runCatching {
                    json.decodeFromString(ErrorEnvelope.serializer(), bodyString).error
                }.getOrElse { resp.message.ifBlank { "HTTP ${resp.code}" } }
                when (resp.code) {
                    401 -> throw ApiException.Unauthorized(errMsg)
                    403 -> throw ApiException.Forbidden(errMsg)
                    404 -> throw ApiException.NotFound(errMsg)
                    else -> throw ApiException.ServerError(resp.code, errMsg)
                }
            }
            bodyString
        }
    }

    companion object {
        fun defaultOkHttpClient(): OkHttpClient = OkHttpClient.Builder()
            .connectTimeout(10, TimeUnit.SECONDS)
            .readTimeout(15, TimeUnit.SECONDS)
            .writeTimeout(15, TimeUnit.SECONDS)
            .pingInterval(25, TimeUnit.SECONDS)
            .build()
    }
}
