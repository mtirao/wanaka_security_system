module Web.Controller.Relations where

import Web.Controller.Prelude
import qualified Data.Aeson as Aeson
import qualified Data.UUID as UUID
import Network.HTTP.Types.Status (status201, status400, status404)
import Application.Api.Models (RelationPayload (..), relationToPayload)
import Application.Security.Auth (renderJsonError, renderJsonSuccess, requireJwtTenantId)

instance Controller RelationsController where
    action RelationsAction = do
        _ <- requireJwtTenantId
        relations <- query @ZoneSensor |> fetch
        renderJson (map relationToPayload relations)

    action CreateRelationAction = do
        _ <- requireJwtTenantId
        rawBody <- getRequestBody
        case Aeson.decode rawBody :: Maybe RelationPayload of
            Nothing ->
                renderJsonError status400 "Invalid relation request format"
            Just payload -> do
                let zId = Id payload.relationZoneId :: Id Zone
                let sId = Id payload.relationSensorId :: Id Sensor
                maybeZone <- fetchOneOrNothing zId
                maybeSensor <- fetchOneOrNothing sId
                case (maybeZone, maybeSensor) of
                    (Nothing, _) ->
                        renderJsonError status404 "Zone not found"
                    (_, Nothing) ->
                        renderJsonError status404 "Sensor not found"
                    (Just _, Just _) -> do
                        _ <- newRecord @ZoneSensor
                            |> set #zoneId zId
                            |> set #sensorId sId
                            |> createRecord
                        renderJsonSuccess status201 (UUID.toText payload.relationZoneId)
