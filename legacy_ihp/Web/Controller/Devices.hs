module Web.Controller.Devices where

import Web.Controller.Prelude
import qualified Data.Text as Text
import qualified Data.UUID as UUID
import qualified Data.UUID.V4 as UUIDV4
import Application.Api.Models (textToSensorStatus, textToSensorType, textToZoneState)
import Application.Mqtt.Subscriber (getActiveDiscoverySession, publishSensorDiscovery)
import Application.Security.Session
import Web.View.Devices.Index

instance Controller DevicesController where
    action DevicesAction = do
        currentTenant <- requireWebTenant
        (maybeSuccess, maybeError) <- popFlashMessages
        allZones <- query @Zone |> orderByAsc #name |> fetch
        allSensors <- query @Sensor |> orderByDesc #createdAt |> fetch
        zoneSensorLinks <- query @ZoneSensor |> fetch
        activeDiscoverySession <- getActiveDiscoverySession
        render DevicesView { .. }

    action CreateUiZoneAction = do
        _ <- requireOperatorTenant
        let zoneName = Text.strip (paramOrDefault @Text "" "name")
        let rawState = paramOrDefault @Text "ENABLED" "state"
        let armStayFlag = paramOrDefault @Text "" "armStay" == "true"
        let armAwayFlag = paramOrDefault @Text "" "armAway" == "true"
        if Text.null zoneName
            then do
                setFlashError "Zone name cannot be empty."
                redirectToPath "/zones"
            else do
                let zoneState = fromMaybe ZoneEnabled (textToZoneState rawState)
                _ <- newRecord @Zone
                    |> set #name zoneName
                    |> set #state zoneState
                    |> set #armStay armStayFlag
                    |> set #armAway armAwayFlag
                    |> createRecord
                setFlashSuccess ("Zone '" <> zoneName <> "' created.")
                redirectToPath "/zones"

    action ToggleZoneStateAction { zoneId } = do
        _ <- requireOperatorTenant
        maybeZone <- fetchOneOrNothing zoneId
        case maybeZone of
            Nothing -> do
                setFlashError "Zone not found."
                redirectToPath "/zones"
            Just zone -> do
                let nextState = if zone.state == ZoneEnabled then ZoneDisabled else ZoneEnabled
                _ <- zone |> set #state nextState |> updateRecord
                setFlashSuccess ("Updated zone '" <> zone.name <> "' state.")
                redirectToPath "/zones"

    action UpdateZonePresetsAction { zoneId } = do
        _ <- requireOperatorTenant
        maybeZone <- fetchOneOrNothing zoneId
        case maybeZone of
            Nothing -> do
                setFlashError "Zone not found."
                redirectToPath "/zones"
            Just zone -> do
                let armStayFlag = paramOrDefault @Text "" "armStay" == "true"
                let armAwayFlag = paramOrDefault @Text "" "armAway" == "true"
                _ <- zone
                    |> set #armStay armStayFlag
                    |> set #armAway armAwayFlag
                    |> updateRecord
                setFlashSuccess ("Updated arming presets for zone '" <> zone.name <> "'.")
                redirectToPath "/zones"

    action AttachSensorToZoneAction { zoneId } = do
        _ <- requireOperatorTenant
        let rawSensorId = paramOrDefault @Text "" "sensorId"
        case UUID.fromText rawSensorId of
            Nothing -> do
                setFlashError "Please select a valid sensor."
                redirectToPath "/zones"
            Just sUuid -> do
                let sId = Id sUuid :: Id Sensor
                existing <- query @ZoneSensor
                    |> filterWhere (#zoneId, zoneId)
                    |> filterWhere (#sensorId, sId)
                    |> fetchOneOrNothing
                case existing of
                    Just _ -> do
                        setFlashError "Sensor is already assigned to this zone."
                        redirectToPath "/zones"
                    Nothing -> do
                        _ <- newRecord @ZoneSensor
                            |> set #zoneId zoneId
                            |> set #sensorId sId
                            |> createRecord
                        setFlashSuccess "Sensor assigned to zone."
                        redirectToPath "/zones"

    action DetachSensorFromZoneAction { zoneId, sensorId } = do
        _ <- requireOperatorTenant
        links <- query @ZoneSensor
            |> filterWhere (#zoneId, zoneId)
            |> filterWhere (#sensorId, sensorId)
            |> fetch
        deleteRecords links
        setFlashSuccess "Sensor removed from zone."
        redirectToPath "/zones"

    action CreateUiSensorAction = do
        _ <- requireOperatorTenant
        let rawName = Text.strip (paramOrDefault @Text "" "name")
        let location = Text.strip (paramOrDefault @Text "" "location")
        let sensorName = if Text.null rawName then location else rawName
        let rawSensorUuid = Text.strip (paramOrDefault @Text "" "sensorId")
        let rawType = paramOrDefault @Text "DOOR" "sensorType"
        let rawStatus = paramOrDefault @Text "ACTIVE" "status"
        let armStayFlag = paramOrDefault @Text "" "armStay" == "true"
        let armAwayFlag = paramOrDefault @Text "" "armAway" == "true"
        let rawZoneIds = paramList @Text "zoneIds"
        let selectedZoneIds = map Id (mapMaybe UUID.fromText rawZoneIds) :: [Id Zone]
        if Text.null location
            then do
                setFlashError "Sensor location is required."
                redirectToPath "/zones"
            else do
                parsedSensorUuid <-
                    if Text.null rawSensorUuid
                        then Just <$> UUIDV4.nextRandom
                        else pure (UUID.fromText rawSensorUuid)
                case parsedSensorUuid of
                    Nothing -> do
                        setFlashError "Physical Sensor ID must be a valid UUID (e.g. 550e8400-e29b-41d4-a716-446655440000)."
                        redirectToPath "/zones"
                    Just physUuid -> do
                        existing <- query @Sensor |> filterWhere (#sensorId, physUuid) |> fetchOneOrNothing
                        case existing of
                            Just _ -> do
                                setFlashError ("A sensor with physical Sensor ID '" <> UUID.toText physUuid <> "' is already registered.")
                                redirectToPath "/zones"
                            Nothing -> do
                                let sType = fromMaybe SensorDoor (textToSensorType rawType)
                                let sStatus = fromMaybe SensorActive (textToSensorStatus rawStatus)
                                withTransaction do
                                    sensor <- newRecord @Sensor
                                        |> set #sensorId physUuid
                                        |> set #name sensorName
                                        |> set #sensorType sType
                                        |> set #location location
                                        |> set #status sStatus
                                        |> set #armStay armStayFlag
                                        |> set #armAway armAwayFlag
                                        |> createRecord
                                    forM_ selectedZoneIds \zId -> do
                                        _ <- newRecord @ZoneSensor
                                            |> set #zoneId zId
                                            |> set #sensorId sensor.id
                                            |> createRecord
                                        pure ()
                                setFlashSuccess
                                    ("Registered sensor '" <> sensorName <> "' (ID: " <> UUID.toText physUuid <> ")" <>
                                    if null selectedZoneIds
                                        then "."
                                        else " and assigned to " <> tshow (length selectedZoneIds) <> " zone(s).")
                                redirectToPath "/zones"

    action AutoConfigureSensorsAction = do
        _ <- requireOperatorTenant
        res <- publishSensorDiscovery
        case res of
            Left err -> do
                setFlashError ("Auto Configuration failed: " <> err)
                redirectToPath "/zones"
            Right (reqId, expiresUnix) -> do
                setFlashSuccess
                    ("Auto Configuration broadcast published to MQTT topic 'info' (requestId: "
                    <> UUID.toText reqId
                    <> ", valid for 3 hours until timestamp " <> tshow expiresUnix
                    <> "). Multiple ESP32-C6 sensors can register using this requestId — refresh to see newly discovered devices.")
                redirectToPath "/zones"

    action UpdateSensorPresetsAction { sensorId } = do
        _ <- requireOperatorTenant
        maybeSensor <- fetchOneOrNothing sensorId
        case maybeSensor of
            Nothing -> do
                setFlashError "Sensor not found."
                redirectToPath "/zones"
            Just sensor -> do
                let rawStatus = paramOrDefault @Text "ACTIVE" "status"
                let sStatus = fromMaybe sensor.status (textToSensorStatus rawStatus)
                let armStayFlag = paramOrDefault @Text "" "armStay" == "true"
                let armAwayFlag = paramOrDefault @Text "" "armAway" == "true"
                _ <- sensor
                    |> set #status sStatus
                    |> set #armStay armStayFlag
                    |> set #armAway armAwayFlag
                    |> updateRecord
                setFlashSuccess ("Updated sensor '" <> sensor.location <> "'.")
                redirectToPath "/zones"
