module Web.Controller.Activities where

import Web.Controller.Prelude
import qualified Data.Aeson as Aeson
import qualified Data.UUID as UUID
import Network.HTTP.Types.Status (status200, status201, status400, status404)
import Application.Api.Models (ActivityPayload (..), activityToPayload)
import Application.Security.Auth (renderJsonError, renderJsonSuccess, requireJwtTenantId)

instance Controller ActivitiesController where
    action ActivitiesAction = do
        _ <- requireJwtTenantId
        activities <- query @Activity |> orderByDesc #createdAt |> fetch
        renderJson (map activityToPayload activities)

    action ShowActivityAction { activityId } = do
        _ <- requireJwtTenantId
        maybeActivity <- fetchOneOrNothing activityId
        case maybeActivity of
            Nothing ->
                renderJsonError status404 "Activity not found"
            Just activity ->
                renderJson (activityToPayload activity)

    action CreateActivityAction = do
        tenantId <- requireJwtTenantId
        rawBody <- getRequestBody
        case Aeson.decode rawBody :: Maybe ActivityPayload of
            Nothing ->
                renderJsonError status400 "Invalid activity request format"
            Just payload -> do
                -- Legacy semantics: activities stores the current system arm state
                created <- withTransaction do
                    existing <- query @Activity |> fetch
                    deleteRecords existing
                    newRecord @Activity
                        |> set #content payload.activityContent
                        |> set #tenantId (Just tenantId)
                        |> createRecord
                renderJsonSuccess status201 (UUID.toText (unpackId created.id))

    action DeleteActivityAction { activityId } = do
        _ <- requireJwtTenantId
        maybeActivity <- fetchOneOrNothing activityId
        case maybeActivity of
            Nothing ->
                renderJsonError status404 "Activity not found"
            Just activity -> do
                deleteRecord activity
                renderJsonWithStatusCode status200 (unpackId activityId)
