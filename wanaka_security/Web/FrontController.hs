module Web.FrontController where

import IHP.RouterPrelude
import Web.Controller.Prelude
import Web.View.Layout (defaultLayout)

import Web.Controller.Sessions
import Web.Controller.Dashboard
import Web.Controller.Devices
import Web.Controller.Users
import Web.Controller.Accounts
import Web.Controller.Profiles
import Web.Controller.Activities
import Web.Controller.Messages
import Web.Controller.Zones
import Web.Controller.Sensors
import Web.Controller.Relations

instance FrontController WebApplication where
    controllers =
        [ parseRoute @SessionsController
        , parseRoute @DashboardController
        , parseRoute @DevicesController
        , parseRoute @UsersController
        , parseRoute @AccountsController
        , parseRoute @ProfilesController
        , parseRoute @ActivitiesController
        , parseRoute @MessagesController
        , parseRoute @ZonesController
        , parseRoute @SensorsController
        , parseRoute @RelationsController
        ]

instance InitControllerContext WebApplication where
    initContext = do
        setLayout defaultLayout
