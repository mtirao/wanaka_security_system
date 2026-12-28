module Web.Controller.Messages where

import Web.Controller.Prelude
import qualified Data.Aeson as Aeson
import qualified Data.UUID as UUID
import Network.HTTP.Types.Status (status201, status400, status404)
import Application.Api.Models (MessagePayload (..), messageToPayload)
import Application.Security.Auth (renderJsonError, renderJsonSuccess, requireJwtTenantId)

instance Controller MessagesController where
    action MessagesAction = do
        _ <- requireJwtTenantId
        messages <- query @Message |> orderByDesc #createdAt |> fetch
        renderJson (map messageToPayload messages)

    action ShowMessageAction { messageId } = do
        _ <- requireJwtTenantId
        maybeMessage <- fetchOneOrNothing messageId
        case maybeMessage of
            Nothing ->
                renderJsonError status404 "Message not found"
            Just message ->
                renderJson (messageToPayload message)

    action CreateMessageAction = do
        _ <- requireJwtTenantId
        rawBody <- getRequestBody
        case Aeson.decode rawBody :: Maybe MessagePayload of
            Nothing ->
                renderJsonError status400 "Invalid message request format"
            Just payload -> do
                created <- newRecord @Message
                    |> set #content payload.messageContent
                    |> set #messageType payload.messageType
                    |> createRecord
                renderJsonSuccess status201 (UUID.toText (unpackId created.id))
