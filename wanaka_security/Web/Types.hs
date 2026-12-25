module Web.Types where

import IHP.Prelude
import IHP.ModelSupport
import Generated.Types

data WebApplication = WebApplication deriving (Eq, Show)

data StaticController
    = WelcomeAction
    deriving (Eq, Show, Data)

data AccountsController
    = LoginAction
    | CreateTenantAction
    deriving (Eq, Show, Data)

data ProfilesController
    = ShowProfileAction
    | CreateProfileAction
    | UpdateProfileAction
    deriving (Eq, Show, Data)

data ActivitiesController
    = ActivitiesAction
    | ShowActivityAction { activityId :: !(Id Activity) }
    | CreateActivityAction
    | DeleteActivityAction { activityId :: !(Id Activity) }
    deriving (Eq, Show, Data)

data MessagesController
    = MessagesAction
    | ShowMessageAction { messageId :: !(Id Message) }
    | CreateMessageAction
    deriving (Eq, Show, Data)

data ZonesController
    = ZonesAction
    | CreateZoneAction
    deriving (Eq, Show, Data)

data SensorsController
    = SensorsAction
    | SensorsByZoneAction { zoneId :: !(Id Zone) }
    | CreateSensorAction
    deriving (Eq, Show, Data)

data RelationsController
    = RelationsAction
    | CreateRelationAction
    deriving (Eq, Show, Data)
