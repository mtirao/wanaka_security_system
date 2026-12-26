module Application.Mqtt.Subscriber
    ( MqttDiscoveryRequest (..)
    , MqttSensorRegistration (..)
    , MqttArmCommand (..)
    , MqttSensorAck (..)
    , MqttSensorEvent (..)
    , MqttSirenCommand (..)
    , CommandSensorTarget (..)
    , CommandState (..)
    , ArmCommandTracker (..)
    , startMqttSubscriber
    , publishSensorDiscovery
    , startArmCommand
    , startDisarmCommand
    , getArmCommandTracker
    , setArmCommandTracker
    , dismissArmCommandTracker
    , clearArmCommandTracker
    , forceExpireArmCommand
    , setActiveDiscoveryRequest
    , setActiveDiscoveryRequestWithExpiry
    , getActiveDiscoveryRequest
    , getActiveDiscoverySession
    , isValidDiscoveryRequest
    , clearActiveDiscoveryRequest
    , discoveryWindowSeconds
    , defaultArmTimeoutSeconds
    , handleMqttMessage
    , parseSensorRegistration
    , parseSensorAck
    , parseSensorEvent
    , isDiscoveryBroadcast
    , isArmCommandBroadcast
    , isSirenCommandBroadcast
    , resolveSirenTargets
    , publishSirenSilenceIfNeeded
    , upsertAutoRegisteredSensor
    , isSystemArmed
    , topicToMessageType
    , defaultBrokerUri
    ) where

import IHP.Prelude
import IHP.ModelSupport
import IHP.QueryBuilder (query, filterWhere, orderByDesc)
import IHP.Fetch (fetch, fetchOneOrNothing)
import Generated.Types
import Application.Api.Models
    ( activityContentToText
    , isArmedActivityContent
    , sensorTypeToText
    , textToSensorStatus
    , textToSensorType
    )
import Application.Security.Arming
    ( ArmedSnapshot (..)
    , defaultSensorArmStay
    , disarmSystem
    , fetchCurrentArmedSnapshot
    , hasActiveFiredSiren
    , persistArmedState
    )
import Control.Concurrent (ThreadId, forkIO, threadDelay)
import Control.Exception (SomeException, try)
import qualified Data.Aeson as Aeson
import qualified Data.Aeson.Types as AesonTypes
import Data.Aeson ((.:), (.:?), (.=))
import qualified Data.ByteString.Lazy as LBS
import Data.IORef (IORef, atomicModifyIORef', newIORef, readIORef, writeIORef)
import qualified Data.List as List
import qualified Data.Text as Text
import qualified Data.Text.Encoding as TextEncoding
import Data.Time.Clock (NominalDiffTime, UTCTime, addUTCTime, getCurrentTime)
import Data.Time.Clock.POSIX (utcTimeToPOSIXSeconds)
import Data.UUID (UUID)
import qualified Data.UUID as UUID
import qualified Data.UUID.V4 as UUIDV4
import qualified Network.MQTT.Client as MQTT
import qualified Network.MQTT.Topic as Topic
import Network.URI (URI, parseURI)
import System.Environment (lookupEnv)
import System.IO.Unsafe (unsafePerformIO)
import Text.Read (readMaybe)

defaultBrokerUri :: String
defaultBrokerUri = "mqtt://localhost:1883"

-- | How long a discovery requestId remains valid for multiple sensor responses (3 hours).
discoveryWindowSeconds :: NominalDiffTime
discoveryWindowSeconds = 3 * 3600

-- | Default maximum wait time for sensor arm/disarm confirmations (10 minutes).
-- Can be overridden via WANAKA_ARM_TIMEOUT_SECONDS (e.g. for fast testing).
defaultArmTimeoutSeconds :: Int
defaultArmTimeoutSeconds = 600

getArmTimeoutSeconds :: IO Int
getArmTimeoutSeconds = do
    mVal <- lookupEnv "WANAKA_ARM_TIMEOUT_SECONDS"
    pure $ case mVal >>= readMaybe of
        Just n | n > 0 -> n
        _ -> defaultArmTimeoutSeconds

{-# NOINLINE activeDiscoveryRef #-}
activeDiscoveryRef :: IORef (Maybe (UUID, UTCTime))
activeDiscoveryRef = unsafePerformIO (newIORef Nothing)

-- ---------------------------------------------------------------------------
-- Arm / Disarm Command & Sensor Acknowledgement State Machine
-- ---------------------------------------------------------------------------

data CommandSensorTarget = CommandSensorTarget
    { targetSensorDbId :: !(Id Sensor)
    , targetSensorUuid :: !UUID
    , targetSensorName :: !Text
    , targetSensorLocation :: !Text
    } deriving (Eq, Show)

data CommandState
    = CommandPending
    | CommandCompleted
    | CommandCompletedWithErrors
    deriving (Eq, Show)

data ArmCommandTracker = ArmCommandTracker
    { cmdRequestId :: !UUID
    , cmdMode :: !ActivityContent
    , cmdInitiatedBy :: !Tenant
    , cmdZoneIds :: ![Id Zone]
    , cmdTargets :: ![CommandSensorTarget]
    , cmdConfirmedUuids :: ![UUID]
    , cmdFailedSensors :: ![(UUID, Text)]
    , cmdStartedAt :: !UTCTime
    , cmdExpiresAt :: !UTCTime
    , cmdState :: !CommandState
    , cmdSummaryMessage :: !(Maybe Text)
    } deriving (Eq, Show)

{-# NOINLINE armCommandRef #-}
armCommandRef :: IORef (Maybe ArmCommandTracker)
armCommandRef = unsafePerformIO (newIORef Nothing)

getArmCommandTracker :: IO (Maybe ArmCommandTracker)
getArmCommandTracker = readIORef armCommandRef

setArmCommandTracker :: Maybe ArmCommandTracker -> IO ()
setArmCommandTracker = writeIORef armCommandRef

dismissArmCommandTracker :: IO ()
dismissArmCommandTracker =
    atomicModifyIORef' armCommandRef \case
        Just tr | tr.cmdState /= CommandPending -> (Nothing, ())
        other -> (other, ())

clearArmCommandTracker :: IO ()
clearArmCommandTracker = writeIORef armCommandRef Nothing

-- | Outbound arm/disarm command published to MQTT "info" topic.
data MqttArmCommand = MqttArmCommand
    { armCmdAction :: !Text          -- "arm" or "disarm"
    , armCmdMode :: !Text            -- "STAY", "AWAY", "CUSTOM", "DISARMED"
    , armCmdRequestId :: !UUID
    , armCmdSensors :: ![UUID]       -- physical sensor_id UUIDs involved
    , armCmdTimestamp :: !Int64      -- expiration Unix timestamp (now + 10 min)
    } deriving (Eq, Show)

instance Aeson.ToJSON MqttArmCommand where
    toJSON MqttArmCommand {..} =
        Aeson.object
            [ "action" .= armCmdAction
            , "mode" .= armCmdMode
            , "requestId" .= armCmdRequestId
            , "sensors" .= armCmdSensors
            , "timestamp" .= armCmdTimestamp
            ]

-- | Inbound confirmation from an ESP32-C6 sensor on MQTT "info" topic.
-- Example JSON:
--   { "action": "ack", "requestId": "<same-uuid>", "id": "<sensor-uuid>", "status": "ok" }
--   { "action": "ack", "requestId": "<same-uuid>", "id": "<sensor-uuid>", "status": "error", "error": "Jam detected" }
data MqttSensorAck = MqttSensorAck
    { ackRequestId :: !UUID
    , ackSensorId :: !UUID
    , ackOk :: !Bool
    , ackError :: !(Maybe Text)
    } deriving (Eq, Show)

instance Aeson.FromJSON MqttSensorAck where
    parseJSON = Aeson.withObject "MqttSensorAck" \v -> do
        rawAction <- v .: "action" :: AesonTypes.Parser Text
        when (Text.toLower (Text.strip rawAction) `notElem` ["ack", "confirm"]) $
            fail "Not a sensor acknowledgement message"
        reqId <- v .: "requestId"
        mId <- v .:? "id"
        mSensorId <- v .:? "sensorId"
        hwUuid <- case mId <|> mSensorId of
            Just u -> pure u
            Nothing -> fail "Missing required sensor UUID 'id' (or 'sensorId')"
        rawStatus <- fromMaybe "ok" <$> (v .:? "status" :: AesonTypes.Parser (Maybe Text))
        let stLower = Text.toLower (Text.strip rawStatus)
        isOk <- case stLower of
            "ok" -> pure True
            "success" -> pure True
            "confirmed" -> pure True
            "error" -> pure False
            "fail" -> pure False
            "failed" -> pure False
            _ -> fail ("Unknown ack status: " <> cs rawStatus)
        mErr <- v .:? "error"
        pure MqttSensorAck
            { ackRequestId = reqId
            , ackSensorId = hwUuid
            , ackOk = isOk
            , ackError = mErr
            }

parseSensorAck :: Text -> Maybe MqttSensorAck
parseSensorAck payloadText =
    Aeson.decode (LBS.fromStrict (TextEncoding.encodeUtf8 payloadText))

isArmCommandBroadcast :: Text -> Bool
isArmCommandBroadcast payloadText =
    case Aeson.decode (LBS.fromStrict (TextEncoding.encodeUtf8 payloadText)) :: Maybe Aeson.Object of
        Nothing -> False
        Just obj ->
            case AesonTypes.parseMaybe (Aeson.withObject "ArmCmdCheck" (\v -> v .:? "action" :: AesonTypes.Parser (Maybe Text))) (Aeson.Object obj) of
                Just (Just act) -> Text.toLower (Text.strip act) `elem` ["arm", "disarm"]
                _ -> False

sensorToTarget :: Sensor -> CommandSensorTarget
sensorToTarget s =
    CommandSensorTarget
        { targetSensorDbId = s.id
        , targetSensorUuid = s.sensorId
        , targetSensorName = if Text.null s.name then s.location else s.name
        , targetSensorLocation = s.location
        }

-- | Publishes an ARM command to MQTT "info" for all sensors involved in the selected zones/sensors,
-- waits asynchronously for confirmations (up to 10 min max), and finalizes the arm action.
startArmCommand
    :: (?modelContext :: ModelContext)
    => Tenant
    -> ActivityContent
    -> [Id Zone]
    -> [Sensor]
    -> IO (Either Text ArmCommandTracker)
startArmCommand tenant mode zoneIds targetSensors =
    startOperation tenant mode zoneIds targetSensors

-- | Publishes a DISARM command to MQTT "info" for all currently armed sensors,
-- silences any active Siren immediately, waits asynchronously for confirmations (up to 10 min max),
-- and finalizes disarming.
startDisarmCommand
    :: (?modelContext :: ModelContext)
    => Tenant
    -> [Sensor]
    -> IO (Either Text ArmCommandTracker)
startDisarmCommand tenant targetSensors = do
    publishSirenSilenceIfNeeded
    startOperation tenant ActivityDisarmed [] targetSensors

startOperation
    :: (?modelContext :: ModelContext)
    => Tenant
    -> ActivityContent
    -> [Id Zone]
    -> [Sensor]
    -> IO (Either Text ArmCommandTracker)
startOperation tenant mode zoneIds targetSensors = do
    let targets = map sensorToTarget (List.nubBy (\a b -> a.sensorId == b.sensorId) targetSensors)
    reqId <- UUIDV4.nextRandom
    now <- getCurrentTime
    timeoutSecs <- getArmTimeoutSeconds
    let expiresAt = addUTCTime (fromIntegral timeoutSecs) now
    let expiresAtUnix = floor (utcTimeToPOSIXSeconds expiresAt) :: Int64

    -- If there are no sensors to wait for, finalize immediately without pending spinner
    if null targets
        then do
            finalizeDbAction tenant mode zoneIds []
            let completedTracker = ArmCommandTracker
                    { cmdRequestId = reqId
                    , cmdMode = mode
                    , cmdInitiatedBy = tenant
                    , cmdZoneIds = zoneIds
                    , cmdTargets = []
                    , cmdConfirmedUuids = []
                    , cmdFailedSensors = []
                    , cmdStartedAt = now
                    , cmdExpiresAt = expiresAt
                    , cmdState = CommandCompleted
                    , cmdSummaryMessage = Just (operationVerb mode <> " completed (no sensors required confirmation).")
                    }
            writeIORef armCommandRef (Just completedTracker)
            pure (Right completedTracker)
        else do
            let pendingTracker = ArmCommandTracker
                    { cmdRequestId = reqId
                    , cmdMode = mode
                    , cmdInitiatedBy = tenant
                    , cmdZoneIds = zoneIds
                    , cmdTargets = targets
                    , cmdConfirmedUuids = []
                    , cmdFailedSensors = []
                    , cmdStartedAt = now
                    , cmdExpiresAt = expiresAt
                    , cmdState = CommandPending
                    , cmdSummaryMessage = Nothing
                    }
            writeIORef armCommandRef (Just pendingTracker)

            let cmdPayload = Aeson.encode MqttArmCommand
                    { armCmdAction = if mode == ActivityDisarmed then "disarm" else "arm"
                    , armCmdMode = activityContentToText mode
                    , armCmdRequestId = reqId
                    , armCmdSensors = map (.targetSensorUuid) targets
                    , armCmdTimestamp = expiresAtUnix
                    }

            pubRes <- publishRawToInfo cmdPayload
            case pubRes of
                Left err -> do
                    -- Still continue with arm/disarm action as requested, and report error on dashboard
                    let errSummary =
                            operationVerb mode <> " continued, but failed to publish MQTT command to sensors: " <> err
                    finalizeDbAction tenant mode zoneIds (map (.targetSensorDbId) targets)
                    _ <- newRecord @Message
                        |> set #content errSummary
                        |> set #messageType MessageFail
                        |> createRecord
                    let failedTracker = pendingTracker
                            { cmdState = CommandCompletedWithErrors
                            , cmdSummaryMessage = Just errSummary
                            }
                    writeIORef armCommandRef (Just failedTracker)
                    pure (Left errSummary)
                Right () -> do
                    -- Spawn background timeout watchdog (10 min max by default)
                    let ctx = ?modelContext
                    _ <- forkIO do
                        threadDelay (timeoutSecs * 1_000_000)
                        let ?modelContext = ctx
                        forceExpireArmCommand reqId
                    pure (Right pendingTracker)

publishRawToInfo :: LBS.ByteString -> IO (Either Text ())
publishRawToInfo payload = do
    brokerUriStr <- fromMaybe defaultBrokerUri <$> lookupEnv "MQTT_BROKER_URI"
    case parseURI brokerUriStr of
        Nothing ->
            pure (Left ("Invalid MQTT_BROKER_URI: " <> cs brokerUriStr))
        Just uri -> do
            res <- try @SomeException do
                mc <- MQTT.connectURI MQTT.mqttConfig uri
                MQTT.publish mc "info" payload False
                MQTT.normalDisconnect mc
            case res of
                Left err -> pure (Left (tshow err))
                Right () -> pure (Right ())

operationVerb :: ActivityContent -> Text
operationVerb = \case
    ActivityDisarmed -> "Disarm"
    mode -> "Arm " <> activityContentToText mode

finalizeDbAction :: (?modelContext :: ModelContext) => Tenant -> ActivityContent -> [Id Zone] -> [Id Sensor] -> IO ()
finalizeDbAction tenant mode zoneIds sensorIds =
    case mode of
        ActivityDisarmed -> do
            publishSirenSilenceIfNeeded
            _ <- disarmSystem tenant
            pure ()
        _ -> do
            _ <- persistArmedState tenant mode zoneIds sensorIds
            pure ()

-- | Processes an incoming sensor ACK and finalizes the pending arm/disarm operation once all sensors reply.
processSensorAck :: (?modelContext :: ModelContext) => MqttSensorAck -> IO (MessageType, Text)
processSensorAck ack = do
    outcome <- atomicModifyIORef' armCommandRef \case
        Just tr | tr.cmdState == CommandPending && tr.cmdRequestId == ack.ackRequestId ->
            let isTarget = any (\t -> t.targetSensorUuid == ack.ackSensorId) tr.cmdTargets
            in if not isTarget
                then (Just tr, Left ("Ignored ACK from non-targeted sensor " <> UUID.toText ack.ackSensorId))
                else
                    let confirmed' =
                            if ack.ackOk
                                then List.nub (tr.cmdConfirmedUuids <> [ack.ackSensorId])
                                else tr.cmdConfirmedUuids
                        failed' =
                            if ack.ackOk
                                then filter (\(u, _) -> u /= ack.ackSensorId) tr.cmdFailedSensors
                                else List.nubBy (\(a, _) (b, _) -> a == b)
                                    (tr.cmdFailedSensors <> [(ack.ackSensorId, fromMaybe "Sensor reported failure" ack.ackError)])
                        respondedCount = length confirmed' + length failed'
                        allResponded = respondedCount >= length tr.cmdTargets
                        updatedTr = tr
                            { cmdConfirmedUuids = confirmed'
                            , cmdFailedSensors = failed'
                            }
                    in if allResponded
                        then
                            let (finalState, summary) = buildFinalOutcome updatedTr False
                                finalTr = updatedTr
                                    { cmdState = finalState
                                    , cmdSummaryMessage = Just summary
                                    }
                            in (Just finalTr, Right (Just finalTr, ack, updatedTr))
                        else (Just updatedTr, Right (Nothing, ack, updatedTr))
        other ->
            (other, Left ("Ignored sensor ACK for inactive or mismatched requestId " <> UUID.toText ack.ackRequestId))

    case outcome of
        Left warnMsg -> do
            putStrLn ("[MQTT] " <> warnMsg)
            pure (MessageWarn, warnMsg)
        Right (mFinalized, receivedAck, currentTr) -> do
            let sensorLabel = lookupTargetName receivedAck.ackSensorId currentTr.cmdTargets
            let ackLog =
                    if receivedAck.ackOk
                        then "Sensor '" <> sensorLabel <> "' confirmed " <> operationVerb currentTr.cmdMode
                             <> " (requestId: " <> UUID.toText receivedAck.ackRequestId <> ")"
                        else "Sensor '" <> sensorLabel <> "' FAILED " <> operationVerb currentTr.cmdMode
                             <> ": " <> fromMaybe "unknown error" receivedAck.ackError
            putStrLn ("[MQTT] " <> ackLog)
            case mFinalized of
                Nothing ->
                    pure (if receivedAck.ackOk then MessageInfo else MessageFail, ackLog)
                Just finalTr -> do
                    finalizeDbAction
                        finalTr.cmdInitiatedBy
                        finalTr.cmdMode
                        finalTr.cmdZoneIds
                        (map (.targetSensorDbId) finalTr.cmdTargets)
                    let finalSummary = fromMaybe ackLog finalTr.cmdSummaryMessage
                    let finalType = if finalTr.cmdState == CommandCompleted then MessageInfo else MessageFail
                    putStrLn ("[MQTT] " <> finalSummary)
                    pure (finalType, finalSummary)

-- | Called by the timeout watchdog (or tests) if sensors fail to confirm within the 10-minute window.
-- Continues with the arm/disarm action and records a Dashboard error naming all unconfirmed sensors.
forceExpireArmCommand :: (?modelContext :: ModelContext) => UUID -> IO ()
forceExpireArmCommand reqId = do
    mExpired <- atomicModifyIORef' armCommandRef \case
        Just tr | tr.cmdState == CommandPending && tr.cmdRequestId == reqId ->
            let (finalState, summary) = buildFinalOutcome tr True
                finalTr = tr
                    { cmdState = finalState
                    , cmdSummaryMessage = Just summary
                    }
            in (Just finalTr, Just finalTr)
        other -> (other, Nothing)

    case mExpired of
        Nothing -> pure ()
        Just finalTr -> do
            finalizeDbAction
                finalTr.cmdInitiatedBy
                finalTr.cmdMode
                finalTr.cmdZoneIds
                (map (.targetSensorDbId) finalTr.cmdTargets)
            let summary = fromMaybe (operationVerb finalTr.cmdMode <> " timed out waiting for sensor feedback.") finalTr.cmdSummaryMessage
            let msgType = if finalTr.cmdState == CommandCompleted then MessageInfo else MessageFail
            _ <- newRecord @Message
                |> set #content summary
                |> set #messageType msgType
                |> createRecord
            putStrLn ("[MQTT] " <> summary)

buildFinalOutcome :: ArmCommandTracker -> Bool -> (CommandState, Text)
buildFinalOutcome tr timedOut =
    let respondedUuids = tr.cmdConfirmedUuids <> map fst tr.cmdFailedSensors
        missingTargets = filter (\t -> t.targetSensorUuid `notElem` respondedUuids) tr.cmdTargets
        failedDescriptions =
            map (\(u, reason) -> lookupTargetName u tr.cmdTargets <> " (" <> UUID.toText u <> "): " <> reason) tr.cmdFailedSensors
        missingDescriptions =
            map (\t -> t.targetSensorName <> " (" <> UUID.toText t.targetSensorUuid <> ")") missingTargets
    in if null tr.cmdFailedSensors && null missingTargets
        then
            ( CommandCompleted
            , operationVerb tr.cmdMode <> " completed successfully — all "
              <> tshow (length tr.cmdTargets) <> " sensor(s) confirmed."
            )
        else
            let parts =
                    (if null missingDescriptions
                        then []
                        else ["No confirmation received" <> (if timedOut then " before timeout" else "") <> " from: " <> Text.intercalate ", " missingDescriptions])
                    <> (if null failedDescriptions
                        then []
                        else ["Sensor error(s): " <> Text.intercalate "; " failedDescriptions])
                msg =
                    operationVerb tr.cmdMode <> " completed with errors ("
                    <> tshow (length tr.cmdConfirmedUuids) <> "/" <> tshow (length tr.cmdTargets)
                    <> " confirmed). " <> Text.intercalate ". " parts <> "."
            in (CommandCompletedWithErrors, msg)

lookupTargetName :: UUID -> [CommandSensorTarget] -> Text
lookupTargetName u targets =
    case List.find (\t -> t.targetSensorUuid == u) targets of
        Just t -> t.targetSensorName
        Nothing -> UUID.toText u

-- ---------------------------------------------------------------------------
-- Sensor Discovery & Auto-Registration (3-hour window)
-- ---------------------------------------------------------------------------

-- | Records the currently active discovery requestId (valid for 3 hours, allowing multiple sensors).
setActiveDiscoveryRequest :: UUID -> IO UTCTime
setActiveDiscoveryRequest reqId = do
    now <- getCurrentTime
    let expiresAt = addUTCTime discoveryWindowSeconds now
    setActiveDiscoveryRequestWithExpiry reqId expiresAt
    pure expiresAt

-- | Records a discovery requestId with an explicit expiration timestamp (also useful in tests).
setActiveDiscoveryRequestWithExpiry :: UUID -> UTCTime -> IO ()
setActiveDiscoveryRequestWithExpiry reqId expiresAt =
    writeIORef activeDiscoveryRef (Just (reqId, expiresAt))

-- | Returns the active discovery (requestId, expiresAt) if it has not expired.
getActiveDiscoverySession :: IO (Maybe (UUID, UTCTime))
getActiveDiscoverySession = do
    now <- getCurrentTime
    mActive <- readIORef activeDiscoveryRef
    case mActive of
        Just (reqId, expiresAt) | now <= expiresAt -> pure (Just (reqId, expiresAt))
        Just _ -> do
            writeIORef activeDiscoveryRef Nothing
            pure Nothing
        Nothing -> pure Nothing

-- | Returns the active discovery requestId if one exists and has not expired.
getActiveDiscoveryRequest :: IO (Maybe UUID)
getActiveDiscoveryRequest = fmap fst <$> getActiveDiscoverySession

-- | Checks whether a sensor response's requestId matches the active non-expired discovery session.
-- Does not consume the requestId, so multiple sensors in the house can register during the 3-hour window.
isValidDiscoveryRequest :: UUID -> IO Bool
isValidDiscoveryRequest candidate = do
    mActive <- getActiveDiscoveryRequest
    pure (mActive == Just candidate)

-- | Clears the active discovery session (useful in tests or manual cancellation).
clearActiveDiscoveryRequest :: IO ()
clearActiveDiscoveryRequest = writeIORef activeDiscoveryRef Nothing

-- | Outbound discovery payload published to the MQTT "info" topic.
-- ESP32-C6 sensors listening on "info" must echo back the same requestId.
data MqttDiscoveryRequest = MqttDiscoveryRequest
    { discoveryAction :: !Text
    , discoveryRequestId :: !UUID
    , discoveryTimestamp :: !Int64
    } deriving (Eq, Show)

instance Aeson.ToJSON MqttDiscoveryRequest where
    toJSON MqttDiscoveryRequest {..} =
        Aeson.object
            [ "action" .= discoveryAction
            , "requestId" .= discoveryRequestId
            , "timestamp" .= discoveryTimestamp
            ]

-- | Inbound auto-registration payload published by ESP32-C6 sensors to MQTT "info".
data MqttSensorRegistration = MqttSensorRegistration
    { regAction :: !(Maybe Text)
    , regRequestId :: !UUID
    , regSensorId :: !UUID
    , regName :: !Text
    , regType :: !SensorType
    , regLocation :: !Text
    , regStatus :: !(Maybe SensorStatus)
    } deriving (Eq, Show)

instance Aeson.FromJSON MqttSensorRegistration where
    parseJSON = Aeson.withObject "MqttSensorRegistration" \v -> do
        mAction <- v .:? "action"
        case fmap Text.toLower mAction of
            Just "discover" -> fail "Discovery broadcast is not a sensor registration"
            Just "arm" -> fail "Arm broadcast is not a sensor registration"
            Just "disarm" -> fail "Disarm broadcast is not a sensor registration"
            Just "ack" -> fail "Ack message is not a sensor registration"
            Just "confirm" -> fail "Confirm message is not a sensor registration"
            Just "fire" -> fail "Siren fire broadcast is not a sensor registration"
            Just "silence" -> fail "Siren silence broadcast is not a sensor registration"
            _ -> pure ()
        reqId <- v .: "requestId"
        mId <- v .:? "id"
        mSensorId <- v .:? "sensorId"
        hwUuid <- case mId <|> mSensorId of
            Just u -> pure u
            Nothing -> fail "Missing required UUID field 'id' (or 'sensorId')"
        rawType <- v .: "type"
        sType <- case textToSensorType (Text.toUpper (Text.strip rawType)) of
            Just t -> pure t
            Nothing -> fail ("Unknown sensor type: " <> cs rawType)
        rawName <- fromMaybe "" <$> v .:? "name"
        rawLocation <- v .: "location"
        let trimmedLoc = Text.strip rawLocation
        let trimmedName = Text.strip rawName
        when (Text.null trimmedLoc) (fail "Sensor location cannot be empty")
        mRawStatus <- v .:? "status"
        mStatus <- case mRawStatus of
            Nothing -> pure Nothing
            Just rawSt -> case textToSensorStatus (Text.toUpper (Text.strip rawSt)) of
                Just st -> pure (Just st)
                Nothing -> fail ("Unknown sensor status: " <> cs rawSt)
        pure MqttSensorRegistration
            { regAction = mAction
            , regRequestId = reqId
            , regSensorId = hwUuid
            , regName = if Text.null trimmedName then trimmedLoc else trimmedName
            , regType = sType
            , regLocation = trimmedLoc
            , regStatus = mStatus
            }

-- | Checks whether an incoming JSON text on "info" is our own outbound discovery broadcast.
isDiscoveryBroadcast :: Text -> Bool
isDiscoveryBroadcast payloadText =
    case Aeson.decode (LBS.fromStrict (TextEncoding.encodeUtf8 payloadText)) :: Maybe Aeson.Object of
        Nothing -> False
        Just obj ->
            case AesonTypes.parseMaybe (Aeson.withObject "DiscoveryCheck" (\v -> v .:? "action" :: AesonTypes.Parser (Maybe Text))) (Aeson.Object obj) of
                Just (Just act) -> Text.toLower (Text.strip act) == "discover"
                _ -> False

-- | Checks whether a JSON payload explicitly declares action = "register" (used to warn on malformed/missing requestId).
isRegisterActionPayload :: Text -> Bool
isRegisterActionPayload payloadText =
    case Aeson.decode (LBS.fromStrict (TextEncoding.encodeUtf8 payloadText)) :: Maybe Aeson.Object of
        Nothing -> False
        Just obj ->
            case AesonTypes.parseMaybe (Aeson.withObject "RegisterCheck" (\v -> v .:? "action" :: AesonTypes.Parser (Maybe Text))) (Aeson.Object obj) of
                Just (Just act) -> Text.toLower (Text.strip act) == "register"
                _ -> False

-- | Parses an ESP32-C6 sensor auto-registration JSON payload (requires matching requestId).
parseSensorRegistration :: Text -> Maybe MqttSensorRegistration
parseSensorRegistration payloadText =
    Aeson.decode (LBS.fromStrict (TextEncoding.encodeUtf8 payloadText))

-- | Publishes a JSON discovery broadcast to the Mosquitto "info" topic so ESP32-C6 sensors announce themselves.
-- The "timestamp" field is the Unix timestamp (UTC seconds) when this requestId expires (now + 3 hours).
publishSensorDiscovery :: IO (Either Text (UUID, Int64))
publishSensorDiscovery = do
    reqId <- UUIDV4.nextRandom
    expiresAt <- setActiveDiscoveryRequest reqId
    let expiresAtUnix = floor (utcTimeToPOSIXSeconds expiresAt) :: Int64
    let payload = Aeson.encode MqttDiscoveryRequest
            { discoveryAction = "discover"
            , discoveryRequestId = reqId
            , discoveryTimestamp = expiresAtUnix
            }
    res <- publishRawToInfo payload
    case res of
        Left err -> do
            clearActiveDiscoveryRequest
            pure (Left ("Could not publish to Mosquitto: " <> err))
        Right () ->
            pure (Right (reqId, expiresAtUnix))

-- | Idempotently inserts or updates a physical sensor by its hardware UUID (sensor_id).
upsertAutoRegisteredSensor :: (?modelContext :: ModelContext) => MqttSensorRegistration -> IO (Sensor, Bool)
upsertAutoRegisteredSensor reg = do
    existing <- query @Sensor |> filterWhere (#sensorId, reg.regSensorId) |> fetchOneOrNothing
    case existing of
        Just sensor -> do
            updated <- sensor
                |> set #name reg.regName
                |> set #sensorType reg.regType
                |> set #location reg.regLocation
                |> set #status (fromMaybe sensor.status reg.regStatus)
                |> updateRecord
            pure (updated, False)
        Nothing -> do
            created <- newRecord @Sensor
                |> set #sensorId reg.regSensorId
                |> set #name reg.regName
                |> set #sensorType reg.regType
                |> set #location reg.regLocation
                |> set #status (fromMaybe SensorActive reg.regStatus)
                |> set #armStay (defaultSensorArmStay reg.regType)
                |> set #armAway True
                |> createRecord
            pure (created, True)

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

-- ---------------------------------------------------------------------------
-- Inbound Sensor Events (alert / warn / fail) & Outbound Siren Commands
-- ---------------------------------------------------------------------------

-- | Inbound JSON payload from an ESP32-C6 sensor on "alert", "warn", or "fail".
-- Example: { "id": "<sensor-uuid>", "message": "Front door forced open" }
data MqttSensorEvent = MqttSensorEvent
    { evtSensorId :: !UUID
    , evtMessage :: !(Maybe Text)
    } deriving (Eq, Show)

instance Aeson.FromJSON MqttSensorEvent where
    parseJSON = Aeson.withObject "MqttSensorEvent" \v -> do
        mId <- v .:? "id"
        mSensorId <- v .:? "sensorId"
        hwUuid <- case mId <|> mSensorId of
            Just u -> pure u
            Nothing -> fail "Missing required sensor UUID 'id' (or 'sensorId')"
        mMsg <- v .:? "message"
        mShort <- v .:? "msg"
        mContent <- v .:? "content"
        let rawMsg = mMsg <|> mShort <|> mContent
        let cleaned = rawMsg >>= \t ->
                let s = Text.strip t
                in if Text.null s then Nothing else Just s
        pure MqttSensorEvent
            { evtSensorId = hwUuid
            , evtMessage = cleaned
            }

parseSensorEvent :: Text -> Maybe MqttSensorEvent
parseSensorEvent payloadText =
    Aeson.decode (LBS.fromStrict (TextEncoding.encodeUtf8 payloadText))

-- | Outbound Siren command published to MQTT "info" topic ("fire" or "silence").
data MqttSirenCommand = MqttSirenCommand
    { sirenCmdAction :: !Text
    , sirenCmdSirens :: ![UUID]
    , sirenCmdTriggeredBy :: !(Maybe UUID)
    , sirenCmdSensorName :: !(Maybe Text)
    , sirenCmdLocation :: !(Maybe Text)
    , sirenCmdMessage :: !(Maybe Text)
    , sirenCmdTimestamp :: !Int64
    } deriving (Eq, Show)

instance Aeson.ToJSON MqttSirenCommand where
    toJSON MqttSirenCommand {..} =
        Aeson.object $
            [ "action" .= sirenCmdAction
            , "sirens" .= sirenCmdSirens
            , "timestamp" .= sirenCmdTimestamp
            ]
            <> maybe [] (\u -> ["triggeredBy" .= u]) sirenCmdTriggeredBy
            <> maybe [] (\n -> ["sensorName" .= n]) sirenCmdSensorName
            <> maybe [] (\l -> ["location" .= l]) sirenCmdLocation
            <> maybe [] (\m -> ["message" .= m]) sirenCmdMessage

-- | Checks whether an incoming JSON text on "info" is our own outbound Siren broadcast.
isSirenCommandBroadcast :: Text -> Bool
isSirenCommandBroadcast payloadText =
    case Aeson.decode (LBS.fromStrict (TextEncoding.encodeUtf8 payloadText)) :: Maybe Aeson.Object of
        Nothing -> False
        Just obj ->
            case AesonTypes.parseMaybe (Aeson.withObject "SirenCmdCheck" (\v -> v .:? "action" :: AesonTypes.Parser (Maybe Text))) (Aeson.Object obj) of
                Just (Just act) -> Text.toLower (Text.strip act) `elem` ["fire", "silence"]
                _ -> False

-- | Resolves which SIREN sensors should be triggered:
-- prefers active SIREN sensors included in the current armed snapshot,
-- falling back to all non-inactive registered SIREN sensors.
resolveSirenTargets :: (?modelContext :: ModelContext) => ArmedSnapshot -> IO [Sensor]
resolveSirenTargets snap = do
    let armedSirens = filter (\s -> s.sensorType == SensorSiren && s.status /= SensorInactive) snap.armedSensors
    if not (null armedSirens)
        then pure armedSirens
        else do
            allSirens <- query @Sensor |> filterWhere (#sensorType, SensorSiren) |> fetch
            pure (filter (\s -> s.status /= SensorInactive) allSirens)

publishSirenFire
    :: [Sensor]
    -> Maybe UUID
    -> Text
    -> Text
    -> Text
    -> IO (Either Text ())
publishSirenFire sirens mTriggerUuid sName sLoc msg = do
    now <- getCurrentTime
    let nowUnix = floor (utcTimeToPOSIXSeconds now) :: Int64
    let payload = Aeson.encode MqttSirenCommand
            { sirenCmdAction = "fire"
            , sirenCmdSirens = map (.sensorId) sirens
            , sirenCmdTriggeredBy = mTriggerUuid
            , sirenCmdSensorName = if Text.null sName then Nothing else Just sName
            , sirenCmdLocation = if Text.null sLoc then Nothing else Just sLoc
            , sirenCmdMessage = if Text.null msg then Nothing else Just msg
            , sirenCmdTimestamp = nowUnix
            }
    publishRawToInfo payload

-- | Publishes a "silence" command on MQTT "info" to all non-inactive SIREN sensors
-- whenever an active fired alarm is being disarmed.
publishSirenSilenceIfNeeded :: (?modelContext :: ModelContext) => IO ()
publishSirenSilenceIfNeeded = do
    hadFired <- hasActiveFiredSiren
    when hadFired do
        allSirens <- query @Sensor |> filterWhere (#sensorType, SensorSiren) |> fetch
        let activeSirens = filter (\s -> s.status /= SensorInactive) allSirens
        when (not (null activeSirens)) do
            now <- getCurrentTime
            let nowUnix = floor (utcTimeToPOSIXSeconds now) :: Int64
            let payload = Aeson.encode MqttSirenCommand
                    { sirenCmdAction = "silence"
                    , sirenCmdSirens = map (.sensorId) activeSirens
                    , sirenCmdTriggeredBy = Nothing
                    , sirenCmdSensorName = Nothing
                    , sirenCmdLocation = Nothing
                    , sirenCmdMessage = Just "System disarmed — silence siren"
                    , sirenCmdTimestamp = nowUnix
                    }
            res <- publishRawToInfo payload
            case res of
                Left err -> putStrLn ("[MQTT] Failed to publish Siren silence command: " <> err)
                Right () -> putStrLn ("[MQTT] Published Siren silence command to " <> tshow (length activeSirens) <> " siren(s).")

sensorDisplayName :: Sensor -> Text
sensorDisplayName s = if Text.null s.name then s.location else s.name

-- | Handles incoming "alert", "warn", and "fail" MQTT sensor messages:
-- parses sensor UUID + message, persists a structured SensorEvent row, updates sensor status,
-- and fires the Siren over MQTT "info" when an armed monitored sensor (or SMOKE) fires.
handleSensorTopicEvent
    :: (?modelContext :: ModelContext)
    => Text
    -> Text
    -> IO (MessageType, Text, Bool)
handleSensorTopicEvent topicName payloadText = do
    let mParsed = parseSensorEvent payloadText
    let mHwUuid = fmap (.evtSensorId) mParsed
    mSensor <- case mHwUuid of
        Just u -> query @Sensor |> filterWhere (#sensorId, u) |> fetchOneOrNothing
        Nothing -> pure Nothing
    let sName = case mSensor of
            Just s -> sensorDisplayName s
            Nothing -> maybe "Unknown Sensor" (\u -> "Sensor " <> Text.take 8 (UUID.toText u)) mHwUuid
    let sLoc = maybe "" (.location) mSensor
    let eventBody = case mParsed of
            Just ev -> fromMaybe (defaultEventBody topicName sName) ev.evtMessage
            Nothing ->
                let stripped = Text.strip payloadText
                in if Text.null stripped then defaultEventBody topicName sName else stripped

    case topicName of
        "alert" -> do
            snap <- fetchCurrentArmedSnapshot
            let isMonitored =
                    case mSensor of
                        Nothing -> True
                        Just s ->
                            s.sensorType == SensorSmoke
                                || null snap.armedSensors
                                || any (\as -> as.id == s.id) snap.armedSensors
            let shouldTriggerAlarm = snap.isArmed && isMonitored

            if shouldTriggerAlarm
                then do
                    -- Mark sensor Triggered
                    case mSensor of
                        Just s -> do
                            _ <- s |> set #status SensorTriggered |> updateRecord
                            pure ()
                        Nothing -> pure ()
                    -- Resolve & fire Siren(s) over MQTT "info"
                    sirens <- resolveSirenTargets snap
                    sirenNoteAndFired <-
                        if null sirens
                            then pure (" (no active SIREN sensor configured)", False)
                            else do
                                pubRes <- publishSirenFire sirens mHwUuid sName sLoc eventBody
                                case pubRes of
                                    Right () -> do
                                        putStrLn ("[MQTT] Fired Siren command to " <> tshow (length sirens) <> " siren(s) for " <> sName)
                                        pure (" — Siren fired (" <> tshow (length sirens) <> ")", True)
                                    Left err -> do
                                        putStrLn ("[MQTT] Failed to publish Siren fire command: " <> err)
                                        pure (" — Siren MQTT publish failed: " <> err, False)
                    let (sirenNote, didFireSiren) = sirenNoteAndFired
                    _ <- newRecord @SensorEvent
                        |> set #sensorId (fmap (.id) mSensor)
                        |> set #hardwareSensorId mHwUuid
                        |> set #sensorName sName
                        |> set #sensorLocation sLoc
                        |> set #eventTopic EventAlert
                        |> set #severity SeverityCritical
                        |> set #content eventBody
                        |> set #sirenFired didFireSiren
                        |> set #acknowledged False
                        |> createRecord
                    let summary = formatSensorAudit "ALARM FIRED" sName sLoc mHwUuid eventBody <> sirenNote
                    putStrLn ("[MQTT] " <> summary)
                    pure (MessageAlert, summary, True)
                else do
                    -- Disarmed or unmonitored sensor: show in yellow on Dashboard, do NOT fire Siren
                    _ <- newRecord @SensorEvent
                        |> set #sensorId (fmap (.id) mSensor)
                        |> set #hardwareSensorId mHwUuid
                        |> set #sensorName sName
                        |> set #sensorLocation sLoc
                        |> set #eventTopic EventAlert
                        |> set #severity SeverityWarning
                        |> set #content eventBody
                        |> set #sirenFired False
                        |> set #acknowledged False
                        |> createRecord
                    let reasonTag = if snap.isArmed then "SENSOR FIRED (UNMONITORED)" else "SENSOR FIRED (DISARMED)"
                    let summary = formatSensorAudit reasonTag sName sLoc mHwUuid eventBody
                    putStrLn ("[MQTT] " <> summary)
                    pure (MessageAlert, summary, False)

        "warn" -> do
            _ <- newRecord @SensorEvent
                |> set #sensorId (fmap (.id) mSensor)
                |> set #hardwareSensorId mHwUuid
                |> set #sensorName sName
                |> set #sensorLocation sLoc
                |> set #eventTopic EventWarn
                |> set #severity SeverityWarning
                |> set #content eventBody
                |> set #sirenFired False
                |> set #acknowledged False
                |> createRecord
            let summary = formatSensorAudit "WARN" sName sLoc mHwUuid eventBody
            putStrLn ("[MQTT] " <> summary)
            pure (MessageWarn, summary, False)

        "fail" -> do
            case mSensor of
                Just s -> do
                    _ <- s |> set #status SensorMalfunctioning |> updateRecord
                    pure ()
                Nothing -> pure ()
            _ <- newRecord @SensorEvent
                |> set #sensorId (fmap (.id) mSensor)
                |> set #hardwareSensorId mHwUuid
                |> set #sensorName sName
                |> set #sensorLocation sLoc
                |> set #eventTopic EventFail
                |> set #severity SeverityCritical
                |> set #content eventBody
                |> set #sirenFired False
                |> set #acknowledged False
                |> createRecord
            let summary = formatSensorAudit "FAIL" sName sLoc mHwUuid eventBody
            putStrLn ("[MQTT] " <> summary)
            pure (MessageFail, summary, False)

        _ ->
            pure (topicToMessageType topicName, payloadText, False)

defaultEventBody :: Text -> Text -> Text
defaultEventBody topicName sName = case topicName of
    "alert" -> sName <> " triggered"
    "warn" -> sName <> " reported a warning"
    "fail" -> sName <> " reported a failure"
    _ -> sName

formatSensorAudit :: Text -> Text -> Text -> Maybe UUID -> Text -> Text
formatSensorAudit label sName sLoc mUuid msg =
    let locPart = if Text.null sLoc || sLoc == sName then "" else " @ " <> sLoc
        idPart = maybe "" (\u -> " [" <> UUID.toText u <> "]") mUuid
    in label <> " · " <> sName <> locPart <> idPart <> ": " <> msg

-- | Persists an incoming ESP32-C6 MQTT message, handles requestId-verified sensor auto-registration
-- and arm/disarm ACKs on "info", and processes alert/warn/fail sensor events & Siren firing.
handleMqttMessage :: (?modelContext :: ModelContext) => Text -> Text -> IO (Message, Bool)
handleMqttMessage topicName payloadText = do
    (storedType, contentToStore, alertTriggered) <-
        if topicName `elem` ["alert", "warn", "fail"]
            then handleSensorTopicEvent topicName payloadText
            else if topicName == "info"
                then do
                    (t, c) <- handleInfoTopicMessage payloadText
                    pure (t, c, False)
                else pure (topicToMessageType topicName, payloadText, False)
    saved <- newRecord @Message
        |> set #content contentToStore
        |> set #messageType storedType
        |> createRecord
    pure (saved, alertTriggered)

handleInfoTopicMessage :: (?modelContext :: ModelContext) => Text -> IO (MessageType, Text)
handleInfoTopicMessage payloadText
    | isDiscoveryBroadcast payloadText =
        pure (MessageInfo, "MQTT sensor auto-configuration discovery broadcast: " <> payloadText)
    | isArmCommandBroadcast payloadText =
        pure (MessageInfo, "MQTT arm/disarm command broadcast: " <> payloadText)
    | isSirenCommandBroadcast payloadText =
        pure (MessageInfo, "MQTT siren command broadcast: " <> payloadText)
    | otherwise =
        case parseSensorAck payloadText of
            Just ack -> processSensorAck ack
            Nothing -> case parseSensorRegistration payloadText of
                Just reg -> do
                    validReq <- isValidDiscoveryRequest reg.regRequestId
                    if validReq
                        then do
                            (sensor, wasCreated) <- upsertAutoRegisteredSensor reg
                            let verb :: Text
                                verb = if wasCreated then "Auto-registered sensor" else "Updated auto-configured sensor"
                            let summary =
                                    verb <> " '" <> sensor.name <> "' ("
                                    <> sensorTypeToText sensor.sensorType <> " @ " <> sensor.location
                                    <> ", ID: " <> UUID.toText sensor.sensorId
                                    <> ", requestId: " <> UUID.toText reg.regRequestId <> ")"
                            putStrLn ("[MQTT] " <> summary)
                            pure (MessageInfo, summary)
                        else do
                            let warnMsg =
                                    "Ignored sensor registration for '" <> reg.regName
                                    <> "' (ID: " <> UUID.toText reg.regSensorId
                                    <> "): requestId '" <> UUID.toText reg.regRequestId
                                    <> "' does not match active discovery session."
                            putStrLn ("[MQTT] " <> warnMsg)
                            pure (MessageWarn, warnMsg)
                Nothing ->
                    if isRegisterActionPayload payloadText
                        then do
                            let warnMsg = "Ignored invalid sensor registration payload on 'info' (missing or invalid requestId/id/type/location): " <> payloadText
                            putStrLn ("[MQTT] " <> warnMsg)
                            pure (MessageWarn, warnMsg)
                        else pure (MessageInfo, payloadText)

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
