module Web.Types where

import IHP.Prelude
import IHP.ModelSupport
import Generated.Types

data WebApplication = WebApplication deriving (Eq, Show)

data SessionsController
    = NewSessionAction
    | CreateSessionAction
    | DeleteSessionAction
    deriving (Eq, Show, Data)

data DashboardController
    = DashboardAction
    | ArmStayAction
    | ArmAwayAction
    | ArmCustomAction
    | DisarmAction
    | ArmStatusAction
    | DismissArmAlertAction
    | DashboardLiveAction
    | AcknowledgeSensorEventAction { eventId :: !(Id SensorEvent) }
    | ClearAllSensorEventsAction
    deriving (Eq, Show, Data)

data DevicesController
    = DevicesAction
    | CreateUiZoneAction
    | ToggleZoneStateAction { zoneId :: !(Id Zone) }
    | UpdateZonePresetsAction { zoneId :: !(Id Zone) }
    | AttachSensorToZoneAction { zoneId :: !(Id Zone) }
    | DetachSensorFromZoneAction { zoneId :: !(Id Zone), sensorId :: !(Id Sensor) }
    | CreateUiSensorAction
    | AutoConfigureSensorsAction
    | UpdateSensorPresetsAction { sensorId :: !(Id Sensor) }
    deriving (Eq, Show, Data)

data UsersController
    = UsersAction
    | CreateUiUserAction
    | UpdateUserRoleAction { tenantId :: !(Id Tenant) }
    | ToggleUserStatusAction { tenantId :: !(Id Tenant) }
    | ResetUserPasswordAction { tenantId :: !(Id Tenant) }
    deriving (Eq, Show, Data)

-- Legacy-compatible JSON REST API controllers (/api/wanaka/*)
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
