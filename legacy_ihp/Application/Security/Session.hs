module Application.Security.Session
    ( sessionTenantKey
    , currentTenantOrNothing
    , requireWebTenant
    , requireOperatorTenant
    , requireAdminTenant
    , loginWebTenant
    , logoutWebTenant
    , setFlashSuccess
    , setFlashError
    , popFlashMessages
    , roleLabel
    , textToTenantRole
    , tenantRoleToValue
    , isAdmin
    , canOperate
    ) where

import IHP.ControllerPrelude
import IHP.ModelSupport (unpackId)
import Generated.Types
import qualified Data.UUID as UUID
import Network.HTTP.Types.Status (status302)
import Network.Wai (responseLBS)

redirectAndExit :: (?request :: Request, ?respond :: Respond) => ByteString -> IO a
redirectAndExit target =
    respondAndExit (responseLBS status302 [("Location", target)] "")

sessionTenantKey :: ByteString
sessionTenantKey = "wanakaTenantId"

flashSuccessKey :: ByteString
flashSuccessKey = "wanakaFlashSuccess"

flashErrorKey :: ByteString
flashErrorKey = "wanakaFlashError"

setFlashSuccess :: (?request :: Request) => Text -> IO ()
setFlashSuccess = setSession flashSuccessKey

setFlashError :: (?request :: Request) => Text -> IO ()
setFlashError = setSession flashErrorKey

popFlashMessages :: (?request :: Request) => IO (Maybe Text, Maybe Text)
popFlashMessages = do
    okMsg <- getSessionAndClear @Text flashSuccessKey
    errMsg <- getSessionAndClear @Text flashErrorKey
    pure (okMsg, errMsg)

loginWebTenant :: (?request :: Request) => Tenant -> IO ()
loginWebTenant tenant =
    setSession sessionTenantKey (UUID.toText (unpackId tenant.id))

logoutWebTenant :: (?request :: Request) => IO ()
logoutWebTenant =
    deleteSession sessionTenantKey

currentTenantOrNothing :: (?request :: Request, ?modelContext :: ModelContext) => IO (Maybe Tenant)
currentTenantOrNothing = do
    maybeIdText <- getSession @Text sessionTenantKey
    case maybeIdText >>= UUID.fromText of
        Nothing -> pure Nothing
        Just uuid -> do
            maybeTenant <- fetchOneOrNothing (Id uuid :: Id Tenant)
            pure $ case maybeTenant of
                Just t | t.status == "enabled" -> Just t
                _ -> Nothing

requireWebTenant :: (?context :: ControllerContext, ?request :: Request, ?respond :: Respond, ?modelContext :: ModelContext) => IO Tenant
requireWebTenant = do
    maybeTenant <- currentTenantOrNothing
    case maybeTenant of
        Just tenant -> pure tenant
        Nothing -> do
            setFlashError "Please sign in to access Wanaka Security."
            redirectAndExit "/login"

requireOperatorTenant :: (?context :: ControllerContext, ?request :: Request, ?respond :: Respond, ?modelContext :: ModelContext) => IO Tenant
requireOperatorTenant = do
    tenant <- requireWebTenant
    if canOperate tenant
        then pure tenant
        else do
            setFlashError "Your account has view-only access and cannot modify alarm state or devices."
            redirectAndExit "/"

requireAdminTenant :: (?context :: ControllerContext, ?request :: Request, ?respond :: Respond, ?modelContext :: ModelContext) => IO Tenant
requireAdminTenant = do
    tenant <- requireWebTenant
    if isAdmin tenant
        then pure tenant
        else do
            setFlashError "Administrator access is required for user management."
            redirectAndExit "/"

isAdmin :: Tenant -> Bool
isAdmin t = t.role_ == RoleAdmin

canOperate :: Tenant -> Bool
canOperate t = t.role_ == RoleAdmin || t.role_ == RoleOperator

roleLabel :: TenantRole -> Text
roleLabel = \case
    RoleAdmin -> "Admin"
    RoleOperator -> "Operator"
    RoleViewer -> "Viewer"

tenantRoleToValue :: TenantRole -> Text
tenantRoleToValue = \case
    RoleAdmin -> "ADMIN"
    RoleOperator -> "OPERATOR"
    RoleViewer -> "VIEWER"

textToTenantRole :: Text -> Maybe TenantRole
textToTenantRole = \case
    "ADMIN" -> Just RoleAdmin
    "OPERATOR" -> Just RoleOperator
    "VIEWER" -> Just RoleViewer
    _ -> Nothing
