module Application.Security.Auth
    ( requireJwtTenantId
    , renderJsonError
    , renderJsonSuccess
    ) where

import IHP.ControllerPrelude
import Generated.Types
import qualified Data.Aeson as Aeson
import Data.Aeson ((.=))
import qualified Data.UUID as UUID
import Network.HTTP.Types.Status (Status, status401)
import Network.Wai (responseLBS)
import Application.Security.Jwt

renderJsonError :: (?request :: Request, ?respond :: Respond) => Status -> Text -> IO a
renderJsonError statusCode msg =
    respondAndExit $ responseLBS
        statusCode
        [("Content-Type", "application/json")]
        (Aeson.encode (Aeson.object ["error" .= msg]))

renderJsonSuccess :: (?request :: Request, ?respond :: Respond) => Status -> Text -> IO a
renderJsonSuccess statusCode msg =
    respondAndExit $ responseLBS
        statusCode
        [("Content-Type", "application/json")]
        (Aeson.encode (Aeson.object ["success" .= msg]))

-- | Validates the Authorization Bearer JWT and returns the authenticated Tenant Id.
-- Immediately terminates the request with 401 Unauthorized on missing, expired, or invalid tokens.
requireJwtTenantId :: (?request :: Request, ?respond :: Respond) => IO (Id Tenant)
requireJwtTenantId = do
    case getHeader "Authorization" of
        Nothing -> renderJsonError status401 "Unauthorized"
        Just authHeader -> do
            secret <- getJwtSecret
            let tokenText = extractBearerToken authHeader
            maybePayload <- decodeJwtToken secret tokenText
            case maybePayload of
                Nothing -> renderJsonError status401 "Unauthorized"
                Just payload ->
                    case UUID.fromText payload.user of
                        Nothing -> renderJsonError status401 "Unauthorized"
                        Just uuid -> pure (Id uuid)
