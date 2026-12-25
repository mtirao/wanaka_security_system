module Application.Mqtt.Subscriber
    ( startMqttSubscriber
    , handleMqttMessage
    , isSystemArmed
    , topicToMessageType
    , defaultBrokerUri
    ) where

import IHP.Prelude
import IHP.ModelSupport
import IHP.QueryBuilder (query, orderByDesc)
import IHP.Fetch (fetch)
import Generated.Types
import Application.Api.Models (isArmedActivityContent)
import Control.Concurrent (ThreadId, forkIO, threadDelay)
import Control.Exception (SomeException, try)
import qualified Data.ByteString.Lazy as LBS
import qualified Data.Text.Encoding as TextEncoding
import qualified Network.MQTT.Client as MQTT
import qualified Network.MQTT.Topic as Topic
import Network.URI (URI, parseURI)
import System.Environment (lookupEnv)

defaultBrokerUri :: String
defaultBrokerUri = "mqtt://localhost:1883"

-- | Maps incoming Mosquitto topics from ESP32-C6 sensors to PostgreSQL MessageType.
topicToMessageType :: Text -> MessageType
topicToMessageType = \case
    "alert" -> MessageAlert
    "fail" -> MessageFail
    "warn" -> MessageWarn
    "info" -> MessageInfo
    _ -> MessageInfo

-- | Checks whether the security system currently has any armed activity state.
isSystemArmed :: (?modelContext :: ModelContext) => IO Bool
isSystemArmed = do
    activities <- query @Activity |> orderByDesc #createdAt |> fetch
    pure (any (\a -> isArmedActivityContent a.content) activities)

-- | Persists an incoming ESP32-C6 MQTT message and evaluates armed-alert status.
handleMqttMessage :: (?modelContext :: ModelContext) => Text -> Text -> IO (Message, Bool)
handleMqttMessage topicName payloadText = do
    let msgType = topicToMessageType topicName
    saved <- newRecord @Message
        |> set #content payloadText
        |> set #messageType msgType
        |> createRecord
    armed <- isSystemArmed
    let alertTriggered = armed && msgType == MessageAlert
    when alertTriggered do
        putStrLn ("[MQTT] ALERT triggered while system is armed: " <> payloadText)
    pure (saved, alertTriggered)

-- | Spawns a supervised background thread subscribing to the Mosquitto MQTT broker.
-- Automatically retries with backoff if the broker is temporarily unavailable (e.g. Raspberry Pi boot/restart).
startMqttSubscriber :: ModelContext -> IO ThreadId
startMqttSubscriber modelContext =
    forkIO $ connectLoop modelContext 1
  where
    connectLoop :: ModelContext -> Int -> IO ()
    connectLoop ctx retrySeconds = do
        brokerUriStr <- fromMaybe defaultBrokerUri <$> lookupEnv "MQTT_BROKER_URI"
        case parseURI brokerUriStr of
            Nothing ->
                putStrLn ("[MQTT] Invalid MQTT_BROKER_URI: " <> cs brokerUriStr <> " — MQTT subscriber disabled.")
            Just uri -> do
                result <- try @SomeException (runClient ctx uri)
                case result of
                    Right () ->
                        putStrLn "[MQTT] Broker connection closed cleanly. Reconnecting..."
                    Left err ->
                        putStrLn ("[MQTT] Connection error (" <> cs brokerUriStr <> "): " <> tshow err)
                let delaySec = min 30 retrySeconds
                putStrLn ("[MQTT] Reconnecting in " <> tshow delaySec <> "s...")
                threadDelay (delaySec * 1_000_000)
                connectLoop ctx (min 30 (retrySeconds * 2))

    runClient :: ModelContext -> URI -> IO ()
    runClient ctx uri = do
        let ?modelContext = ctx
        putStrLn ("[MQTT] Connecting to Mosquitto broker at " <> tshow uri)
        let onMessage _ topic payload _props = do
                let topicName = Topic.unTopic topic
                let payloadText = TextEncoding.decodeUtf8 (LBS.toStrict payload)
                res <- try @SomeException (handleMqttMessage topicName payloadText)
                case res of
                    Left err ->
                        putStrLn ("[MQTT] Failed to store message from topic '" <> topicName <> "': " <> tshow err)
                    Right (saved, triggered) ->
                        putStrLn ("[MQTT] Stored message " <> tshow saved.id <> " (topic=" <> topicName <> ", alertTriggered=" <> tshow triggered <> ")")
        mc <- MQTT.connectURI MQTT.mqttConfig { MQTT._msgCB = MQTT.SimpleCallback onMessage } uri
        subRes <- MQTT.subscribe mc
            [ ("alert", MQTT.subOptions)
            , ("fail", MQTT.subOptions)
            , ("info", MQTT.subOptions)
            , ("warn", MQTT.subOptions)
            ]
            []
        putStrLn ("[MQTT] Subscribed to ESP32-C6 topics: " <> tshow subRes)
        MQTT.waitForClient mc
