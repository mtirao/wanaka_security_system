module Web.Controller.Sessions where

import Web.Controller.Prelude
import qualified Data.Text as Text
import IHP.AuthSupport.Authentication (verifyPassword)
import Application.Security.Bootstrap (ensureAdminExists)
import Application.Security.Session
import Web.View.Sessions.New

instance Controller SessionsController where
    action NewSessionAction = do
        ensureAdminExists
        alreadyLoggedIn <- currentTenantOrNothing
        case alreadyLoggedIn of
            Just _ -> redirectToPath "/"
            Nothing -> do
                (maybeSuccess, maybeError) <- popFlashMessages
                let prefillUsername = ""
                render NewSessionView { .. }

    action CreateSessionAction = do
        ensureAdminExists
        let username = Text.strip (paramOrDefault @Text "" "username")
        let password = paramOrDefault @Text "" "password"
        maybeTenant <- query @Tenant |> filterWhere (#username, username) |> fetchOneOrNothing
        case maybeTenant of
            Just tenant | tenant.status == "enabled" && verifyPassword tenant password -> do
                loginWebTenant tenant
                setFlashSuccess ("Signed in as " <> tenant.username <> ".")
                redirectToPath "/"
            Just tenant | tenant.status /= "enabled" -> do
                let maybeSuccess = Nothing
                let maybeError = Just "This account has been disabled by an administrator."
                let prefillUsername = username
                render NewSessionView { .. }
            _ -> do
                let maybeSuccess = Nothing
                let maybeError = Just "Invalid username or password."
                let prefillUsername = username
                render NewSessionView { .. }

    action DeleteSessionAction = do
        logoutWebTenant
        setFlashSuccess "You have been signed out."
        redirectToPath "/login"
