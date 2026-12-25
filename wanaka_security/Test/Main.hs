module Main where

import Test.Hspec
import IHP.Prelude
import qualified Data.Aeson as Aeson
import qualified Data.ByteString.Base64 as Base64
import qualified Data.Text.Encoding as TextEncoding
import Generated.Types
import Application.Security.Jwt
import Application.Api.Models
import Application.Mqtt.Subscriber (topicToMessageType)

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

        it "maps Mosquitto MQTT topics to MessageType" do
            topicToMessageType "alert" `shouldBe` MessageAlert
            topicToMessageType "fail" `shouldBe` MessageFail
            topicToMessageType "warn" `shouldBe` MessageWarn
            topicToMessageType "info" `shouldBe` MessageInfo
            topicToMessageType "unknown" `shouldBe` MessageInfo
