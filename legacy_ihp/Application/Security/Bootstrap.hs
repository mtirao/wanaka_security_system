module Application.Security.Bootstrap
    ( ensureAdminExists
    , defaultAdminUsername
    ) where

import IHP.Prelude
import IHP.ModelSupport
import IHP.QueryBuilder (query, filterWhere)
import IHP.Fetch (fetchOneOrNothing)
import IHP.AuthSupport.Authentication (hashPassword)
import Generated.Types
import System.Environment (lookupEnv)

defaultAdminUsername :: Text
defaultAdminUsername = "admin"

-- | Ensures at least one Administrator account exists for initial setup.
-- Credentials can be customized via WANAKA_ADMIN_USER and WANAKA_ADMIN_PASSWORD.
ensureAdminExists :: (?modelContext :: ModelContext) => IO ()
ensureAdminExists = do
    existingAdmin <- query @Tenant |> filterWhere (#role_, RoleAdmin) |> fetchOneOrNothing
    case existingAdmin of
        Just _ -> pure ()
        Nothing -> do
            adminUser <- maybe defaultAdminUsername cs <$> lookupEnv "WANAKA_ADMIN_USER"
            maybeEnvPass <- lookupEnv "WANAKA_ADMIN_PASSWORD"
            let adminPass = maybe "admin123" cs maybeEnvPass
            existingByName <- query @Tenant |> filterWhere (#username, adminUser) |> fetchOneOrNothing
            case existingByName of
                Just existing -> do
                    _ <- existing
                        |> set #role_ RoleAdmin
                        |> set #status "enabled"
                        |> updateRecord
                    putStrLn ("[Auth] Promoted existing user '" <> adminUser <> "' to Admin.")
                Nothing -> do
                    hashed <- hashPassword adminPass
                    _ <- newRecord @Tenant
                        |> set #username adminUser
                        |> set #passwordHash hashed
                        |> set #role_ RoleAdmin
                        |> set #status "enabled"
                        |> createRecord
                    putStrLn ("[Auth] Seeded initial Admin account '" <> adminUser <> "'." <>
                        if isNothing maybeEnvPass
                            then " Default password: 'admin123' (change it in Users & Access or set WANAKA_ADMIN_PASSWORD)."
                            else " Password loaded from WANAKA_ADMIN_PASSWORD.")
