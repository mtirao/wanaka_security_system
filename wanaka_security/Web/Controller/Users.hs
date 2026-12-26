module Web.Controller.Users where

import Web.Controller.Prelude
import qualified Data.Text as Text
import IHP.AuthSupport.Authentication (hashPassword)
import Application.Security.Session
import Web.View.Users.Index

instance Controller UsersController where
    action UsersAction = do
        currentTenant <- requireAdminTenant
        (maybeSuccess, maybeError) <- popFlashMessages
        allTenants <- query @Tenant |> orderByAsc #username |> fetch
        render UsersView { .. }

    action CreateUiUserAction = do
        _ <- requireAdminTenant
        let username = Text.strip (paramOrDefault @Text "" "username")
        let password = paramOrDefault @Text "" "password"
        let rawRole = paramOrDefault @Text "OPERATOR" "role"
        if Text.null username || Text.length password < 6
            then do
                setFlashError "Username is required and password must be at least 6 characters."
                redirectToPath "/users"
            else do
                existing <- query @Tenant |> filterWhere (#username, username) |> fetchOneOrNothing
                case existing of
                    Just _ -> do
                        setFlashError ("Username '" <> username <> "' already exists.")
                        redirectToPath "/users"
                    Nothing -> do
                        let roleVal = fromMaybe RoleOperator (textToTenantRole rawRole)
                        hashed <- hashPassword password
                        _ <- newRecord @Tenant
                            |> set #username username
                            |> set #passwordHash hashed
                            |> set #role_ roleVal
                            |> set #status "enabled"
                            |> createRecord
                        setFlashSuccess ("Created user '" <> username <> "' (" <> roleLabel roleVal <> ").")
                        redirectToPath "/users"

    action UpdateUserRoleAction { tenantId } = do
        _ <- requireAdminTenant
        let rawRole = paramOrDefault @Text "VIEWER" "role"
        let nextRole = fromMaybe RoleViewer (textToTenantRole rawRole)
        maybeTarget <- fetchOneOrNothing tenantId
        case maybeTarget of
            Nothing -> do
                setFlashError "User not found."
                redirectToPath "/users"
            Just target -> do
                activeAdmins <- query @Tenant
                    |> filterWhere (#role_, RoleAdmin)
                    |> filterWhere (#status, "enabled")
                    |> fetch
                if target.role_ == RoleAdmin && nextRole /= RoleAdmin && length activeAdmins <= 1
                    then do
                        setFlashError "Cannot demote the last active Admin account."
                        redirectToPath "/users"
                    else do
                        _ <- target |> set #role_ nextRole |> updateRecord
                        setFlashSuccess ("Updated '" <> target.username <> "' to " <> roleLabel nextRole <> ".")
                        redirectToPath "/users"

    action ToggleUserStatusAction { tenantId } = do
        currentTenant <- requireAdminTenant
        if tenantId == currentTenant.id
            then do
                setFlashError "You cannot disable your own account."
                redirectToPath "/users"
            else do
                maybeTarget <- fetchOneOrNothing tenantId
                case maybeTarget of
                    Nothing -> do
                        setFlashError "User not found."
                        redirectToPath "/users"
                    Just target -> do
                        let nextStatus :: Text
                            nextStatus = if target.status == "enabled" then "disabled" else "enabled"
                        activeAdmins <- query @Tenant
                            |> filterWhere (#role_, RoleAdmin)
                            |> filterWhere (#status, "enabled")
                            |> fetch
                        if target.role_ == RoleAdmin && nextStatus == "disabled" && length activeAdmins <= 1
                            then do
                                setFlashError "Cannot disable the last active Admin account."
                                redirectToPath "/users"
                            else do
                                _ <- target |> set #status nextStatus |> updateRecord
                                setFlashSuccess ("Account '" <> target.username <> "' is now " <> nextStatus <> ".")
                                redirectToPath "/users"

    action ResetUserPasswordAction { tenantId } = do
        _ <- requireAdminTenant
        let newPass = paramOrDefault @Text "" "password"
        if Text.length newPass < 6
            then do
                setFlashError "New password must be at least 6 characters."
                redirectToPath "/users"
            else do
                maybeTarget <- fetchOneOrNothing tenantId
                case maybeTarget of
                    Nothing -> do
                        setFlashError "User not found."
                        redirectToPath "/users"
                    Just target -> do
                        hashed <- hashPassword newPass
                        _ <- target |> set #passwordHash hashed |> updateRecord
                        setFlashSuccess ("Password updated for '" <> target.username <> "'.")
                        redirectToPath "/users"
