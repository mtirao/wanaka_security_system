module Main where

import IHP.Prelude
import IHP.FrameworkConfig
import IHP.ModelSupport (withModelContext)
import IHP.RouterSupport
import qualified IHP.Server
import Control.Concurrent (killThread)
import Control.Exception (bracket)
import System.Environment (lookupEnv)

import Config
import Web.FrontController ()
import Web.Types
import Application.Mqtt.Subscriber (startMqttSubscriber)

instance FrontController RootApplication where
    controllers =
        [ mountFrontController WebApplication
        ]

main :: IO ()
main = do
    disableMqtt <- lookupEnv "DISABLE_MQTT"
    case disableMqtt of
        Just "1" ->
            IHP.Server.run config
        _ -> do
            frameworkConfig <- buildFrameworkConfig (\_ -> pure ()) config
            withModelContext frameworkConfig.databaseUrl frameworkConfig.logger \modelContext ->
                bracket
                    (startMqttSubscriber modelContext)
                    killThread
                    (\_ -> IHP.Server.run config)
