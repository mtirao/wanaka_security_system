module Web.View.Static.Welcome where

import Web.View.Prelude
import Application.Api.Models (activityContentToText, messageTypeToText)

data WelcomeView = WelcomeView
    { armed :: !Bool
    , latestActivity :: !(Maybe Activity)
    , sensorCount :: !Int
    , zoneCount :: !Int
    , recentMessages :: ![Message]
    }

instance View WelcomeView where
    html WelcomeView { .. } = [hsx|
        <section>
            <h1>Wanaka Security Hub</h1>
            <p>Haskell IHP + PostgreSQL + Mosquitto MQTT (Raspberry Pi / ESP32-C6)</p>

            <div>
                <h2>System Status</h2>
                <p>
                    State:
                    <strong>{statusLabel}</strong>
                </p>
                <p>Zones: {zoneCount} | Sensors: {sensorCount}</p>
            </div>

            <div>
                <h2>Recent Sensor &amp; MQTT Messages</h2>
                {renderMessages recentMessages}
            </div>
        </section>
    |]
      where
        statusLabel :: Text
        statusLabel = case latestActivity of
            Just act -> activityContentToText act.content
            Nothing -> if armed then "ARMED" else "DISARMED"

        renderMessages :: [Message] -> Html
        renderMessages [] = [hsx|<p>No messages recorded yet.</p>|]
        renderMessages msgs = [hsx|
            <ul>
                {forEach msgs renderMessage}
            </ul>
        |]

        renderMessage :: Message -> Html
        renderMessage msg = [hsx|
            <li>
                <strong>[{messageTypeToText msg.messageType}]</strong> {msg.content}
            </li>
        |]
