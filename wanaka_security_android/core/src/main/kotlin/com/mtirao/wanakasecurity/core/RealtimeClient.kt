package com.mtirao.wanakasecurity.core

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import java.util.concurrent.TimeUnit
import kotlin.math.min

enum class RealtimeConnectionState {
    DISCONNECTED,
    CONNECTING,
    CONNECTED
}

/**
 * Reconnecting OkHttp WebSocket client for `/api/wanaka/ws?token=<jwt>`
 * with 1s -> 30s exponential backoff. Uses non-blocking coroutine suspension on Dispatchers.IO.
 */
class RealtimeClient(
    private val httpClient: OkHttpClient = OkHttpClient.Builder()
        .pingInterval(25, TimeUnit.SECONDS)
        .readTimeout(0, TimeUnit.MILLISECONDS)
        .build(),
    private val json: Json = Json { ignoreUnknownKeys = true; isLenient = true }
) {
    private var job: Job? = null
    @Volatile
    private var activeSocket: WebSocket? = null

    fun start(
        scope: CoroutineScope,
        baseUrl: String,
        token: String,
        onStateChange: (RealtimeConnectionState) -> Unit,
        onEvent: (RealtimeEvent) -> Unit,
        onError: (String) -> Unit = {}
    ) {
        stop()
        val wsUrl = runCatching { WanakaUrlUtil.makeWebSocketUrl(baseUrl, token) }
            .onFailure { onError("Invalid WS URL: ${it.message}") }
            .getOrNull() ?: return

        job = scope.launch(Dispatchers.IO) {
            var backoffSec = 1L
            while (isActive) {
                onStateChange(RealtimeConnectionState.CONNECTING)
                val closedSignal = CompletableDeferred<Unit>()
                var openedSuccessfully = false

                val request = Request.Builder()
                    .url(wsUrl)
                    .header("Authorization", "Bearer $token")
                    .build()
                val ws = httpClient.newWebSocket(
                    request,
                    object : WebSocketListener() {
                        override fun onOpen(webSocket: WebSocket, response: Response) {
                            openedSuccessfully = true
                            backoffSec = 1L
                            onStateChange(RealtimeConnectionState.CONNECTED)
                        }

                        override fun onMessage(webSocket: WebSocket, text: String) {
                            val event = RealtimeEvent.parse(json, text) ?: return
                            if (event is RealtimeEvent.Connected) {
                                onStateChange(RealtimeConnectionState.CONNECTED)
                            }
                            onEvent(event)
                        }

                        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                            webSocket.close(1000, null)
                        }

                        override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                            onError("WS closed ($code): $reason")
                            closedSignal.complete(Unit)
                        }

                        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                            onError("WS failure (${response?.code}): ${t::class.simpleName}: ${t.message}")
                            closedSignal.complete(Unit)
                        }
                    }
                )
                activeSocket = ws

                try {
                    closedSignal.await()
                } finally {
                    ws.cancel()
                    activeSocket = null
                    onStateChange(RealtimeConnectionState.DISCONNECTED)
                }

                if (!isActive) break
                delay(backoffSec * 1000L)
                backoffSec = if (openedSuccessfully) 1L else min(30L, backoffSec * 2)
            }
        }
    }

    fun stop() {
        job?.cancel()
        job = null
        activeSocket?.close(1000, "Client stopped")
        activeSocket = null
    }
}
