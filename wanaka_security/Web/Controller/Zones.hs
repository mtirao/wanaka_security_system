module Web.Controller.Zones where

import Web.Controller.Prelude
import qualified Data.Aeson as Aeson
import qualified Data.UUID as UUID
import Network.HTTP.Types.Status (status201, status400)
import Application.Api.Models (ZonePayload (..), zoneToPayload)
import Application.Security.Auth (renderJsonError, renderJsonSuccess, requireJwtTenantId)

instance Controller ZonesController where
    action ZonesAction = do
        _ <- requireJwtTenantId
        zones <- query @Zone |> orderByAsc #name |> fetch
        renderJson (map zoneToPayload zones)

    action CreateZoneAction = do
        _ <- requireJwtTenantId
        rawBody <- getRequestBody
        case Aeson.decode rawBody :: Maybe ZonePayload of
            Nothing ->
                renderJsonError status400 "Invalid zone request format"
            Just payload -> do
                created <- newRecord @Zone
                    |> set #name payload.zoneName
                    |> set #state payload.zoneState
                    |> createRecord
                renderJsonSuccess status201 (UUID.toText (unpackId created.id))
