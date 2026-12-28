module Application.Security.Jwt
    ( JwtPayload (..)
    , TokenResponse (..)
    , getJwtSecret
    , createJwtToken
    , decodeJwtToken
    , extractBearerToken
    , extractBasicAuthHeader
    ) where

import IHP.Prelude
import qualified Data.Aeson as Aeson
import Data.Aeson ((.:), (.=))
import qualified Data.ByteString as BS
import qualified Data.ByteString.Base64 as Base64
import qualified Data.ByteString.Lazy as LBS
import qualified Data.Text as Text
import qualified Data.Text.Encoding as TextEncoding
import Data.Time.Clock.POSIX (getPOSIXTime)
import qualified Jose.Jwa as Jwa
import qualified Jose.Jws as Jws
import qualified Jose.Jwt as Jwt
import System.Environment (lookupEnv)

data JwtPayload = JwtPayload
    { user :: !Text
    , exp :: !Int64
    } deriving (Eq, Show)

instance Aeson.ToJSON JwtPayload where
    toJSON JwtPayload { user, exp } =
        Aeson.object
            [ "user" .= user
            , "exp" .= exp
            ]

instance Aeson.FromJSON JwtPayload where
    parseJSON = Aeson.withObject "JwtPayload" \v ->
        JwtPayload
            <$> v .: "user"
            <*> v .: "exp"

data TokenResponse = TokenResponse
    { accessToken :: !Text
    , tokenType :: !Text
    , refreshToken :: !Text
    } deriving (Eq, Show)

instance Aeson.ToJSON TokenResponse where
    toJSON TokenResponse { accessToken, tokenType, refreshToken } =
        Aeson.object
            [ "accesstoken" .= accessToken
            , "tokentype" .= tokenType
            , "refreshtoken" .= refreshToken
            ]

-- | Reads the HMAC-SHA256 signing secret from WANAKA_JWT_SECRET.
-- Falls back to a local development key only when unset.
getJwtSecret :: IO ByteString
getJwtSecret = do
    maybeSecret <- lookupEnv "WANAKA_JWT_SECRET"
    pure $ case maybeSecret of
        Just secret | not (null secret) -> TextEncoding.encodeUtf8 (cs secret)
        _ -> "wanaka-dev-jwt-secret-override-in-production"

-- | Token lifetime in seconds (10 days, matching legacy behavior).
defaultTokenTtlSeconds :: Int64
defaultTokenTtlSeconds = 864000

-- | Signs an HS256 JWT token for the given tenant UUID text.
createJwtToken :: ByteString -> Text -> IO (Either Text TokenResponse)
createJwtToken secret userIdText = do
    nowSeconds <- floor <$> getPOSIXTime
    let expiresAt = nowSeconds + defaultTokenTtlSeconds
    let payloadBytes = LBS.toStrict (Aeson.encode (JwtPayload userIdText expiresAt))
    pure $ case Jws.hmacEncode Jwa.HS256 secret payloadBytes of
        Left err -> Left ("Failed to sign JWT: " <> tshow err)
        Right (Jwt.Jwt encodedJwt) ->
            Right TokenResponse
                { accessToken = TextEncoding.decodeUtf8 encodedJwt
                , tokenType = "JWT"
                , refreshToken = ""
                }

-- | Verifies signature and expiration of an HS256 JWT token.
decodeJwtToken :: ByteString -> Text -> IO (Maybe JwtPayload)
decodeJwtToken secret tokenText = do
    let rawToken = TextEncoding.encodeUtf8 tokenText
    case Jws.hmacDecode secret rawToken of
        Left _ -> pure Nothing
        Right (_, payloadBytes) ->
            case Aeson.decode (LBS.fromStrict payloadBytes) of
                Nothing -> pure Nothing
                Just payload -> do
                    nowSeconds <- floor <$> getPOSIXTime
                    if payload.exp >= nowSeconds
                        then pure (Just payload)
                        else pure Nothing

-- | Extracts the raw token from an Authorization header ("Bearer <token>" or raw "<token>").
extractBearerToken :: ByteString -> Text
extractBearerToken headerVal =
    let decoded = Text.strip (TextEncoding.decodeUtf8 headerVal)
    in fromMaybe decoded (Text.stripPrefix "Bearer " decoded)

-- | Parses an HTTP Basic Authorization header into (username, password).
extractBasicAuthHeader :: ByteString -> Maybe (Text, Text)
extractBasicAuthHeader headerVal = do
    let decoded = Text.strip (TextEncoding.decodeUtf8 headerVal)
    encodedCreds <- Text.stripPrefix "Basic " decoded
    rawCreds <- either (const Nothing) Just (Base64.decode (TextEncoding.encodeUtf8 encodedCreds))
    let credsText = TextEncoding.decodeUtf8 rawCreds
    let (userPart, rest) = Text.breakOn ":" credsText
    passwordPart <- Text.stripPrefix ":" rest
    pure (userPart, passwordPart)
