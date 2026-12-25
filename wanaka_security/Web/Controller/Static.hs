module Web.Controller.Static where

import Web.Controller.Prelude
import Web.View.Static.Welcome
import Application.Mqtt.Subscriber (isSystemArmed)

instance Controller StaticController where
    action WelcomeAction = do
        armed <- isSystemArmed
        latestActivity <- query @Activity |> orderByDesc #createdAt |> fetchOneOrNothing
        sensorCount <- query @Sensor |> fetchCount
        zoneCount <- query @Zone |> fetchCount
        recentMessages <- query @Message |> orderByDesc #createdAt |> limit 20 |> fetch
        render WelcomeView { .. }
