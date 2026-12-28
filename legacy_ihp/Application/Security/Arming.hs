module Application.Security.Arming
    ( ArmedSnapshot (..)
    , PresetPreview (..)
    , fetchCurrentArmedSnapshot
    , computePresetPreview
    , resolveCustomSelection
    , armPresetStay
    , armPresetAway
    , armCustomSelection
    , persistArmedState
    , disarmSystem
    , defaultSensorArmStay
    , fetchActiveSensorEvents
    , acknowledgeSensorEvent
    , clearAllSensorEvents
    , hasActiveFiredSiren
    ) where

import IHP.Prelude
import IHP.ModelSupport
import IHP.QueryBuilder (query, filterWhere, filterWhereIn, orderByDesc, orderByAsc)
import IHP.Fetch (fetch, fetchOneOrNothing)
import Generated.Types
import Application.Api.Models (activityContentToText, isArmedActivityContent)
import qualified Data.List as List
import Data.Time.Clock (getCurrentTime)

data ArmedSnapshot = ArmedSnapshot
    { latestActivity :: !(Maybe Activity)
    , isArmed :: !Bool
    , armedZones :: ![Zone]
    , armedSensors :: ![Sensor]
    } deriving (Show)

data PresetPreview = PresetPreview
    { presetZones :: ![Zone]
    , presetSensors :: ![Sensor]
    } deriving (Show)

-- | Sensible defaults when registering a new sensor:
-- Perimeter (Door, Window) and safety (Smoke) sensors default to STAY+AWAY;
-- Interior Motion sensors default to AWAY only.
defaultSensorArmStay :: SensorType -> Bool
defaultSensorArmStay = \case
    SensorDoor -> True
    SensorWindow -> True
    SensorSmoke -> True
    SensorSiren -> True
    SensorMotion -> False

fetchCurrentArmedSnapshot :: (?modelContext :: ModelContext) => IO ArmedSnapshot
fetchCurrentArmedSnapshot = do
    maybeAct <- query @Activity |> orderByDesc #createdAt |> fetchOneOrNothing
    case maybeAct of
        Nothing ->
            pure ArmedSnapshot
                { latestActivity = Nothing
                , isArmed = False
                , armedZones = []
                , armedSensors = []
                }
        Just act -> do
            let armed = isArmedActivityContent act.content
            if not armed
                then pure ArmedSnapshot
                    { latestActivity = Just act
                    , isArmed = False
                    , armedZones = []
                    , armedSensors = []
                    }
                else do
                    azLinks <- query @ActivityZone |> filterWhere (#activityId, act.id) |> fetch
                    asLinks <- query @ActivitySensor |> filterWhere (#activityId, act.id) |> fetch
                    let zIds = map (.zoneId) azLinks
                    let sIds = map (.sensorId) asLinks
                    zones <- if null zIds
                        then pure []
                        else query @Zone |> filterWhereIn (#id, zIds) |> orderByAsc #name |> fetch
                    sensors <- if null sIds
                        then pure []
                        else query @Sensor |> filterWhereIn (#id, sIds) |> orderByAsc #location |> fetch
                    pure ArmedSnapshot
                        { latestActivity = Just act
                        , isArmed = True
                        , armedZones = zones
                        , armedSensors = sensors
                        }

-- | Computes the preconfigured Zones and Sensors that will be armed in STAY or AWAY mode.
computePresetPreview :: (?modelContext :: ModelContext) => ActivityContent -> IO PresetPreview
computePresetPreview mode = do
    allZones <- query @Zone |> orderByAsc #name |> fetch
    allSensors <- query @Sensor |> orderByAsc #location |> fetch
    allLinks <- query @ZoneSensor |> fetch

    let isEnabledZone z = z.state == ZoneEnabled
    let isEligibleSensor s = s.status /= SensorInactive

    let zoneMatches z = case mode of
            ActivityStay -> isEnabledZone z && z.armStay
            ActivityAway -> isEnabledZone z && z.armAway
            _ -> isEnabledZone z

    let sensorMatches s = case mode of
            ActivityStay -> isEligibleSensor s && s.armStay
            ActivityAway -> isEligibleSensor s && s.armAway
            _ -> isEligibleSensor s

    let selectedZones = filter zoneMatches allZones
    let selectedZoneIds = map (.id) selectedZones
    let enabledZoneIds = map (.id) (filter isEnabledZone allZones)

    let sensorHasAnyZone sId = any (\l -> l.sensorId == sId) allLinks
    let sensorInSelectedZone sId = any (\l -> l.sensorId == sId && l.zoneId `elem` selectedZoneIds) allLinks
    let sensorInEnabledZone sId = any (\l -> l.sensorId == sId && l.zoneId `elem` enabledZoneIds) allLinks

    -- Include sensors that match the mode's preset AND either belong to a selected zone
    -- or are standalone (not restricted to a disabled zone).
    let selectedSensors = filter (\s ->
            sensorMatches s &&
            (if sensorHasAnyZone s.id
                then sensorInSelectedZone s.id || (sensorInEnabledZone s.id && null selectedZoneIds)
                else True)
            ) allSensors

    pure PresetPreview
        { presetZones = selectedZones
        , presetSensors = selectedSensors
        }

-- | Resolves a CUSTOM selection of zoneIds + sensorIds into full Zone and Sensor records,
-- automatically including all non-inactive sensors linked to any of the selected zones.
resolveCustomSelection :: (?modelContext :: ModelContext) => [Id Zone] -> [Id Sensor] -> IO PresetPreview
resolveCustomSelection zoneIds explicitSensorIds = do
    let uniqZoneIds = List.nub zoneIds
    selectedZones <- if null uniqZoneIds
        then pure []
        else query @Zone |> filterWhereIn (#id, uniqZoneIds) |> orderByAsc #name |> fetch
    zoneLinks <- if null uniqZoneIds
        then pure []
        else query @ZoneSensor |> filterWhereIn (#zoneId, uniqZoneIds) |> fetch
    let linkedSensorIds = map (.sensorId) zoneLinks
    let allSensorIds = List.nub (explicitSensorIds <> linkedSensorIds)
    selectedSensors <- if null allSensorIds
        then pure []
        else query @Sensor |> filterWhereIn (#id, allSensorIds) |> orderByAsc #location |> fetch
    pure PresetPreview
        { presetZones = selectedZones
        , presetSensors = filter (\s -> s.status /= SensorInactive) selectedSensors
        }

armPresetStay :: (?modelContext :: ModelContext) => Tenant -> IO (Activity, PresetPreview)
armPresetStay tenant = do
    preview <- computePresetPreview ActivityStay
    act <- persistArmedState tenant ActivityStay (map (.id) preview.presetZones) (map (.id) preview.presetSensors)
    pure (act, preview)

armPresetAway :: (?modelContext :: ModelContext) => Tenant -> IO (Activity, PresetPreview)
armPresetAway tenant = do
    preview <- computePresetPreview ActivityAway
    act <- persistArmedState tenant ActivityAway (map (.id) preview.presetZones) (map (.id) preview.presetSensors)
    pure (act, preview)

armCustomSelection :: (?modelContext :: ModelContext) => Tenant -> [Id Zone] -> [Id Sensor] -> IO Activity
armCustomSelection tenant zoneIds sensorIds =
    persistArmedState tenant ActivityCustom (List.nub zoneIds) (List.nub sensorIds)

persistArmedState :: (?modelContext :: ModelContext) => Tenant -> ActivityContent -> [Id Zone] -> [Id Sensor] -> IO Activity
persistArmedState tenant mode zoneIds sensorIds =
    withTransaction do
        existing <- query @Activity |> fetch
        deleteRecords existing
        created <- newRecord @Activity
            |> set #content mode
            |> set #tenantId (Just tenant.id)
            |> createRecord
        forM_ zoneIds \zId -> do
            _ <- newRecord @ActivityZone
                |> set #activityId created.id
                |> set #zoneId zId
                |> createRecord
            pure ()
        forM_ sensorIds \sId -> do
            _ <- newRecord @ActivitySensor
                |> set #activityId created.id
                |> set #sensorId sId
                |> createRecord
            pure ()
        let auditText =
                "System armed (" <> activityContentToText mode <> ") by " <> tenant.username
                <> " — " <> tshow (length zoneIds) <> " zone(s), "
                <> tshow (length sensorIds) <> " sensor(s)"
        _ <- newRecord @Message
            |> set #content auditText
            |> set #messageType MessageInfo
            |> createRecord
        pure created

disarmSystem :: (?modelContext :: ModelContext) => Tenant -> IO Activity
disarmSystem tenant =
    withTransaction do
        now <- getCurrentTime
        existing <- query @Activity |> fetch
        deleteRecords existing
        created <- newRecord @Activity
            |> set #content ActivityDisarmed
            |> set #tenantId (Just tenant.id)
            |> createRecord
        -- Automatically acknowledge active alert events on disarm
        activeAlerts <- query @SensorEvent
            |> filterWhere (#acknowledged, False)
            |> filterWhere (#eventTopic, EventAlert)
            |> fetch
        forM_ activeAlerts \ev -> do
            _ <- ev
                |> set #acknowledged True
                |> set #acknowledgedAt (Just now)
                |> updateRecord
            pure ()
        -- Restore any sensors marked Triggered back to Active
        triggeredSensors <- query @Sensor
            |> filterWhere (#status, SensorTriggered)
            |> fetch
        forM_ triggeredSensors \s -> do
            _ <- s
                |> set #status SensorActive
                |> updateRecord
            pure ()
        _ <- newRecord @Message
            |> set #content ("System disarmed by " <> tenant.username)
            |> set #messageType MessageInfo
            |> createRecord
        pure created

-- | Returns all unacknowledged sensor alert/warn/fail notices, ordered critical (red) first, then newest first.
fetchActiveSensorEvents :: (?modelContext :: ModelContext) => IO [SensorEvent]
fetchActiveSensorEvents = do
    evts <- query @SensorEvent
        |> filterWhere (#acknowledged, False)
        |> orderByDesc #createdAt
        |> fetch
    let (criticals, warnings) = List.partition (\e -> e.severity == SeverityCritical) evts
    pure (criticals <> warnings)

-- | Checks whether any unacknowledged alert event currently has an active fired siren.
hasActiveFiredSiren :: (?modelContext :: ModelContext) => IO Bool
hasActiveFiredSiren = do
    evts <- query @SensorEvent
        |> filterWhere (#acknowledged, False)
        |> filterWhere (#eventTopic, EventAlert)
        |> filterWhere (#sirenFired, True)
        |> fetch
    pure (not (null evts))

-- | Acknowledges a single active sensor event and restores the sensor status if no other critical events remain for it.
acknowledgeSensorEvent :: (?modelContext :: ModelContext) => Id SensorEvent -> IO ()
acknowledgeSensorEvent evId = do
    now <- getCurrentTime
    mEvt <- query @SensorEvent |> filterWhere (#id, evId) |> fetchOneOrNothing
    case mEvt of
        Nothing -> pure ()
        Just ev -> do
            _ <- ev
                |> set #acknowledged True
                |> set #acknowledgedAt (Just now)
                |> updateRecord
            case ev.sensorId of
                Nothing -> pure ()
                Just sId -> restoreSensorStatusIfClear sId

-- | Acknowledges all active sensor alert/warn/fail notices and restores triggered/malfunctioning sensors to Active.
clearAllSensorEvents :: (?modelContext :: ModelContext) => IO ()
clearAllSensorEvents =
    withTransaction do
        now <- getCurrentTime
        active <- query @SensorEvent |> filterWhere (#acknowledged, False) |> fetch
        forM_ active \ev -> do
            _ <- ev
                |> set #acknowledged True
                |> set #acknowledgedAt (Just now)
                |> updateRecord
            pure ()
        triggered <- query @Sensor |> filterWhere (#status, SensorTriggered) |> fetch
        malfunctioning <- query @Sensor |> filterWhere (#status, SensorMalfunctioning) |> fetch
        forM_ (triggered <> malfunctioning) \s -> do
            _ <- s |> set #status SensorActive |> updateRecord
            pure ()

restoreSensorStatusIfClear :: (?modelContext :: ModelContext) => Id Sensor -> IO ()
restoreSensorStatusIfClear sId = do
    remaining <- query @SensorEvent
        |> filterWhere (#sensorId, Just sId)
        |> filterWhere (#acknowledged, False)
        |> filterWhere (#severity, SeverityCritical)
        |> fetch
    when (null remaining) do
        mSensor <- query @Sensor |> filterWhere (#id, sId) |> fetchOneOrNothing
        case mSensor of
            Just s | s.status == SensorTriggered || s.status == SensorMalfunctioning -> do
                _ <- s |> set #status SensorActive |> updateRecord
                pure ()
            _ -> pure ()
