package com.mtirao.wanakasecurity.core

import kotlinx.serialization.json.Json
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertIs
import kotlin.test.assertTrue

class CoreModelsAndUrlTest {
    private val json = Json {
        ignoreUnknownKeys = true
        isLenient = true
    }

    @Test
    fun normalizesServerUrlsAndBuildsWebSocketUrls() {
        assertEquals("http://wanaka.local:8000", WanakaUrlUtil.normalizeBaseUrl("wanaka.local:8000/"))
        assertEquals(
            "ws://wanaka.local:8000/api/wanaka/ws?token=abc.123",
            WanakaUrlUtil.makeWebSocketUrl("wanaka.local:8000", "abc.123")
        )
        assertEquals(
            "wss://security.example.com/api/wanaka/ws?token=tok",
            WanakaUrlUtil.makeWebSocketUrl("https://security.example.com/", "tok")
        )
    }

    @Test
    fun decodesDashboardResponseFromRustBackend() {
        val payload = """
            {
              "isArmed": true,
              "mode": "STAY",
              "armedSince": "2026-12-28T14:00:00.123456Z",
              "armedZones": [
                {
                  "id": "11111111-1111-1111-1111-111111111111",
                  "name": "Perimeter",
                  "state": "ENABLED",
                  "armStay": true,
                  "armAway": true,
                  "sensorIds": ["22222222-2222-2222-2222-222222222222"],
                  "createdAt": "2026-12-28T13:00:00Z"
                }
              ],
              "armedSensors": [
                {
                  "id": "22222222-2222-2222-2222-222222222222",
                  "sensorId": "33333333-3333-3333-3333-333333333333",
                  "name": "Front Door",
                  "type": "DOOR",
                  "location": "Entrance",
                  "status": "ACTIVE",
                  "armStay": true,
                  "armAway": true,
                  "zoneIds": ["11111111-1111-1111-1111-111111111111"],
                  "createdAt": "2026-12-28T13:00:00Z"
                }
              ],
              "armCommand": { "state": "IDLE" },
              "activeEvents": [
                {
                  "id": "44444444-4444-4444-4444-444444444444",
                  "sensorName": "Front Door",
                  "sensorLocation": "Entrance",
                  "eventTopic": "ALERT",
                  "severity": "CRITICAL",
                  "content": "Front door forced open",
                  "sirenFired": true,
                  "acknowledged": false,
                  "createdAt": "2026-12-28T14:01:02Z"
                }
              ],
              "sirenActive": true,
              "stayPreview": { "zoneCount": 1, "sensorCount": 1, "zoneIds": [], "sensorIds": [] },
              "awayPreview": { "zoneCount": 1, "sensorCount": 1, "zoneIds": [], "sensorIds": [] },
              "discovery": { "active": false },
              "mqttConnected": true,
              "counts": {
                "zones": 1, "sensors": 1,
                "activeAlerts": 1, "activeWarnings": 0, "activeFailures": 0,
                "criticalEvents": 1, "warningEvents": 0
              }
            }
        """.trimIndent()

        val dash = json.decodeFromString(DashboardResponse.serializer(), payload)
        assertTrue(dash.isArmed)
        assertEquals(ActivityContent.STAY, dash.mode)
        assertTrue(dash.sirenActive)
        assertEquals(1, dash.activeEvents.size)
        assertEquals(SensorEventSeverity.CRITICAL, dash.activeEvents[0].severity)
        assertEquals("Front Door", dash.armedSensors[0].displayName)
    }

    @Test
    fun parsesTaggedRealtimeEvents() {
        val connected = RealtimeEvent.parse(
            json,
            """{"type":"connected","serverTime":"2026-12-28T14:00:00Z","mqttConnected":true}"""
        )
        assertIs<RealtimeEvent.Connected>(connected)
        assertTrue(connected.mqttConnected)

        val dashUpdated = RealtimeEvent.parse(
            json,
            """{"type":"dashboard_updated","isArmed":true,"mode":"AWAY","activeAlerts":2,"activeWarnings":1,"activeFailures":0,"sirenActive":true}"""
        )
        assertIs<RealtimeEvent.DashboardUpdated>(dashUpdated)
        assertEquals(ActivityContent.AWAY, dashUpdated.mode)
        assertEquals(2, dashUpdated.activeAlerts)

        val mqtt = RealtimeEvent.parse(json, """{"type":"mqtt_status_changed","connected":false}""")
        assertEquals(RealtimeEvent.MqttStatusChanged(false), mqtt)
    }
}
