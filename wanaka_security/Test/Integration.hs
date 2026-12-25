module Main where

import Test.Hspec
import IHP.Prelude
import IHP.ModelSupport
import IHP.QueryBuilder (query, filterWhere)
import IHP.Fetch (fetch)
import IHP.AuthSupport.Authentication (hashPassword, verifyPassword)
import Generated.Types
import System.Environment (lookupEnv)
import System.Process (callProcess, readProcess)
import qualified Data.Text as Text
import Application.Mqtt.Subscriber (handleMqttMessage, isSystemArmed)

ensureSchemaLoaded :: String -> IO ()
ensureSchemaLoaded dbUrl = do
    existing <- Text.strip . cs <$> readProcess "psql" [dbUrl, "-tA", "-c", "SELECT coalesce(to_regclass('public.zones')::text, '');"] ""
    when (Text.null existing) do
        callProcess "psql" [dbUrl, "-v", "ON_ERROR_STOP=1", "-c", "CREATE EXTENSION IF NOT EXISTS \"uuid-ossp\";"]
        callProcess "psql" [dbUrl, "-v", "ON_ERROR_STOP=1", "-f", "Application/Schema.sql"]

main :: IO ()
main = do
    databaseUrlStr <- lookupEnv "DATABASE_URL" >>= \case
        Just url -> pure url
        Nothing -> error "DATABASE_URL not set. Run `devenv up` first or use `nix flake check`."
    ensureSchemaLoaded databaseUrlStr
    withModelContext (cs databaseUrlStr) noopLogger \modelContext -> do
        let ?modelContext = modelContext
        hspec do
            describe "Wanaka Security PostgreSQL Integration" do
                it "creates tenants with hashed passwords and linked profiles" do
                    hashed <- hashPassword "s3cr3t-password"
                    tenant <- newRecord @Tenant
                        |> set #username "integration_user"
                        |> set #passwordHash hashed
                        |> set #status "enabled"
                        |> createRecord
                    verifyPassword tenant "s3cr3t-password" `shouldBe` True
                    verifyPassword tenant "wrong-password" `shouldBe` False

                    profile <- newRecord @Profile
                        |> set #tenantId tenant.id
                        |> set #cellPhone "34675397563"
                        |> set #email "test@example.com"
                        |> set #firstName "John"
                        |> set #lastName "Doe"
                        |> createRecord
                    profile.tenantId `shouldBe` tenant.id

                it "creates zones, sensors, and zone-sensor relations" do
                    zone <- newRecord @Zone
                        |> set #name "Planta Baja"
                        |> set #state ZoneEnabled
                        |> createRecord
                    sensor <- newRecord @Sensor
                        |> set #sensorType SensorDoor
                        |> set #location "Front Door"
                        |> set #status SensorActive
                        |> createRecord
                    _ <- newRecord @ZoneSensor
                        |> set #zoneId zone.id
                        |> set #sensorId sensor.id
                        |> createRecord
                    relations <- query @ZoneSensor |> filterWhere (#zoneId, zone.id) |> fetch
                    length relations `shouldBe` 1

                it "triggers alert on MQTT alert topic only when system is armed" do
                    armedBefore <- isSystemArmed
                    armedBefore `shouldBe` False
                    (_, triggeredWhenDisarmed) <- handleMqttMessage "alert" "ESP32-C6 test while disarmed"
                    triggeredWhenDisarmed `shouldBe` False

                    _ <- newRecord @Activity
                        |> set #content ActivityAway
                        |> createRecord
                    armedAfter <- isSystemArmed
                    armedAfter `shouldBe` True
                    (savedMsg, triggeredWhenArmed) <- handleMqttMessage "alert" "ESP32-C6 front door opened"
                    triggeredWhenArmed `shouldBe` True
                    savedMsg.messageType `shouldBe` MessageAlert
