module Web.Controller.Accounts where

import Web.Controller.Prelude
import qualified Data.Aeson as Aeson
import qualified Data.UUID as UUID
import Network.HTTP.Types.Status (status200, status204, status400, status401, status403, status409, status500)
import Network.Wai (responseLBS)
import IHP.AuthSupport.Authentication (hashPassword, verifyPassword)
import Application.Api.Models (TenantCreateRequest (..))
import Application.Security.Auth (renderJsonError)
import Application.Security.Jwt (createJwtToken, extractBasicAuthHeader, getJwtSecret)

instance Controller AccountsController where
    action CreateTenantAction = do
        rawBody <- getRequestBody
        case Aeson.decode rawBody :: Maybe TenantCreateRequest of
            Nothing ->
                renderJsonError status400 "Invalid tenant request format"
            Just req -> do
                existing <- query @Tenant |> filterWhere (#username, req.user) |> fetchOneOrNothing
                case existing of
                    Just _ ->
                        renderJsonError status409 "Tenant username already exists"
                    Nothing -> do
                        hashed <- hashPassword req.password
                        _ <- newRecord @Tenant
                            |> set #username req.user
                            |> set #passwordHash hashed
                            |> set #status "enabled"
                            |> createRecord
                        respondAndExit $ responseLBS status204 [] ""

    action LoginAction = do
        case getHeader "Authorization" >>= extractBasicAuthHeader of
            Nothing ->
                renderJsonError status401 "Missing or invalid Basic Authorization header"
            Just (username, password) -> do
                maybeTenant <- query @Tenant |> filterWhere (#username, username) |> fetchOneOrNothing
                case maybeTenant of
                    Nothing ->
                        renderJsonError status403 "Invalid credentials"
                    Just tenant ->
                        if not (verifyPassword tenant password)
                            then renderJsonError status403 "Invalid credentials"
                            else do
                                secret <- getJwtSecret
                                tokenRes <- createJwtToken secret (UUID.toText (unpackId tenant.id))
                                case tokenRes of
                                    Left err ->
                                        renderJsonError status500 err
                                    Right tokenResponse ->
                                        renderJsonWithStatusCode status200 tokenResponse
