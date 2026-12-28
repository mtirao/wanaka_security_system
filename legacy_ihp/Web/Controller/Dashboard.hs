module Web.Controller.Dashboard where

import Web.Controller.Prelude
import qualified Data.Aeson as Aeson
import Data.Aeson ((.=))
import qualified Data.Text as Text
import Data.Time.Clock (diffUTCTime, getCurrentTime)
import qualified Data.UUID as UUID
import Network.HTTP.Types.Status (status401)
import Text.Read (readMaybe)
import Application.Api.Models (activityContentToText)
import Application.Mqtt.Subscriber
    ( ArmCommandTracker (..)
    , CommandSensorTarget (..)
    , CommandState (..)
    , dismissArmCommandTracker
    , getArmCommandTracker
    , startArmCommand
    , startDisarmCommand
    )
import Application.Security.Arming
import Application.Security.Auth (renderJsonError)
import Application.Security.Session
import Web.View.Dashboard.Index

instance Controller DashboardController where
    action DashboardAction = do
        currentTenant <- requireWebTenant
        (maybeSuccess, maybeError) <- popFlashMessages
        armedSnapshot <- fetchCurrentArmedSnapshot
        armTracker <- getArmCommandTracker
        activeSensorEvents <- fetchActiveSensorEvents
        let liveSignature = computeDashboardLiveSignature armedSnapshot activeSensorEvents
        stayPreview <- computePresetPreview ActivityStay
        awayPreview <- computePresetPreview ActivityAway
        allZones <- query @Zone |> orderByAsc #name |> fetch
        allSensors <- query @Sensor |> orderByAsc #location |> fetch
        zoneSensorLinks <- query @ZoneSensor |> fetch
        let eventsPerPage = 5 :: Int
        totalEventCount <- query @Message |> fetchCount
        let totalEventPages = max 1 ((totalEventCount + eventsPerPage - 1) `div` eventsPerPage)
        let rawPage = fromMaybe 1 (readMaybe (cs (paramOrDefault @Text "1" "page")))
        let eventsPage = min totalEventPages (max 1 rawPage)
        recentMessages <- query @Message
            |> orderByDesc #createdAt
            |> offset (fromIntegral ((eventsPage - 1) * eventsPerPage))
            |> limit (fromIntegral eventsPerPage)
            |> fetch
        render DashboardView { .. }

    action ArmStayAction = do
        currentTenant <- requireOperatorTenant
        preview <- computePresetPreview ActivityStay
        if null preview.presetZones && null preview.presetSensors
            then do
                setFlashError "No zones or sensors are configured for STAY mode. Enable STAY presets in Zones & Sensors first."
                redirectToPath "/"
            else do
                res <- startArmCommand currentTenant ActivityStay (map (.id) preview.presetZones) preview.presetSensors
                case res of
                    Left err -> setFlashError err
                    Right tr ->
                        case tr.cmdState of
                            CommandPending ->
                                setFlashSuccess
                                    ("Arming STAY — sent MQTT command to " <> tshow (length tr.cmdTargets)
                                    <> " sensor(s), waiting for confirmation (requestId: " <> UUID.toText tr.cmdRequestId <> ")...")
                            _ ->
                                setFlashSuccess "System armed in STAY mode."
                redirectToPath "/"

    action ArmAwayAction = do
        currentTenant <- requireOperatorTenant
        preview <- computePresetPreview ActivityAway
        if null preview.presetZones && null preview.presetSensors
            then do
                setFlashError "No zones or sensors are configured for AWAY mode. Enable AWAY presets in Zones & Sensors first."
                redirectToPath "/"
            else do
                res <- startArmCommand currentTenant ActivityAway (map (.id) preview.presetZones) preview.presetSensors
                case res of
                    Left err -> setFlashError err
                    Right tr ->
                        case tr.cmdState of
                            CommandPending ->
                                setFlashSuccess
                                    ("Arming AWAY — sent MQTT command to " <> tshow (length tr.cmdTargets)
                                    <> " sensor(s), waiting for confirmation (requestId: " <> UUID.toText tr.cmdRequestId <> ")...")
                            _ ->
                                setFlashSuccess "System armed in AWAY mode."
                redirectToPath "/"

    action ArmCustomAction = do
        currentTenant <- requireOperatorTenant
        let rawZoneIds = paramList @Text "zoneIds"
        let rawSensorIds = paramList @Text "sensorIds"
        let selectedZoneIds = map Id (mapMaybe UUID.fromText rawZoneIds) :: [Id Zone]
        let selectedSensorIds = map Id (mapMaybe UUID.fromText rawSensorIds) :: [Id Sensor]
        if null selectedZoneIds && null selectedSensorIds
            then do
                setFlashError "Select at least one zone or sensor to arm in CUSTOM mode."
                redirectToPath "/"
            else do
                resolved <- resolveCustomSelection selectedZoneIds selectedSensorIds
                res <- startArmCommand currentTenant ActivityCustom (map (.id) resolved.presetZones) resolved.presetSensors
                case res of
                    Left err -> setFlashError err
                    Right tr ->
                        case tr.cmdState of
                            CommandPending ->
                                setFlashSuccess
                                    ("Arming CUSTOM — sent MQTT command to " <> tshow (length tr.cmdTargets)
                                    <> " sensor(s), waiting for confirmation (requestId: " <> UUID.toText tr.cmdRequestId <> ")...")
                            _ ->
                                setFlashSuccess "System armed in CUSTOM mode."
                redirectToPath "/"

    action DisarmAction = do
        currentTenant <- requireOperatorTenant
        snap <- fetchCurrentArmedSnapshot
        res <- startDisarmCommand currentTenant snap.armedSensors
        case res of
            Left err -> setFlashError err
            Right tr ->
                case tr.cmdState of
                    CommandPending ->
                        setFlashSuccess
                            ("Disarming — sent MQTT command to " <> tshow (length tr.cmdTargets)
                            <> " sensor(s), waiting for confirmation (requestId: " <> UUID.toText tr.cmdRequestId <> ")...")
                    _ ->
                        setFlashSuccess "System disarmed."
        redirectToPath "/"

    action ArmStatusAction = do
        maybeTenant <- currentTenantOrNothing
        case maybeTenant of
            Nothing ->
                renderJsonError status401 "Unauthorized"
            Just _ -> do
                mTracker <- getArmCommandTracker
                now <- getCurrentTime
                case mTracker of
                    Nothing ->
                        renderJson $ Aeson.object
                            [ "state" .= ("IDLE" :: Text)
                            ]
                    Just tr -> do
                        let stateStr :: Text
                            stateStr = case tr.cmdState of
                                CommandPending -> "PENDING"
                                CommandCompleted -> "COMPLETED"
                                CommandCompletedWithErrors -> "COMPLETED_WITH_ERRORS"
                        let remaining :: Int
                            remaining = max 0 (ceiling (diffUTCTime tr.cmdExpiresAt now))
                        renderJson $ Aeson.object
                            [ "state" .= stateStr
                            , "mode" .= activityContentToText tr.cmdMode
                            , "requestId" .= UUID.toText tr.cmdRequestId
                            , "confirmedCount" .= length tr.cmdConfirmedUuids
                            , "failedCount" .= length tr.cmdFailedSensors
                            , "totalCount" .= length tr.cmdTargets
                            , "remainingSeconds" .= remaining
                            , "confirmedUuids" .= map UUID.toText tr.cmdConfirmedUuids
                            , "failedUuids" .= map (UUID.toText . fst) tr.cmdFailedSensors
                            , "summaryMessage" .= tr.cmdSummaryMessage
                            ]

    action DismissArmAlertAction = do
        _ <- requireWebTenant
        dismissArmCommandTracker
        redirectToPath "/"

    action DashboardLiveAction = do
        maybeTenant <- currentTenantOrNothing
        case maybeTenant of
            Nothing ->
                renderJsonError status401 "Unauthorized"
            Just _ -> do
                armedSnapshot <- fetchCurrentArmedSnapshot
                activeSensorEvents <- fetchActiveSensorEvents
                let sig = computeDashboardLiveSignature armedSnapshot activeSensorEvents
                let critCount = length (filter (\e -> e.severity == SeverityCritical) activeSensorEvents)
                let warnCount = length (filter (\e -> e.severity == SeverityWarning) activeSensorEvents)
                renderJson $ Aeson.object
                    [ "signature" .= sig
                    , "activeCount" .= length activeSensorEvents
                    , "criticalCount" .= critCount
                    , "warningCount" .= warnCount
                    , "isArmed" .= armedSnapshot.isArmed
                    ]

    action AcknowledgeSensorEventAction { eventId } = do
        _ <- requireOperatorTenant
        acknowledgeSensorEvent eventId
        setFlashSuccess "Sensor notice acknowledged."
        redirectToPath "/"

    action ClearAllSensorEventsAction = do
        _ <- requireOperatorTenant
        clearAllSensorEvents
        setFlashSuccess "All active sensor alerts and notices cleared."
        redirectToPath "/"

computeDashboardLiveSignature :: ArmedSnapshot -> [SensorEvent] -> Text
computeDashboardLiveSignature snap evts =
    let modePart = case snap.latestActivity of
            Just a -> activityContentToText a.content <> ":" <> UUID.toText (unpackId a.id)
            Nothing -> "DISARMED"
        eventIdsPart = Text.intercalate "," (map (\e -> UUID.toText (unpackId e.id)) evts)
    in modePart <> "|" <> tshow (length evts) <> "|" <> eventIdsPart
