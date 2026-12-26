module Main where

import Test.Hspec
import IHP.Prelude
import qualified Data.Aeson as Aeson
import qualified Data.ByteString.Base64 as Base64
import qualified Data.Text.Encoding as TextEncoding
import qualified Data.UUID as UUID
import Generated.Types
import Application.Security.Jwt
import Application.Api.Models
import Application.Mqtt.Subscriber
    ( MqttSensorAck (..)
    , MqttSensorEvent (..)
    , MqttSensorRegistration (..)
    , isArmCommandBroadcast
    , isDiscoveryBroadcast
    , isSirenCommandBroadcast
    , parseSensorAck
    , parseSensorEvent
    , parseSensorRegistration
    , topicToMessageType
    )

main :: IO ()
main = hspec do
    describe "JWT Authentication" do
        it "creates and verifies a valid HS256 JWT token" do
            let secret = "test-secret-key"
            let userId = "29722c1f-1920-4327-9368-626790ca64b6"
            res <- createJwtToken secret userId
            case res of
                Left err -> expectationFailure (cs err)
                Right tokenResp -> do
                    tokenResp.tokenType `shouldBe` "JWT"
                    decoded <- decodeJwtToken secret tokenResp.accessToken
                    fmap (.user) decoded `shouldBe` Just userId

        it "rejects a token signed with a different secret" do
            res <- createJwtToken "secret-a" "29722c1f-1920-4327-9368-626790ca64b6"
            case res of
                Left err -> expectationFailure (cs err)
                Right tokenResp -> do
                    decoded <- decodeJwtToken "secret-b" tokenResp.accessToken
                    decoded `shouldBe` Nothing

        it "extracts Bearer tokens and Basic Auth credentials" do
            extractBearerToken "Bearer abc.def.ghi" `shouldBe` "abc.def.ghi"
            let basicHeader = "Basic " <> Base64.encode (TextEncoding.encodeUtf8 "mtirao:s3cr3t")
            extractBasicAuthHeader basicHeader `shouldBe` Just ("mtirao", "s3cr3t")

    describe "API JSON Codecs" do
        it "decodes legacy activity JSON payloads" do
            let decoded = Aeson.decode "{\"activityContent\":\"AWAY\"}" :: Maybe ActivityPayload
            fmap (.activityContent) decoded `shouldBe` Just ActivityAway

        it "decodes legacy message JSON payloads including ERROR -> MessageFail" do
            let raw = "{\"messageContent\":\"Door opened\",\"messageDate\":123456,\"messageType\":\"ERROR\"}"
            let decoded = Aeson.decode raw :: Maybe MessagePayload
            fmap (.messageType) decoded `shouldBe` Just MessageFail

        it "decodes sensor JSON payload with physical sensorId UUID and SIREN type" do
            let raw = "{\"status\":\"ACTIVE\",\"type\":\"SIREN\",\"location\":\"Hallway Ceiling\",\"sensorId\":\"550e8400-e29b-41d4-a716-446655440000\"}"
            let decoded = Aeson.decode raw :: Maybe SensorPayload
            fmap (.physicalSensorId) decoded `shouldBe` Just (UUID.fromText "550e8400-e29b-41d4-a716-446655440000")
            fmap (.sensorType) decoded `shouldBe` Just SensorSiren

        it "maps Mosquitto MQTT topics to MessageType" do
            topicToMessageType "alert" `shouldBe` MessageAlert
            topicToMessageType "fail" `shouldBe` MessageFail
            topicToMessageType "warn" `shouldBe` MessageWarn
            topicToMessageType "info" `shouldBe` MessageInfo
            topicToMessageType "unknown" `shouldBe` MessageInfo

        it "parses ESP32-C6 auto-registration JSON with requestId and rejects missing requestId or discovery broadcasts" do
            let reqId = "c3f1c8d4-1b2a-4c3d-8e5f-112233445566"
            let discoveryJson = "{\"action\":\"discover\",\"requestId\":\"" <> reqId <> "\",\"timestamp\":1798303700}"
            isDiscoveryBroadcast discoveryJson `shouldBe` True
            parseSensorRegistration discoveryJson `shouldBe` Nothing

            -- Missing requestId must be rejected
            let missingReqIdJson = "{\"action\":\"register\",\"id\":\"550e8400-e29b-41d4-a716-446655440099\",\"name\":\"Kitchen Window\",\"type\":\"window\",\"location\":\"Kitchen\"}"
            parseSensorRegistration missingReqIdJson `shouldBe` Nothing

            -- Valid registration with matching requestId
            let regJson = "{\"action\":\"register\",\"requestId\":\"" <> reqId <> "\",\"id\":\"550e8400-e29b-41d4-a716-446655440099\",\"name\":\"Kitchen Window\",\"type\":\"window\",\"location\":\"Kitchen\"}"
            isDiscoveryBroadcast regJson `shouldBe` False
            case parseSensorRegistration regJson of
                Nothing -> expectationFailure "Expected valid MqttSensorRegistration"
                Just reg -> do
                    UUID.toText reg.regRequestId `shouldBe` reqId
                    reg.regName `shouldBe` "Kitchen Window"
                    reg.regType `shouldBe` SensorWindow
                    reg.regLocation `shouldBe` "Kitchen"
                    UUID.toText reg.regSensorId `shouldBe` "550e8400-e29b-41d4-a716-446655440099"

        it "parses ESP32-C6 arm/disarm ACK messages (ok and error) and distinguishes arm broadcasts" do
            let reqId = "c3f1c8d4-1b2a-4c3d-8e5f-112233445566"
            let armBroadcast = "{\"action\":\"arm\",\"mode\":\"STAY\",\"requestId\":\"" <> reqId <> "\",\"sensors\":[\"550e8400-e29b-41d4-a716-446655440099\"],\"timestamp\":1798314500}"
            isArmCommandBroadcast armBroadcast `shouldBe` True
            parseSensorAck armBroadcast `shouldBe` Nothing

            let okAck = "{\"action\":\"ack\",\"requestId\":\"" <> reqId <> "\",\"id\":\"550e8400-e29b-41d4-a716-446655440099\",\"status\":\"ok\"}"
            case parseSensorAck okAck of
                Nothing -> expectationFailure "Expected valid ok ACK"
                Just ack -> do
                    UUID.toText ack.ackRequestId `shouldBe` reqId
                    ack.ackOk `shouldBe` True

            let errAck = "{\"action\":\"ack\",\"requestId\":\"" <> reqId <> "\",\"id\":\"550e8400-e29b-41d4-a716-446655440099\",\"status\":\"error\",\"error\":\"Battery low\"}"
            case parseSensorAck errAck of
                Nothing -> expectationFailure "Expected valid error ACK"
                Just ack -> do
                    ack.ackOk `shouldBe` False
                    ack.ackError `shouldBe` Just "Battery low"

        it "parses ESP32-C6 alert/warn/fail sensor event JSON and detects outbound Siren broadcasts" do
            let sensorUuid = "550e8400-e29b-41d4-a716-446655440099"
            let alertJson = "{\"id\":\"" <> sensorUuid <> "\",\"message\":\"Front door forced open\"}"
            case parseSensorEvent alertJson of
                Nothing -> expectationFailure "Expected valid MqttSensorEvent"
                Just ev -> do
                    UUID.toText ev.evtSensorId `shouldBe` sensorUuid
                    ev.evtMessage `shouldBe` Just "Front door forced open"

            let warnAliasJson = "{\"sensorId\":\"" <> sensorUuid <> "\",\"msg\":\"Battery low (12%)\"}"
            case parseSensorEvent warnAliasJson of
                Nothing -> expectationFailure "Expected valid MqttSensorEvent with aliases"
                Just ev -> do
                    UUID.toText ev.evtSensorId `shouldBe` sensorUuid
                    ev.evtMessage `shouldBe` Just "Battery low (12%)"

            parseSensorEvent "plain text legacy alert" `shouldBe` Nothing

            let fireCmd = "{\"action\":\"fire\",\"sirens\":[\"" <> sensorUuid <> "\"],\"timestamp\":1798315000}"
            let silenceCmd = "{\"action\":\"silence\",\"sirens\":[\"" <> sensorUuid <> "\"],\"timestamp\":1798315060}"
            isSirenCommandBroadcast fireCmd `shouldBe` True
            isSirenCommandBroadcast silenceCmd `shouldBe` True
            isSirenCommandBroadcast alertJson `shouldBe` False
            parseSensorRegistration fireCmd `shouldBe` Nothing
