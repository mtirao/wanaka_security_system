module Main where

import Test.Hspec
import IHP.Prelude
import IHP.ModelSupport
import IHP.QueryBuilder (query, filterWhere)
import IHP.Fetch (fetch, fetchOne)
import IHP.AuthSupport.Authentication (hashPassword, verifyPassword)
import Generated.Types
import System.Environment (lookupEnv)
import System.Process (callProcess, readProcess)
import qualified Data.Text as Text
import Data.Time.Clock (addUTCTime, getCurrentTime)
import qualified Data.UUID as UUID
import qualified Data.UUID.V4 as UUIDV4
import Application.Mqtt.Subscriber
    ( ArmCommandTracker (..)
    , CommandSensorTarget (..)
    , CommandState (..)
    , clearActiveDiscoveryRequest
    , clearArmCommandTracker
    , forceExpireArmCommand
    , getArmCommandTracker
    , handleMqttMessage
    , isSystemArmed
    , resolveSirenTargets
    , setActiveDiscoveryRequest
    , setActiveDiscoveryRequestWithExpiry
    , setArmCommandTracker
    , startArmCommand
    )
import Application.Security.Bootstrap (ensureAdminExists)
import Application.Security.Arming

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
                it "seeds initial admin account idempotently" do
                    ensureAdminExists
                    ensureAdminExists
                    admins <- query @Tenant |> filterWhere (#role_, RoleAdmin) |> fetch
                    length admins `shouldBe` 1

                it "creates tenants with hashed passwords and linked profiles" do
                    hashed <- hashPassword "s3cr3t-password"
                    tenant <- newRecord @Tenant
                        |> set #username "integration_user"
                        |> set #passwordHash hashed
                        |> set #role_ RoleOperator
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

                it "arms STAY, AWAY presets and CUSTOM selections accurately" do
                    admin <- query @Tenant |> filterWhere (#role_, RoleAdmin) |> fetch >>= \case
                        (a : _) -> pure a
                        [] -> error "Expected seeded admin"

                    perimeterZone <- newRecord @Zone
                        |> set #name "Perimeter"
                        |> set #state ZoneEnabled
                        |> set #armStay True
                        |> set #armAway True
                        |> createRecord
                    interiorZone <- newRecord @Zone
                        |> set #name "Living Room"
                        |> set #state ZoneEnabled
                        |> set #armStay False
                        |> set #armAway True
                        |> createRecord

                    let Just doorHwUuid = UUID.fromText "550e8400-e29b-41d4-a716-446655440001"
                    motionHwUuid <- UUIDV4.nextRandom
                    doorSensor <- newRecord @Sensor
                        |> set #sensorId doorHwUuid
                        |> set #sensorType SensorDoor
                        |> set #location "Front Door"
                        |> set #status SensorActive
                        |> set #armStay True
                        |> set #armAway True
                        |> createRecord
                    doorSensor.sensorId `shouldBe` doorHwUuid
                    motionSensor <- newRecord @Sensor
                        |> set #sensorId motionHwUuid
                        |> set #sensorType SensorMotion
                        |> set #location "Living PIR"
                        |> set #status SensorActive
                        |> set #armStay False
                        |> set #armAway True
                        |> createRecord
                    motionSensor.sensorId `shouldBe` motionHwUuid

                    _ <- newRecord @ZoneSensor |> set #zoneId perimeterZone.id |> set #sensorId doorSensor.id |> createRecord
                    _ <- newRecord @ZoneSensor |> set #zoneId interiorZone.id |> set #sensorId motionSensor.id |> createRecord

                    -- STAY should arm Perimeter + Front Door only
                    (_, stayPrev) <- armPresetStay admin
                    map (.name) stayPrev.presetZones `shouldBe` ["Perimeter"]
                    map (.location) stayPrev.presetSensors `shouldBe` ["Front Door"]
                    snapStay <- fetchCurrentArmedSnapshot
                    snapStay.isArmed `shouldBe` True
                    length snapStay.armedZones `shouldBe` 1
                    length snapStay.armedSensors `shouldBe` 1

                    -- AWAY should arm both zones & both sensors
                    (_, awayPrev) <- armPresetAway admin
                    length awayPrev.presetZones `shouldBe` 2
                    length awayPrev.presetSensors `shouldBe` 2

                    -- CUSTOM should arm only the user's explicit selection
                    _ <- armCustomSelection admin [interiorZone.id] [motionSensor.id]
                    snapCustom <- fetchCurrentArmedSnapshot
                    map (.name) snapCustom.armedZones `shouldBe` ["Living Room"]
                    map (.location) snapCustom.armedSensors `shouldBe` ["Living PIR"]

                    -- Disarm clears armed snapshot
                    _ <- disarmSystem admin
                    snapDisarmed <- fetchCurrentArmedSnapshot
                    snapDisarmed.isArmed `shouldBe` False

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

                it "allows multiple sensors to register with the same requestId and rejects mismatched or expired requestIds" do
                    let hwId1 = "550e8400-e29b-41d4-a716-446655440077"
                    let hwId2 = "550e8400-e29b-41d4-a716-446655440078"
                    let hwId3 = "550e8400-e29b-41d4-a716-446655440079"
                    let Just hwUuid1 = UUID.fromText hwId1
                    let Just hwUuid2 = UUID.fromText hwId2
                    let Just hwUuid3 = UUID.fromText hwId3
                    let activeReqId = "c3f1c8d4-1b2a-4c3d-8e5f-112233445566"
                    let wrongReqId = "00000000-1111-2222-3333-444444444444"
                    let Just activeReqUuid = UUID.fromText activeReqId

                    clearActiveDiscoveryRequest
                    _ <- setActiveDiscoveryRequest activeReqUuid

                    -- Mismatched requestId must be ignored (logged as WARN, not inserted)
                    let wrongMsg = "{\"action\":\"register\",\"requestId\":\"" <> wrongReqId <> "\",\"id\":\"" <> hwId1 <> "\",\"name\":\"Rogue Sensor\",\"type\":\"DOOR\",\"location\":\"Garage\"}"
                    (warnMsg, _) <- handleMqttMessage "info" wrongMsg
                    warnMsg.messageType `shouldBe` MessageWarn
                    sensorsAfterWrong <- query @Sensor |> filterWhere (#sensorId, hwUuid1) |> fetch
                    length sensorsAfterWrong `shouldBe` 0

                    -- Multiple sensors register using the SAME active requestId (including SIREN)
                    let regMsg1 = "{\"action\":\"register\",\"requestId\":\"" <> activeReqId <> "\",\"id\":\"" <> hwId1 <> "\",\"name\":\"Garage Door\",\"type\":\"DOOR\",\"location\":\"Garage\"}"
                    let regMsg2 = "{\"action\":\"register\",\"requestId\":\"" <> activeReqId <> "\",\"id\":\"" <> hwId2 <> "\",\"name\":\"Indoor Siren\",\"type\":\"SIREN\",\"location\":\"Hallway\"}"
                    _ <- handleMqttMessage "info" regMsg1
                    _ <- handleMqttMessage "info" regMsg2

                    s1List <- query @Sensor |> filterWhere (#sensorId, hwUuid1) |> fetch
                    s2List <- query @Sensor |> filterWhere (#sensorId, hwUuid2) |> fetch
                    length s1List `shouldBe` 1
                    length s2List `shouldBe` 1
                    case (s1List, s2List) of
                        ([s1], [s2]) -> do
                            s1.name `shouldBe` "Garage Door"
                            s1.armStay `shouldBe` True
                            s2.name `shouldBe` "Indoor Siren"
                            s2.sensorType `shouldBe` SensorSiren
                            s2.armStay `shouldBe` True
                        _ -> expectationFailure "Expected both sensors to register under the same requestId"

                    -- Re-announcing same hardware UUID with same requestId updates metadata idempotently
                    let regMsg1Update = "{\"action\":\"register\",\"requestId\":\"" <> activeReqId <> "\",\"id\":\"" <> hwId1 <> "\",\"name\":\"Main Garage Door\",\"type\":\"DOOR\",\"location\":\"North Garage\"}"
                    _ <- handleMqttMessage "info" regMsg1Update
                    sensorsAfterUpdate <- query @Sensor |> filterWhere (#sensorId, hwUuid1) |> fetch
                    length sensorsAfterUpdate `shouldBe` 1
                    case sensorsAfterUpdate of
                        [s] -> do
                            s.name `shouldBe` "Main Garage Door"
                            s.location `shouldBe` "North Garage"
                        _ -> expectationFailure "Expected exactly 1 updated sensor"

                    -- Expired requestId (timestamp in the past) must be invalidated and rejected
                    now <- getCurrentTime
                    setActiveDiscoveryRequestWithExpiry activeReqUuid (addUTCTime (-10) now)
                    let expiredMsg = "{\"action\":\"register\",\"requestId\":\"" <> activeReqId <> "\",\"id\":\"" <> hwId3 <> "\",\"name\":\"Late Smoke\",\"type\":\"SMOKE\",\"location\":\"Attic\"}"
                    (expiredWarn, _) <- handleMqttMessage "info" expiredMsg
                    expiredWarn.messageType `shouldBe` MessageWarn
                    s3List <- query @Sensor |> filterWhere (#sensorId, hwUuid3) |> fetch
                    length s3List `shouldBe` 0
                    clearActiveDiscoveryRequest

                it "continues arming and records dashboard error when a sensor fails to confirm before timeout" do
                    admin <- query @Tenant |> filterWhere (#role_, RoleAdmin) |> fetch >>= \case
                        (a : _) -> pure a
                        [] -> error "Expected seeded admin"
                    _ <- disarmSystem admin
                    clearArmCommandTracker

                    z <- newRecord @Zone
                        |> set #name "Timeout Test Zone"
                        |> set #state ZoneEnabled
                        |> set #armStay True
                        |> set #armAway True
                        |> createRecord
                    hwA <- UUIDV4.nextRandom
                    hwB <- UUIDV4.nextRandom
                    sA <- newRecord @Sensor
                        |> set #sensorId hwA
                        |> set #name "Responsive Door"
                        |> set #sensorType SensorDoor
                        |> set #location "Front"
                        |> set #status SensorActive
                        |> set #armStay True
                        |> set #armAway True
                        |> createRecord
                    sB <- newRecord @Sensor
                        |> set #sensorId hwB
                        |> set #name "Silent Siren"
                        |> set #sensorType SensorSiren
                        |> set #location "Hallway"
                        |> set #status SensorActive
                        |> set #armStay True
                        |> set #armAway True
                        |> createRecord

                    -- 1) Partial ACK + timeout: sA confirms, sB times out -> system still arms and reports error naming Silent Siren
                    reqPartial <- UUIDV4.nextRandom
                    now1 <- getCurrentTime
                    let targets =
                            [ CommandSensorTarget sA.id hwA sA.name sA.location
                            , CommandSensorTarget sB.id hwB sB.name sB.location
                            ]
                    setArmCommandTracker $ Just ArmCommandTracker
                        { cmdRequestId = reqPartial
                        , cmdMode = ActivityStay
                        , cmdInitiatedBy = admin
                        , cmdZoneIds = [z.id]
                        , cmdTargets = targets
                        , cmdConfirmedUuids = []
                        , cmdFailedSensors = []
                        , cmdStartedAt = now1
                        , cmdExpiresAt = addUTCTime 600 now1
                        , cmdState = CommandPending
                        , cmdSummaryMessage = Nothing
                        }
                    let ackA = "{\"action\":\"ack\",\"requestId\":\"" <> UUID.toText reqPartial <> "\",\"id\":\"" <> UUID.toText hwA <> "\",\"status\":\"ok\"}"
                    _ <- handleMqttMessage "info" ackA
                    mMid <- getArmCommandTracker
                    fmap (.cmdState) mMid `shouldBe` Just CommandPending
                    fmap (length . (.cmdConfirmedUuids)) mMid `shouldBe` Just 1

                    forceExpireArmCommand reqPartial
                    snapAfterTimeout <- fetchCurrentArmedSnapshot
                    snapAfterTimeout.isArmed `shouldBe` True
                    fmap (.content) snapAfterTimeout.latestActivity `shouldBe` Just ActivityStay
                    mAfterTimeout <- getArmCommandTracker
                    fmap (.cmdState) mAfterTimeout `shouldBe` Just CommandCompletedWithErrors
                    case mAfterTimeout >>= (.cmdSummaryMessage) of
                        Just msg -> Text.isInfixOf "Silent Siren" msg `shouldBe` True
                        Nothing -> expectationFailure "Expected dashboard error summary naming Silent Siren"

                    -- 2) Full ACK: both sensors confirm -> system immediately finalizes ActivityAway with CommandCompleted
                    _ <- disarmSystem admin
                    reqFull <- UUIDV4.nextRandom
                    now2 <- getCurrentTime
                    setArmCommandTracker $ Just ArmCommandTracker
                        { cmdRequestId = reqFull
                        , cmdMode = ActivityAway
                        , cmdInitiatedBy = admin
                        , cmdZoneIds = [z.id]
                        , cmdTargets = targets
                        , cmdConfirmedUuids = []
                        , cmdFailedSensors = []
                        , cmdStartedAt = now2
                        , cmdExpiresAt = addUTCTime 600 now2
                        , cmdState = CommandPending
                        , cmdSummaryMessage = Nothing
                        }
                    _ <- handleMqttMessage "info" ("{\"action\":\"ack\",\"requestId\":\"" <> UUID.toText reqFull <> "\",\"id\":\"" <> UUID.toText hwA <> "\",\"status\":\"ok\"}")
                    _ <- handleMqttMessage "info" ("{\"action\":\"ack\",\"requestId\":\"" <> UUID.toText reqFull <> "\",\"id\":\"" <> UUID.toText hwB <> "\",\"status\":\"ok\"}")
                    snapAfterFull <- fetchCurrentArmedSnapshot
                    snapAfterFull.isArmed `shouldBe` True
                    fmap (.content) snapAfterFull.latestActivity `shouldBe` Just ActivityAway
                    mAfterFull <- getArmCommandTracker
                    fmap (.cmdState) mAfterFull `shouldBe` Just CommandCompleted

                    -- 3) Broker offline / live broker fallback via startArmCommand
                    _ <- disarmSystem admin
                    res <- startArmCommand admin ActivityStay [z.id] [sA, sB]
                    case res of
                        Left _ -> do
                            snap <- fetchCurrentArmedSnapshot
                            snap.isArmed `shouldBe` True
                            mTr <- getArmCommandTracker
                            fmap (.cmdState) mTr `shouldBe` Just CommandCompletedWithErrors
                        Right tr -> do
                            forceExpireArmCommand tr.cmdRequestId
                            snap <- fetchCurrentArmedSnapshot
                            snap.isArmed `shouldBe` True
                            mTr <- getArmCommandTracker
                            fmap (.cmdState) mTr `shouldBe` Just CommandCompletedWithErrors
                    clearArmCommandTracker

                it "handles alert (armed red + siren vs disarmed/unmonitored yellow), warn (yellow), fail (red), and disarm/acknowledge recovery" do
                    admin <- query @Tenant |> filterWhere (#role_, RoleAdmin) |> fetch >>= \case
                        (a : _) -> pure a
                        [] -> error "Expected seeded admin"
                    _ <- disarmSystem admin
                    clearAllSensorEvents

                    -- Create perimeter zone (STAY+AWAY), interior zone (AWAY only), sensors + Siren
                    zPerim <- newRecord @Zone
                        |> set #name "Alert Test Perimeter"
                        |> set #state ZoneEnabled
                        |> set #armStay True
                        |> set #armAway True
                        |> createRecord
                    zInt <- newRecord @Zone
                        |> set #name "Alert Test Interior"
                        |> set #state ZoneEnabled
                        |> set #armStay False
                        |> set #armAway True
                        |> createRecord

                    doorUuid <- UUIDV4.nextRandom
                    pirUuid <- UUIDV4.nextRandom
                    sirenUuid <- UUIDV4.nextRandom

                    sDoor <- newRecord @Sensor
                        |> set #sensorId doorUuid
                        |> set #name "Main Entry Door"
                        |> set #sensorType SensorDoor
                        |> set #location "Entryway"
                        |> set #status SensorActive
                        |> set #armStay True
                        |> set #armAway True
                        |> createRecord
                    sPir <- newRecord @Sensor
                        |> set #sensorId pirUuid
                        |> set #name "Hallway PIR"
                        |> set #sensorType SensorMotion
                        |> set #location "Hallway"
                        |> set #status SensorActive
                        |> set #armStay False
                        |> set #armAway True
                        |> createRecord
                    sSiren <- newRecord @Sensor
                        |> set #sensorId sirenUuid
                        |> set #name "Main Indoor Siren"
                        |> set #sensorType SensorSiren
                        |> set #location "Hallway Ceiling"
                        |> set #status SensorActive
                        |> set #armStay True
                        |> set #armAway True
                        |> createRecord

                    _ <- newRecord @ZoneSensor |> set #zoneId zPerim.id |> set #sensorId sDoor.id |> createRecord
                    _ <- newRecord @ZoneSensor |> set #zoneId zPerim.id |> set #sensorId sSiren.id |> createRecord
                    _ <- newRecord @ZoneSensor |> set #zoneId zInt.id |> set #sensorId sPir.id |> createRecord

                    -- 1) Disarmed alert -> yellow warning, does NOT trigger alarm or SensorTriggered
                    let doorAlertPayload = "{\"id\":\"" <> UUID.toText doorUuid <> "\",\"message\":\"Entry door opened\"}"
                    (_, triggeredDisarmed) <- handleMqttMessage "alert" doorAlertPayload
                    triggeredDisarmed `shouldBe` False
                    evts1 <- fetchActiveSensorEvents
                    length evts1 `shouldBe` 1
                    case evts1 of
                        [e] -> do
                            e.eventTopic `shouldBe` EventAlert
                            e.severity `shouldBe` SeverityWarning
                            e.sirenFired `shouldBe` False
                            e.sensorName `shouldBe` "Main Entry Door"
                            e.content `shouldBe` "Entry door opened"
                        _ -> expectationFailure "Expected 1 disarmed yellow alert event"
                    clearAllSensorEvents

                    -- 2) Armed STAY (monitors sDoor + sSiren, NOT sPir)
                    _ <- persistArmedState admin ActivityStay [zPerim.id] [sDoor.id, sSiren.id]
                    snapStay <- fetchCurrentArmedSnapshot
                    sirensResolved <- resolveSirenTargets snapStay
                    any (\s -> s.sensorId == sirenUuid) sirensResolved `shouldBe` True

                    -- 2a) Unmonitored PIR fires during STAY -> yellow warning, no alarm trigger
                    let pirAlertPayload = "{\"id\":\"" <> UUID.toText pirUuid <> "\",\"message\":\"Motion in hallway\"}"
                    (_, triggeredUnmonitored) <- handleMqttMessage "alert" pirAlertPayload
                    triggeredUnmonitored `shouldBe` False

                    -- 2b) Monitored door fires during STAY -> red critical alarm, SensorTriggered
                    (_, triggeredArmed) <- handleMqttMessage "alert" doorAlertPayload
                    triggeredArmed `shouldBe` True
                    reloadedDoor <- fetchOne sDoor.id
                    reloadedDoor.status `shouldBe` SensorTriggered

                    -- 3) WARN topic -> yellow warning preserving message
                    let warnPayload = "{\"id\":\"" <> UUID.toText doorUuid <> "\",\"message\":\"Battery low (15%)\"}"
                    _ <- handleMqttMessage "warn" warnPayload

                    -- 4) FAIL topic -> red critical failure, SensorMalfunctioning, preserving message
                    let failPayload = "{\"id\":\"" <> UUID.toText pirUuid <> "\",\"message\":\"PIR tamper switch open\"}"
                    _ <- handleMqttMessage "fail" failPayload
                    reloadedPir <- fetchOne sPir.id
                    reloadedPir.status `shouldBe` SensorMalfunctioning

                    evtsActive <- fetchActiveSensorEvents
                    length evtsActive `shouldBe` 4
                    -- Critical (red) events are sorted ahead of warning (yellow) events
                    length (filter (\e -> e.severity == SeverityCritical) evtsActive) `shouldBe` 2
                    length (filter (\e -> e.severity == SeverityWarning) evtsActive) `shouldBe` 2
                    any (\e -> e.eventTopic == EventWarn && e.severity == SeverityWarning && e.content == "Battery low (15%)") evtsActive `shouldBe` True
                    any (\e -> e.eventTopic == EventFail && e.severity == SeverityCritical && e.content == "PIR tamper switch open") evtsActive `shouldBe` True

                    -- 5) Disarm clears EventAlert notices and restores SensorTriggered -> SensorActive (leaving warn & fail intact)
                    _ <- disarmSystem admin
                    doorAfterDisarm <- fetchOne sDoor.id
                    doorAfterDisarm.status `shouldBe` SensorActive
                    evtsAfterDisarm <- fetchActiveSensorEvents
                    length (filter (\e -> e.eventTopic == EventAlert) evtsAfterDisarm) `shouldBe` 0
                    length evtsAfterDisarm `shouldBe` 2

                    -- 6) Acknowledging the fail event restores SensorMalfunctioning -> SensorActive
                    case filter (\e -> e.eventTopic == EventFail) evtsAfterDisarm of
                        [failEv] -> do
                            acknowledgeSensorEvent failEv.id
                            pirAfterAck <- fetchOne sPir.id
                            pirAfterAck.status `shouldBe` SensorActive
                        _ -> expectationFailure "Expected 1 unacknowledged fail event"
                    clearAllSensorEvents
