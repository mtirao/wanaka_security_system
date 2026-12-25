module Web.Controller.Profiles where

import Web.Controller.Prelude
import qualified Data.Aeson as Aeson
import Network.HTTP.Types.Status (status204, status400, status404, status409)
import Network.Wai (responseLBS)
import Application.Api.Models (ProfilePayload (..), profileToPayload)
import Application.Security.Auth (renderJsonError, requireJwtTenantId)

instance Controller ProfilesController where
    action ShowProfileAction = do
        tenantId <- requireJwtTenantId
        maybeProfile <- query @Profile |> filterWhere (#tenantId, tenantId) |> fetchOneOrNothing
        case maybeProfile of
            Nothing ->
                renderJsonError status404 "Profile not found"
            Just profile ->
                renderJson (profileToPayload profile)

    action CreateProfileAction = do
        tenantId <- requireJwtTenantId
        rawBody <- getRequestBody
        case Aeson.decode rawBody :: Maybe ProfilePayload of
            Nothing ->
                renderJsonError status400 "Invalid profile request format"
            Just payload -> do
                existing <- query @Profile |> filterWhere (#tenantId, tenantId) |> fetchOneOrNothing
                case existing of
                    Just _ ->
                        renderJsonError status409 "Profile already exists for this tenant"
                    Nothing -> do
                        _ <- newRecord @Profile
                            |> set #tenantId tenantId
                            |> set #cellPhone payload.cellPhone
                            |> set #email payload.email
                            |> set #firstName payload.firstName
                            |> set #lastName payload.lastName
                            |> set #phone payload.phone
                            |> set #gender payload.gender
                            |> set #address payload.address
                            |> set #city payload.city
                            |> createRecord
                        respondAndExit $ responseLBS status204 [] ""

    action UpdateProfileAction = do
        tenantId <- requireJwtTenantId
        rawBody <- getRequestBody
        case Aeson.decode rawBody :: Maybe ProfilePayload of
            Nothing ->
                renderJsonError status400 "Invalid profile request format"
            Just payload -> do
                maybeProfile <- query @Profile |> filterWhere (#tenantId, tenantId) |> fetchOneOrNothing
                case maybeProfile of
                    Nothing ->
                        renderJsonError status404 "Profile not found"
                    Just profile -> do
                        _ <- profile
                            |> set #cellPhone payload.cellPhone
                            |> set #email payload.email
                            |> set #firstName payload.firstName
                            |> set #lastName payload.lastName
                            |> set #phone payload.phone
                            |> set #gender payload.gender
                            |> set #address payload.address
                            |> set #city payload.city
                            |> updateRecord
                        respondAndExit $ responseLBS status204 [] ""
