module Application.Api.Models
    ( -- * Request / Response DTOs (compatible with legacy /api/wanaka/* JSON contract)
      TenantCreateRequest (..)
    , ProfilePayload (..)
    , ActivityPayload (..)
    , MessagePayload (..)
    , ZonePayload (..)
    , SensorPayload (..)
    , RelationPayload (..)
      -- * Record <-> DTO mappers
    , profileToPayload
    , activityToPayload
    , messageToPayload
    , zoneToPayload
    , sensorToPayload
    , relationToPayload
      -- * Enum JSON codecs
    , activityContentToText
    , textToActivityContent
    , messageTypeToText
    , textToMessageType
    , zoneStateToText
    , textToZoneState
    , sensorTypeToText
    , textToSensorType
    , sensorStatusToText
    , textToSensorStatus
    , isArmedActivityContent
    ) where

import IHP.Prelude
import Generated.Types
import qualified Data.Aeson as Aeson
import Data.Aeson ((.:), (.:?), (.=))
import Data.Time.Clock.POSIX (utcTimeToPOSIXSeconds)
import Data.UUID (UUID)
import IHP.ModelSupport (unpackId)

-- ---------------------------------------------------------------------------
-- Enum mappings (preserving exact legacy API wire format)
-- ---------------------------------------------------------------------------

activityContentToText :: ActivityContent -> Text
activityContentToText = \case
    ActivityArmed -> "ARMED"
    ActivityStay -> "STAY"
    ActivityAway -> "AWAY"
    ActivityCustom -> "CUSTOM"
    ActivityDisarmed -> "DISARMED"

textToActivityContent :: Text -> Maybe ActivityContent
textToActivityContent = \case
    "ARMED" -> Just ActivityArmed
    "STAY" -> Just ActivityStay
    "AWAY" -> Just ActivityAway
    "CUSTOM" -> Just ActivityCustom
    "DISARMED" -> Just ActivityDisarmed
    _ -> Nothing

isArmedActivityContent :: ActivityContent -> Bool
isArmedActivityContent = \case
    ActivityArmed -> True
    ActivityStay -> True
    ActivityAway -> True
    ActivityCustom -> True
    ActivityDisarmed -> False

messageTypeToText :: MessageType -> Text
messageTypeToText = \case
    MessageInfo -> "INFO"
    MessageFail -> "ERROR"
    MessageWarn -> "WARN"
    MessageAlert -> "ALERT"

textToMessageType :: Text -> Maybe MessageType
textToMessageType = \case
    "INFO" -> Just MessageInfo
    "ERROR" -> Just MessageFail
    "FAIL" -> Just MessageFail
    "WARN" -> Just MessageWarn
    "WARNING" -> Just MessageWarn
    "ALERT" -> Just MessageAlert
    _ -> Nothing

zoneStateToText :: ZoneState -> Text
zoneStateToText = \case
    ZoneEnabled -> "ENABLED"
    ZoneDisabled -> "DISABLED"

textToZoneState :: Text -> Maybe ZoneState
textToZoneState = \case
    "ENABLED" -> Just ZoneEnabled
    "DISABLED" -> Just ZoneDisabled
    _ -> Nothing

sensorTypeToText :: SensorType -> Text
sensorTypeToText = \case
    SensorDoor -> "DOOR"
    SensorWindow -> "WINDOW"
    SensorMotion -> "MOTION"
    SensorSmoke -> "SMOKE"
    SensorSiren -> "SIREN"

textToSensorType :: Text -> Maybe SensorType
textToSensorType = \case
    "DOOR" -> Just SensorDoor
    "WINDOW" -> Just SensorWindow
    "MOTION" -> Just SensorMotion
    "SMOKE" -> Just SensorSmoke
    "SIREN" -> Just SensorSiren
    _ -> Nothing

sensorStatusToText :: SensorStatus -> Text
sensorStatusToText = \case
    SensorActive -> "ACTIVE"
    SensorInactive -> "INACTIVE"
    SensorTriggered -> "TRIGGERED"
    SensorMalfunctioning -> "MALFUNCTIONING"

textToSensorStatus :: Text -> Maybe SensorStatus
textToSensorStatus = \case
    "ACTIVE" -> Just SensorActive
    "INACTIVE" -> Just SensorInactive
    "TRIGGERED" -> Just SensorTriggered
    "MALFUNCTIONING" -> Just SensorMalfunctioning
    _ -> Nothing

-- ---------------------------------------------------------------------------
-- Tenant DTO
-- ---------------------------------------------------------------------------

data TenantCreateRequest = TenantCreateRequest
    { user :: !Text
    , password :: !Text
    } deriving (Eq, Show)

instance Aeson.FromJSON TenantCreateRequest where
    parseJSON = Aeson.withObject "TenantCreateRequest" \v ->
        TenantCreateRequest
            <$> v .: "user"
            <*> v .: "password"

-- ---------------------------------------------------------------------------
-- Profile DTO
-- ---------------------------------------------------------------------------

data ProfilePayload = ProfilePayload
    { cellPhone :: !Text
    , email :: !Text
    , firstName :: !Text
    , lastName :: !Text
    , phone :: !Text
    , gender :: !Text
    , address :: !Text
    , city :: !Text
    , profileId :: !(Maybe UUID)
    } deriving (Eq, Show)

instance Aeson.FromJSON ProfilePayload where
    parseJSON = Aeson.withObject "ProfilePayload" \v ->
        ProfilePayload
            <$> v .: "cellphone"
            <*> v .: "email"
            <*> v .: "firstname"
            <*> v .: "lastname"
            <*> (fromMaybe "" <$> v .:? "phone")
            <*> (fromMaybe "" <$> v .:? "gender")
            <*> (fromMaybe "" <$> v .:? "address")
            <*> (fromMaybe "" <$> v .:? "city")
            <*> v .:? "profileId"

instance Aeson.ToJSON ProfilePayload where
    toJSON ProfilePayload {..} =
        Aeson.object
            [ "cellphone" .= cellPhone
            , "email" .= email
            , "firstname" .= firstName
            , "lastname" .= lastName
            , "phone" .= phone
            , "gender" .= gender
            , "address" .= address
            , "city" .= city
            , "profileid" .= profileId
            ]

profileToPayload :: Profile -> ProfilePayload
profileToPayload p =
    ProfilePayload
        { cellPhone = p.cellPhone
        , email = p.email
        , firstName = p.firstName
        , lastName = p.lastName
        , phone = p.phone
        , gender = p.gender
        , address = p.address
        , city = p.city
        , profileId = Just (unpackId p.tenantId)
        }

-- ---------------------------------------------------------------------------
-- Activity DTO
-- ---------------------------------------------------------------------------

data ActivityPayload = ActivityPayload
    { activityContent :: !ActivityContent
    , activityDate :: !(Maybe Int64)
    , activityId :: !(Maybe UUID)
    } deriving (Eq, Show)

instance Aeson.FromJSON ActivityPayload where
    parseJSON = Aeson.withObject "ActivityPayload" \v -> do
        rawContent <- v .: "activityContent"
        content <- case textToActivityContent rawContent of
            Just c -> pure c
            Nothing -> fail ("Unknown ActivityContent: " <> cs rawContent)
        ActivityPayload content
            <$> v .:? "activityDate"
            <*> v .:? "activityId"

instance Aeson.ToJSON ActivityPayload where
    toJSON ActivityPayload {..} =
        Aeson.object
            [ "activityId" .= activityId
            , "activityContent" .= activityContentToText activityContent
            , "activityDate" .= activityDate
            ]

activityToPayload :: Activity -> ActivityPayload
activityToPayload a =
    ActivityPayload
        { activityContent = a.content
        , activityDate = Just (round (utcTimeToPOSIXSeconds a.createdAt))
        , activityId = Just (unpackId a.id)
        }

-- ---------------------------------------------------------------------------
-- Message DTO
-- ---------------------------------------------------------------------------

data MessagePayload = MessagePayload
    { messageContent :: !Text
    , messageDate :: !(Maybe Int64)
    , messageType :: !MessageType
    , messageId :: !(Maybe UUID)
    } deriving (Eq, Show)

instance Aeson.FromJSON MessagePayload where
    parseJSON = Aeson.withObject "MessagePayload" \v -> do
        content <- v .: "messageContent"
        dateVal <- v .:? "messageDate"
        rawType <- v .: "messageType"
        mType <- case textToMessageType rawType of
            Just t -> pure t
            Nothing -> fail ("Unknown MessageType: " <> cs rawType)
        mId <- v .:? "messageId"
        pure MessagePayload
            { messageContent = content
            , messageDate = dateVal
            , messageType = mType
            , messageId = mId
            }

instance Aeson.ToJSON MessagePayload where
    toJSON MessagePayload {..} =
        Aeson.object
            [ "messageId" .= messageId
            , "messageContent" .= messageContent
            , "messageDate" .= messageDate
            , "messageType" .= messageTypeToText messageType
            ]

messageToPayload :: Message -> MessagePayload
messageToPayload m =
    MessagePayload
        { messageContent = m.content
        , messageDate = Just (round (utcTimeToPOSIXSeconds m.createdAt))
        , messageType = m.messageType
        , messageId = Just (unpackId m.id)
        }

-- ---------------------------------------------------------------------------
-- Zone DTO
-- ---------------------------------------------------------------------------

data ZonePayload = ZonePayload
    { zoneState :: !ZoneState
    , zoneName :: !Text
    , zoneId :: !(Maybe UUID)
    } deriving (Eq, Show)

instance Aeson.FromJSON ZonePayload where
    parseJSON = Aeson.withObject "ZonePayload" \v -> do
        rawState <- v .: "state"
        st <- case textToZoneState rawState of
            Just s -> pure s
            Nothing -> fail ("Unknown ZoneState: " <> cs rawState)
        name <- v .: "name"
        zId <- v .:? "zoneId"
        pure ZonePayload { zoneState = st, zoneName = name, zoneId = zId }

instance Aeson.ToJSON ZonePayload where
    toJSON ZonePayload {..} =
        Aeson.object
            [ "state" .= zoneStateToText zoneState
            , "name" .= zoneName
            , "id" .= zoneId
            ]

zoneToPayload :: Zone -> ZonePayload
zoneToPayload z =
    ZonePayload
        { zoneState = z.state
        , zoneName = z.name
        , zoneId = Just (unpackId z.id)
        }

-- ---------------------------------------------------------------------------
-- Sensor DTO
-- ---------------------------------------------------------------------------

data SensorPayload = SensorPayload
    { sensorStatus :: !SensorStatus
    , sensorType :: !SensorType
    , sensorLocation :: !Text
    , sensorName :: !(Maybe Text)
    , sensorRecordId :: !(Maybe UUID)
    , physicalSensorId :: !(Maybe UUID)
    } deriving (Eq, Show)

instance Aeson.FromJSON SensorPayload where
    parseJSON = Aeson.withObject "SensorPayload" \v -> do
        rawStatus <- v .: "status"
        st <- case textToSensorStatus rawStatus of
            Just s -> pure s
            Nothing -> fail ("Unknown SensorStatus: " <> cs rawStatus)
        rawType <- v .: "type"
        ty <- case textToSensorType rawType of
            Just t -> pure t
            Nothing -> fail ("Unknown SensorType: " <> cs rawType)
        loc <- v .: "location"
        mName <- v .:? "name"
        recId <- v .:? "id"
        physId <- v .:? "sensorId"
        pure SensorPayload
            { sensorStatus = st
            , sensorType = ty
            , sensorLocation = loc
            , sensorName = mName
            , sensorRecordId = recId
            , physicalSensorId = physId
            }

instance Aeson.ToJSON SensorPayload where
    toJSON SensorPayload {..} =
        Aeson.object
            [ "id" .= sensorRecordId
            , "sensorId" .= physicalSensorId
            , "name" .= sensorName
            , "type" .= sensorTypeToText sensorType
            , "location" .= sensorLocation
            , "status" .= sensorStatusToText sensorStatus
            ]

sensorToPayload :: Sensor -> SensorPayload
sensorToPayload s =
    SensorPayload
        { sensorStatus = s.status
        , sensorType = s.sensorType
        , sensorLocation = s.location
        , sensorName = if null s.name then Nothing else Just s.name
        , sensorRecordId = Just (unpackId s.id)
        , physicalSensorId = Just s.sensorId
        }

-- ---------------------------------------------------------------------------
-- Relation (Zone <-> Sensor) DTO
-- ---------------------------------------------------------------------------

data RelationPayload = RelationPayload
    { relationZoneId :: !UUID
    , relationSensorId :: !UUID
    } deriving (Eq, Show)

instance Aeson.FromJSON RelationPayload where
    parseJSON = Aeson.withObject "RelationPayload" \v ->
        RelationPayload
            <$> v .: "zone"
            <*> v .: "sensor"

instance Aeson.ToJSON RelationPayload where
    toJSON RelationPayload {..} =
        Aeson.object
            [ "sensor" .= relationSensorId
            , "zone" .= relationZoneId
            ]

relationToPayload :: ZoneSensor -> RelationPayload
relationToPayload zs =
    RelationPayload
        { relationZoneId = unpackId zs.zoneId
        , relationSensorId = unpackId zs.sensorId
        }
