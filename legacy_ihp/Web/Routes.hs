module Web.Routes where

import IHP.RouterPrelude
import Generated.Types
import Web.Types

[routes|
SessionsController
    GET    /login                                        NewSessionAction
    POST   /login                                        CreateSessionAction
    POST   /logout                                       DeleteSessionAction
|]

[routes|
DashboardController
    GET    /                                             DashboardAction
    POST   /arm/stay                                     ArmStayAction
    POST   /arm/away                                     ArmAwayAction
    POST   /arm/custom                                   ArmCustomAction
    POST   /disarm                                       DisarmAction
    GET    /arm/status                                   ArmStatusAction
    POST   /arm/dismiss-alert                            DismissArmAlertAction
    GET    /dashboard/live                               DashboardLiveAction
    POST   /events/{eventId}/acknowledge                 AcknowledgeSensorEventAction
    POST   /events/clear-all                             ClearAllSensorEventsAction
|]

[routes|
DevicesController
    GET    /zones                                        DevicesAction
    POST   /zones/create                                 CreateUiZoneAction
    POST   /zones/{zoneId}/toggle-state                  ToggleZoneStateAction
    POST   /zones/{zoneId}/presets                       UpdateZonePresetsAction
    POST   /zones/{zoneId}/attach-sensor                 AttachSensorToZoneAction
    POST   /zones/{zoneId}/detach-sensor/{sensorId}      DetachSensorFromZoneAction
    POST   /sensors/create                               CreateUiSensorAction
    POST   /sensors/auto-configure                       AutoConfigureSensorsAction
    POST   /sensors/{sensorId}/presets                   UpdateSensorPresetsAction
|]

[routes|
UsersController
    GET    /users                                        UsersAction
    POST   /users/create                                 CreateUiUserAction
    POST   /users/{tenantId}/role                        UpdateUserRoleAction
    POST   /users/{tenantId}/toggle                      ToggleUserStatusAction
    POST   /users/{tenantId}/password                    ResetUserPasswordAction
|]

[routes|
AccountsController
    POST   /api/wanaka/accounts/login                    LoginAction
    POST   /api/wanaka/accounts/tenant                   CreateTenantAction
|]

[routes|
ProfilesController
    GET    /api/wanaka/profile                           ShowProfileAction
    POST   /api/wanaka/profile                           CreateProfileAction
    PUT    /api/wanaka/profile                           UpdateProfileAction
|]

[routes|
ActivitiesController
    GET    /api/wanaka/activity                          ActivitiesAction
    GET    /api/wanaka/activity/{activityId}             ShowActivityAction
    POST   /api/wanaka/activity                          CreateActivityAction
    DELETE /api/wanaka/activity/{activityId}             DeleteActivityAction
|]

[routes|
MessagesController
    GET    /api/wanaka/message                           MessagesAction
    GET    /api/wanaka/message/{messageId}               ShowMessageAction
    POST   /api/wanaka/message                           CreateMessageAction
|]

[routes|
ZonesController
    GET    /api/wanaka/zone                              ZonesAction
    POST   /api/wanaka/zone                              CreateZoneAction
|]

[routes|
SensorsController
    GET    /api/wanaka/sensor                            SensorsAction
    GET    /api/wanaka/sensor/zone/{zoneId}              SensorsByZoneAction
    POST   /api/wanaka/sensor                            CreateSensorAction
|]

[routes|
RelationsController
    GET    /api/wanaka/relation                          RelationsAction
    POST   /api/wanaka/relation                          CreateRelationAction
|]
