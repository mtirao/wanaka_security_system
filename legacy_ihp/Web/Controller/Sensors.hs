module Web.Controller.Sensors where

import Web.Controller.Prelude
import qualified Data.Aeson as Aeson
import qualified Data.UUID as UUID
import qualified Data.UUID.V4 as UUIDV4
import Network.HTTP.Types.Status (status201, status400, status409)
import Application.Api.Models (SensorPayload (..), sensorToPayload)
import Application.Security.Auth (renderJsonError, renderJsonSuccess, requireJwtTenantId)

instance Controller SensorsController where
    action SensorsAction = do
        _ <- requireJwtTenantId
        sensors <- query @Sensor |> orderByDesc #createdAt |> fetch
        renderJson (map sensorToPayload sensors)

    action SensorsByZoneAction { zoneId } = do
        _ <- requireJwtTenantId
        relations <- query @ZoneSensor |> filterWhere (#zoneId, zoneId) |> fetch
        let sensorIds = map (.sensorId) relations
        sensors <- if null sensorIds
            then pure []
            else query @Sensor |> filterWhereIn (#id, sensorIds) |> fetch
        renderJson (map sensorToPayload sensors)

    action CreateSensorAction = do
        _ <- requireJwtTenantId
        rawBody <- getRequestBody
        case Aeson.decode rawBody :: Maybe SensorPayload of
            Nothing ->
                renderJsonError status400 "Invalid sensor request format"
            Just payload -> do
                physUuid <- case payload.physicalSensorId of
                    Just u -> pure u
                    Nothing -> UUIDV4.nextRandom
                existing <- query @Sensor |> filterWhere (#sensorId, physUuid) |> fetchOneOrNothing
                case existing of
                    Just _ ->
                        renderJsonError status409 "A sensor with that physical sensorId UUID already exists"
                    Nothing -> do
                        created <- newRecord @Sensor
                            |> set #sensorId physUuid
                            |> set #name (fromMaybe payload.sensorLocation payload.sensorName)
                            |> set #sensorType payload.sensorType
                            |> set #location payload.sensorLocation
                            |> set #status payload.sensorStatus
                            |> createRecord
                        renderJsonSuccess status201 (UUID.toText (unpackId created.id))
