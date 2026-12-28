import Foundation
import Testing
@testable import WanakaSecurityKit

@Suite("WanakaSecurityKit Tests")
struct WanakaSecurityKitTests {
    @Test("Normalize server URLs and construct WebSocket URL")
    func urlNormalizationAndWebSocket() throws {
        let lan = try WanakaDateCoding.normalizeBaseURL("wanaka.local:8000/")
        #expect(lan.absoluteString == "http://wanaka.local:8000")

        let ws = try #require(WanakaDateCoding.makeWebSocketURL(baseURL: lan, token: "abc.123"))
        #expect(ws.absoluteString == "ws://wanaka.local:8000/api/wanaka/ws?token=abc.123")

        let secure = try WanakaDateCoding.normalizeBaseURL("https://security.example.com/")
        let wss = try #require(WanakaDateCoding.makeWebSocketURL(baseURL: secure, token: "tok"))
        #expect(wss.absoluteString == "wss://security.example.com/api/wanaka/ws?token=tok")
    }

    @Test("Decode DashboardResponse with fractional-second timestamps")
    func decodeDashboardResponse() throws {
        let json = """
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
              "createdAt": "2026-12-28T13:00:00.000000Z"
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
          "armCommand": {
            "state": "IDLE"
          },
          "activeEvents": [
            {
              "id": "44444444-4444-4444-4444-444444444444",
              "sensorId": "22222222-2222-2222-2222-222222222222",
              "hardwareSensorId": "33333333-3333-3333-3333-333333333333",
              "sensorName": "Front Door",
              "sensorLocation": "Entrance",
              "eventTopic": "ALERT",
              "severity": "CRITICAL",
              "content": "Front door forced open",
              "sirenFired": true,
              "acknowledged": false,
              "acknowledgedAt": null,
              "createdAt": "2026-12-28T14:01:02.500000Z"
            }
          ],
          "sirenActive": true,
          "stayPreview": {
            "zoneCount": 1,
            "sensorCount": 1,
            "zoneIds": ["11111111-1111-1111-1111-111111111111"],
            "sensorIds": ["22222222-2222-2222-2222-222222222222"]
          },
          "awayPreview": {
            "zoneCount": 1,
            "sensorCount": 1,
            "zoneIds": ["11111111-1111-1111-1111-111111111111"],
            "sensorIds": ["22222222-2222-2222-2222-222222222222"]
          },
          "discovery": {
            "active": false
          },
          "mqttConnected": true,
          "counts": {
            "zones": 1,
            "sensors": 1,
            "activeAlerts": 1,
            "activeWarnings": 0,
            "activeFailures": 0,
            "criticalEvents": 1,
            "warningEvents": 0
          }
        }
        """

        let decoder = WanakaDateCoding.makeDecoder()
        let dash = try decoder.decode(DashboardResponse.self, from: Data(json.utf8))
        #expect(dash.isArmed == true)
        #expect(dash.mode == .stay)
        #expect(dash.sirenActive == true)
        #expect(dash.mqttConnected == true)
        #expect(dash.activeEvents.count == 1)
        #expect(dash.activeEvents[0].severity == .critical)
        #expect(dash.armedSensors[0].displayName == "Front Door")
    }

    @Test("Decode tagged RealtimeEvent payloads from Rust WebSocket")
    func decodeRealtimeEvents() throws {
        let decoder = WanakaDateCoding.makeDecoder()

        let connectedJSON = #"{"type":"connected","serverTime":"2026-12-28T14:00:00.123456Z","mqttConnected":true}"#
        let ev1 = try decoder.decode(RealtimeEvent.self, from: Data(connectedJSON.utf8))
        if case let .connected(_, mqtt) = ev1 {
            #expect(mqtt == true)
        } else {
            Issue.record("Expected .connected event")
        }

        let dashJSON = #"{"type":"dashboard_updated","isArmed":true,"mode":"AWAY","activeAlerts":1,"activeWarnings":0,"activeFailures":0,"sirenActive":true}"#
        let ev2 = try decoder.decode(RealtimeEvent.self, from: Data(dashJSON.utf8))
        if case let .dashboardUpdated(armed, mode, alerts, _, _, siren) = ev2 {
            #expect(armed == true)
            #expect(mode == .away)
            #expect(alerts == 1)
            #expect(siren == true)
        } else {
            Issue.record("Expected .dashboardUpdated event")
        }

        let mqttJSON = #"{"type":"mqtt_status_changed","connected":false}"#
        let ev3 = try decoder.decode(RealtimeEvent.self, from: Data(mqttJSON.utf8))
        #expect(ev3 == .mqttStatusChanged(connected: false))
    }

    @Test("Decode legacy ERROR messageType in AuditMessageDTO")
    func decodeErrorMessageType() throws {
        let json = """
        {
          "messageId": "55555555-5555-5555-5555-555555555555",
          "messageContent": "Sensor fault",
          "messageDate": 1798466400,
          "messageType": "ERROR",
          "createdAt": "2026-12-28T14:00:00Z"
        }
        """
        let msg = try WanakaDateCoding.makeDecoder().decode(AuditMessageDTO.self, from: Data(json.utf8))
        #expect(msg.messageType == .error)
        #expect(msg.messageContent == "Sensor fault")
    }
}
