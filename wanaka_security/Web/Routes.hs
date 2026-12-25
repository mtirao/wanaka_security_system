module Web.Routes where

import IHP.RouterPrelude
import Generated.Types
import Web.Types

[routes|
StaticController
    GET    /                                 WelcomeAction
|]

[routes|
AccountsController
    POST   /api/wanaka/accounts/login        LoginAction
    POST   /api/wanaka/accounts/tenant       CreateTenantAction
|]

[routes|
ProfilesController
    GET    /api/wanaka/profile               ShowProfileAction
    POST   /api/wanaka/profile               CreateProfileAction
    PUT    /api/wanaka/profile               UpdateProfileAction
|]

[routes|
ActivitiesController
    GET    /api/wanaka/activity              ActivitiesAction
    GET    /api/wanaka/activity/{activityId} ShowActivityAction
    POST   /api/wanaka/activity              CreateActivityAction
    DELETE /api/wanaka/activity/{activityId} DeleteActivityAction
|]

[routes|
MessagesController
    GET    /api/wanaka/message               MessagesAction
    GET    /api/wanaka/message/{messageId}   ShowMessageAction
    POST   /api/wanaka/message               CreateMessageAction
|]

[routes|
ZonesController
    GET    /api/wanaka/zone                  ZonesAction
    POST   /api/wanaka/zone                  CreateZoneAction
|]

[routes|
SensorsController
    GET    /api/wanaka/sensor                SensorsAction
    GET    /api/wanaka/sensor/zone/{zoneId}  SensorsByZoneAction
    POST   /api/wanaka/sensor                CreateSensorAction
|]

[routes|
RelationsController
    GET    /api/wanaka/relation              RelationsAction
    POST   /api/wanaka/relation              CreateRelationAction
|]
