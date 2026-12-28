module Web.View.Dashboard.Index where

import Web.View.Prelude
import Web.View.Components
import Application.Api.Models (activityContentToText, sensorTypeToText)
import Application.Mqtt.Subscriber (ArmCommandTracker (..), CommandSensorTarget (..), CommandState (..))
import Application.Security.Arming (ArmedSnapshot (..), PresetPreview (..))
import Application.Security.Session (canOperate)
import IHP.ModelSupport (unpackId)
import qualified Data.Text as Text
import qualified Data.UUID as UUID

data DashboardView = DashboardView
    { currentTenant :: !Tenant
    , maybeSuccess :: !(Maybe Text)
    , maybeError :: !(Maybe Text)
    , armedSnapshot :: !ArmedSnapshot
    , armTracker :: !(Maybe ArmCommandTracker)
    , activeSensorEvents :: ![SensorEvent]
    , liveSignature :: !Text
    , stayPreview :: !PresetPreview
    , awayPreview :: !PresetPreview
    , allZones :: ![Zone]
    , allSensors :: ![Sensor]
    , zoneSensorLinks :: ![ZoneSensor]
    , recentMessages :: ![Message]
    , eventsPage :: !Int
    , totalEventPages :: !Int
    , totalEventCount :: !Int
    }

instance View DashboardView where
    html DashboardView { .. } =
        appShellLayout currentTenant "dashboard" maybeSuccess maybeError [hsx|
            <div data-dashboard-live-sig={liveSignature}>
                <div class="wanaka-page-header">
                    <div>
                        <h1 class="wanaka-page-title">Alarm &amp; Overview</h1>
                        <p class="wanaka-page-subtitle">Control home security modes and monitor live ESP32-C6 MQTT events</p>
                    </div>
                    <div class="wanaka-header-actions">
                        <a href="/zones" class="wanaka-btn wanaka-btn-secondary">Manage Zones &amp; Sensors</a>
                    </div>
                </div>

                {renderArmTrackerBanner}
                {renderSensorNoticesPanel}
                {renderHeroCard}
                {renderKpiRow}

                <div class="wanaka-grid-2" style="margin-top: 20px;">
                    {renderMonitoredCard}
                    {renderEventsCard}
                </div>

                {when (canOperate currentTenant) renderCustomArmModal}
            </div>
        |]
      where
        modeText :: Text
        modeText = case armedSnapshot.latestActivity of
            Just act -> activityContentToText act.content
            Nothing -> "DISARMED"

        heroClass :: Text
        heroClass = case armedSnapshot.latestActivity of
            Just act -> case act.content of
                ActivityAway -> "wanaka-alarm-hero is-armed-away"
                ActivityArmed -> "wanaka-alarm-hero is-armed-away"
                ActivityStay -> "wanaka-alarm-hero is-armed-stay"
                ActivityCustom -> "wanaka-alarm-hero is-armed-custom"
                ActivityDisarmed -> "wanaka-alarm-hero is-disarmed"
            Nothing -> "wanaka-alarm-hero is-disarmed"

        heroTone :: Text
        heroTone = case armedSnapshot.latestActivity of
            Just act -> case act.content of
                ActivityAway -> "tone-rose"
                ActivityArmed -> "tone-rose"
                ActivityStay -> "tone-amber"
                ActivityCustom -> "tone-amber"
                ActivityDisarmed -> "tone-emerald"
            Nothing -> "tone-emerald"

        heroBadgeClass :: Text
        heroBadgeClass = case armedSnapshot.latestActivity of
            Just act -> case act.content of
                ActivityAway -> "wanaka-badge wanaka-badge-rose"
                ActivityArmed -> "wanaka-badge wanaka-badge-rose"
                ActivityStay -> "wanaka-badge wanaka-badge-amber"
                ActivityCustom -> "wanaka-badge wanaka-badge-amber"
                ActivityDisarmed -> "wanaka-badge wanaka-badge-emerald"
            Nothing -> "wanaka-badge wanaka-badge-emerald"

        heroDescription :: Text
        heroDescription =
            if armedSnapshot.isArmed
                then "Monitoring " <> tshow (length armedSnapshot.armedZones) <> " zone(s) and "
                     <> tshow (length armedSnapshot.armedSensors) <> " sensor(s). Incoming MQTT alerts will trigger alarms."
                else "System is currently disarmed. Choose STAY, AWAY, or CUSTOM below to arm."

        enabledZoneCount :: Int
        enabledZoneCount = length (filter (\z -> z.state == ZoneEnabled) allZones)

        activeSensorCount :: Int
        activeSensorCount = length (filter (\s -> s.status == SensorActive) allSensors)

        alertCount :: Int
        alertCount = length activeSensorEvents

        criticalNoticeCount :: Int
        criticalNoticeCount = length (filter (\e -> e.severity == SeverityCritical) activeSensorEvents)

        warningNoticeCount :: Int
        warningNoticeCount = length (filter (\e -> e.severity == SeverityWarning) activeSensorEvents)

        renderClearAllNoticesBtn :: Html
        renderClearAllNoticesBtn = [hsx|
            <form method="POST" action="/events/clear-all">
                <button type="submit" class="wanaka-btn wanaka-btn-secondary wanaka-btn-sm">Clear All</button>
            </form>
        |]

        renderSirenFiredPill :: Html
        renderSirenFiredPill = [hsx|
            <span class="wanaka-badge wanaka-badge-rose">Siren Activated</span>
        |]

        renderPulseDot :: Html
        renderPulseDot = [hsx|
            <span class="wanaka-pulse-dot" aria-hidden="true"></span>
        |]

        renderNoticeAckButton :: SensorEvent -> Html
        renderNoticeAckButton ev =
            let ackUrl :: Text
                ackUrl = "/events/" <> UUID.toText (unpackId ev.id) <> "/acknowledge"
            in [hsx|
                <form method="POST" action={ackUrl}>
                    <button type="submit" class="wanaka-btn wanaka-btn-secondary wanaka-btn-sm">Acknowledge</button>
                </form>
            |]

        renderNoticeHardwareId :: Maybe UUID.UUID -> Html
        renderNoticeHardwareId Nothing = mempty
        renderNoticeHardwareId (Just hwUuid) = [hsx|
            <span class="wanaka-notice-uuid">{UUID.toText hwUuid}</span>
        |]

        renderNoticeLocation :: SensorEvent -> Html
        renderNoticeLocation ev =
            if Text.null ev.sensorLocation || ev.sensorLocation == ev.sensorName
                then mempty
                else [hsx|<span class="wanaka-notice-meta"> · {ev.sensorLocation}</span>|]

        renderSensorNoticeCard :: SensorEvent -> Html
        renderSensorNoticeCard ev =
            let isRed = ev.severity == SeverityCritical
                cardClass :: Text
                cardClass = if isRed
                    then "wanaka-sensor-notice wanaka-sensor-notice-red"
                    else "wanaka-sensor-notice wanaka-sensor-notice-yellow"
                badgeClass :: Text
                badgeClass = if isRed
                    then "wanaka-badge wanaka-badge-rose"
                    else "wanaka-badge wanaka-badge-amber"
                badgeLabel :: Text
                badgeLabel = case (ev.eventTopic, ev.severity) of
                    (EventAlert, SeverityCritical) -> "ALARM FIRED"
                    (EventAlert, SeverityWarning) -> "SENSOR FIRED"
                    (EventFail, _) -> "SENSOR FAILURE"
                    (EventWarn, _) -> "WARNING"
                topicLabel :: Text
                topicLabel = case ev.eventTopic of
                    EventAlert -> "alert"
                    EventWarn -> "warn"
                    EventFail -> "fail"
                sensorTitle :: Text
                sensorTitle = if Text.null ev.sensorName then "Unknown Sensor" else ev.sensorName
            in [hsx|
                <div class={cardClass} role={if isRed then ("alert" :: Text) else "status"}>
                    <div class="wanaka-sensor-notice-main">
                        <div class="wanaka-row" style="gap: 8px; margin-bottom: 6px;">
                            {when (ev.eventTopic == EventAlert && isRed) renderPulseDot}
                            <span class={badgeClass}>{badgeLabel}</span>
                            <span class="wanaka-badge wanaka-badge-slate">topic: {topicLabel}</span>
                            {when ev.sirenFired renderSirenFiredPill}
                        </div>
                        <div class="wanaka-notice-sensor-line">
                            <strong>{sensorTitle}</strong>
                            {renderNoticeLocation ev}
                            {renderNoticeHardwareId ev.hardwareSensorId}
                        </div>
                        <div class="wanaka-notice-message">{ev.content}</div>
                    </div>
                    {when (canOperate currentTenant) (renderNoticeAckButton ev)}
                </div>
            |]

        renderCriticalSummaryBadge :: Html
        renderCriticalSummaryBadge = [hsx|
            <span class="wanaka-badge wanaka-badge-rose tabular-nums">{criticalNoticeCount} critical</span>
        |]

        renderWarningSummaryBadge :: Html
        renderWarningSummaryBadge = [hsx|
            <span class="wanaka-badge wanaka-badge-amber tabular-nums">{warningNoticeCount} warning</span>
        |]

        renderSensorNoticesPanel :: Html
        renderSensorNoticesPanel =
            if null activeSensorEvents
                then mempty
                else [hsx|
                    <section class={if criticalNoticeCount > 0 then ("wanaka-notices-panel has-critical" :: Text) else "wanaka-notices-panel has-warning"} aria-live="polite">
                        <div class="wanaka-row-between" style="margin-bottom: 12px;">
                            <div class="wanaka-row" style="gap: 10px;">
                                <h2 class="wanaka-card-title" style="font-size: 16px;">Active Sensor Alerts &amp; Notices</h2>
                                {when (criticalNoticeCount > 0) renderCriticalSummaryBadge}
                                {when (warningNoticeCount > 0) renderWarningSummaryBadge}
                            </div>
                            {when (canOperate currentTenant) renderClearAllNoticesBtn}
                        </div>
                        <div class="wanaka-list" style="gap: 10px;">
                            {forEach activeSensorEvents renderSensorNoticeCard}
                        </div>
                    </section>
                |]

        renderDisarmButton :: Html
        renderDisarmButton = [hsx|
            <form method="POST" action="/disarm">
                <button type="submit" class="wanaka-btn wanaka-btn-primary wanaka-btn-lg">
                    {unlockIcon}
                    <span>Disarm System</span>
                </button>
            </form>
        |]

        renderViewerNotice :: Html
        renderViewerNotice = [hsx|
            <div class="wanaka-alert wanaka-alert-info" style="margin-bottom: 0;">
                You are signed in with <strong>Viewer</strong> access. Arming and disarming require Operator or Admin privileges.
            </div>
        |]

        renderArmTrackerBanner :: Html
        renderArmTrackerBanner = case armTracker of
            Nothing -> mempty
            Just tr -> case tr.cmdState of
                CommandPending -> renderPendingArmBanner tr
                CommandCompletedWithErrors -> renderCompletedBanner tr True
                CommandCompleted -> renderCompletedBanner tr False

        renderPendingTargetRow :: ArmCommandTracker -> CommandSensorTarget -> Html
        renderPendingTargetRow tr tgt =
            let uText = UUID.toText tgt.targetSensorUuid
                isConfirmed = tgt.targetSensorUuid `elem` tr.cmdConfirmedUuids
                isFailed = any (\(u, _) -> u == tgt.targetSensorUuid) tr.cmdFailedSensors
                pillClass :: Text
                pillClass
                    | isConfirmed = "wanaka-badge wanaka-badge-emerald"
                    | isFailed = "wanaka-badge wanaka-badge-rose"
                    | otherwise = "wanaka-badge wanaka-badge-amber"
                pillLabel :: Text
                pillLabel
                    | isConfirmed = "Confirmed"
                    | isFailed = "Error"
                    | otherwise = "Waiting..."
            in [hsx|
                <div class="wanaka-row-between" style="padding: 8px 10px; border-radius: 10px; background: var(--surface); border: 1px solid var(--border-subtle);">
                    <div>
                        <strong style="font-size: 13px;">{tgt.targetSensorName}</strong>
                        <span style="margin-left: 8px; font-size: 11px; color: var(--text-muted); font-family: ui-monospace, SFMono-Regular, Menlo, monospace;">{uText}</span>
                    </div>
                    <span class={pillClass} data-arm-sensor-pill={uText}>{pillLabel}</span>
                </div>
            |]

        renderPendingArmBanner :: ArmCommandTracker -> Html
        renderPendingArmBanner tr =
            let actionTitle :: Text
                actionTitle = case tr.cmdMode of
                    ActivityDisarmed -> "Disarming system — waiting for sensor confirmations..."
                    m -> "Arming " <> activityContentToText m <> " — waiting for sensor confirmations..."
                totalCnt = length tr.cmdTargets
                confirmedCnt = length tr.cmdConfirmedUuids
                failedCnt = length tr.cmdFailedSensors
                pct :: Int
                pct = if totalCnt <= 0 then 100 else max 8 (((confirmedCnt + failedCnt) * 100) `div` totalCnt)
                barStyle :: Text
                barStyle = "width: " <> tshow pct <> "%;"
                firstSensorUuidText :: Text
                firstSensorUuidText = case tr.cmdTargets of
                    (t : _) -> UUID.toText t.targetSensorUuid
                    [] -> "<sensor-uuid>"
                sampleAckJson :: Text
                sampleAckJson =
                    "{\n  \"action\": \"ack\",\n  \"requestId\": \"" <> UUID.toText tr.cmdRequestId
                    <> "\",\n  \"id\": \"" <> firstSensorUuidText
                    <> "\",\n  \"status\": \"ok\"\n}"
            in [hsx|
                <section class="wanaka-pending-banner" role="status" aria-live="polite" data-arm-pending="true">
                    <div class="wanaka-row-between">
                        <div class="wanaka-row" style="gap: 12px;">
                            <div class="wanaka-spinner" aria-hidden="true"></div>
                            <div>
                                <div style="font-size: 15px; font-weight: 700;">{actionTitle}</div>
                                <div class="wanaka-card-subtitle tabular-nums">
                                    <span data-arm-progress-count="true">{confirmedCnt} / {totalCnt} sensor(s) confirmed</span>
                                    <span> · </span>
                                    <span data-arm-remaining="true">up to 10m timeout</span>
                                    <span> · </span>
                                    <code>{UUID.toText tr.cmdRequestId}</code>
                                </div>
                            </div>
                        </div>
                        <span class="wanaka-badge wanaka-badge-sky">In Progress</span>
                    </div>

                    <div class="wanaka-progress-track">
                        <div class="wanaka-progress-fill" style={barStyle} data-arm-progress-bar="true"></div>
                    </div>

                    <div class="wanaka-list" style="gap: 6px;">
                        {forEach tr.cmdTargets (renderPendingTargetRow tr)}
                    </div>

                    <details style="margin-top: 10px; font-size: 12px;">
                        <summary style="cursor: pointer; color: var(--text-secondary); font-weight: 600;">
                            Expected ESP32-C6 confirmation payload (topic: <code>info</code>)
                        </summary>
                        <pre style="margin: 8px 0 0; padding: 10px; border-radius: 10px; background: var(--surface); border: 1px solid var(--border); overflow-x: auto; font-size: 11px;">{sampleAckJson}</pre>
                    </details>
                </section>
            |]

        renderCompletedBanner :: ArmCommandTracker -> Bool -> Html
        renderCompletedBanner tr isErr =
            let cls :: Text
                cls = if isErr then "wanaka-alert wanaka-alert-error" else "wanaka-alert wanaka-alert-success"
                summaryTxt :: Text
                summaryTxt = fromMaybe "Action finished." tr.cmdSummaryMessage
            in [hsx|
                <div class={cls} role={if isErr then ("alert" :: Text) else "status"} style="justify-content: space-between; align-items: center;">
                    <div>
                        <strong>{if isErr then ("Action completed with sensor feedback error: " :: Text) else ("Confirmed: " :: Text)}</strong>
                        <span>{summaryTxt}</span>
                    </div>
                    <form method="POST" action="/arm/dismiss-alert">
                        <button type="submit" class="wanaka-btn wanaka-btn-secondary wanaka-btn-sm">Dismiss</button>
                    </form>
                </div>
            |]

        renderHeroCard :: Html
        renderHeroCard = [hsx|
            <section class={heroClass}>
                <div class="wanaka-alarm-top">
                    <div class="wanaka-alarm-identity">
                        <div class={"wanaka-icon-badge " <> heroTone} aria-hidden="true">
                            {if armedSnapshot.isArmed then lockIcon else unlockIcon}
                        </div>
                        <div>
                            <div class="wanaka-row">
                                <h2 class="wanaka-card-title" style="font-size: 18px;">System Status</h2>
                                <span class={heroBadgeClass}>{modeText}</span>
                            </div>
                            <p class="wanaka-card-subtitle" style="font-size: 13px; margin-top: 4px;">{heroDescription}</p>
                        </div>
                    </div>

                    {when (armedSnapshot.isArmed && canOperate currentTenant) renderDisarmButton}
                </div>

                {if canOperate currentTenant then renderArmingControls else renderViewerNotice}
            </section>
        |]

        renderArmingControls :: Html
        renderArmingControls = [hsx|
            <div class="wanaka-grid-3">
                <div class={modeCardClass ActivityStay}>
                    <div>
                        <div class="wanaka-row-between">
                            <strong style="font-size: 15px;">Arm Stay</strong>
                            <span class="wanaka-badge wanaka-badge-amber">Preset</span>
                        </div>
                        <p class="wanaka-card-subtitle" style="margin-top: 4px;">
                            Perimeter protection using your preconfigured STAY zones &amp; sensors.
                        </p>
                        <div class="wanaka-chip-list" style="margin-top: 10px;">
                            <span class="wanaka-badge wanaka-badge-slate tabular-nums">{length stayPreview.presetZones} zone(s)</span>
                            <span class="wanaka-badge wanaka-badge-slate tabular-nums">{length stayPreview.presetSensors} sensor(s)</span>
                        </div>
                        {renderPreviewChips stayPreview}
                    </div>
                    <form method="POST" action="/arm/stay">
                        <button
                            type="submit"
                            class="wanaka-btn wanaka-btn-amber wanaka-btn-full"
                            disabled={null stayPreview.presetZones && null stayPreview.presetSensors}
                        >
                            Arm Stay
                        </button>
                    </form>
                </div>

                <div class={modeCardClass ActivityAway}>
                    <div>
                        <div class="wanaka-row-between">
                            <strong style="font-size: 15px;">Arm Away</strong>
                            <span class="wanaka-badge wanaka-badge-rose">Preset</span>
                        </div>
                        <p class="wanaka-card-subtitle" style="margin-top: 4px;">
                            Full interior &amp; perimeter protection using your preconfigured AWAY set.
                        </p>
                        <div class="wanaka-chip-list" style="margin-top: 10px;">
                            <span class="wanaka-badge wanaka-badge-slate tabular-nums">{length awayPreview.presetZones} zone(s)</span>
                            <span class="wanaka-badge wanaka-badge-slate tabular-nums">{length awayPreview.presetSensors} sensor(s)</span>
                        </div>
                        {renderPreviewChips awayPreview}
                    </div>
                    <form method="POST" action="/arm/away">
                        <button
                            type="submit"
                            class="wanaka-btn wanaka-btn-danger wanaka-btn-full"
                            disabled={null awayPreview.presetZones && null awayPreview.presetSensors}
                        >
                            Arm Away
                        </button>
                    </form>
                </div>

                <div class={modeCardClass ActivityCustom}>
                    <div>
                        <div class="wanaka-row-between">
                            <strong style="font-size: 15px;">Arm Custom</strong>
                            <span class="wanaka-badge wanaka-badge-sky">Select Now</span>
                        </div>
                        <p class="wanaka-card-subtitle" style="margin-top: 4px;">
                            Pick any specific combination of zones and individual sensors right before arming.
                        </p>
                        <div class="wanaka-chip-list" style="margin-top: 10px;">
                            <span class="wanaka-badge wanaka-badge-slate tabular-nums">{enabledZoneCount} available zone(s)</span>
                            <span class="wanaka-badge wanaka-badge-slate tabular-nums">{length allSensors} sensor(s)</span>
                        </div>
                    </div>
                    <button
                        type="button"
                        class="wanaka-btn wanaka-btn-sky wanaka-btn-full"
                        data-modal-open="custom-arm-modal"
                        disabled={null allZones && null allSensors}
                    >
                        {slidersIcon}
                        <span>Choose Zones &amp; Sensors</span>
                    </button>
                </div>
            </div>
        |]

        modeCardClass :: ActivityContent -> Text
        modeCardClass expected =
            case armedSnapshot.latestActivity of
                Just act | act.content == expected -> "wanaka-arm-mode-card is-selected"
                _ -> "wanaka-arm-mode-card"

        zoneChip :: Zone -> Html
        zoneChip z = [hsx|<span class="wanaka-badge wanaka-badge-emerald">{z.name}</span>|]

        sensorChip :: Sensor -> Html
        sensorChip s = [hsx|<span class="wanaka-badge wanaka-badge-sky">{s.location}</span>|]

        renderPreviewChips :: PresetPreview -> Html
        renderPreviewChips preview =
            if null preview.presetZones && null preview.presetSensors
                then [hsx|<p style="font-size: 11px; color: var(--text-muted); margin: 8px 0 0;">Configure STAY/AWAY presets in <a href="/zones" style="text-decoration: underline;">Zones &amp; Sensors</a>.</p>|]
                else [hsx|
                    <div class="wanaka-chip-list" style="margin-top: 8px;">
                        {forEach (take 4 preview.presetZones) zoneChip}
                        {forEach (take 4 preview.presetSensors) sensorChip}
                    </div>
                |]

        renderKpiRow :: Html
        renderKpiRow = [hsx|
            <div class="wanaka-grid-4">
                <div class="wanaka-kpi">
                    <div class="wanaka-kpi-label">Alarm State</div>
                    <div class="wanaka-kpi-value" style="font-size: 22px;">{modeText}</div>
                    <div class="wanaka-kpi-meta">{if armedSnapshot.isArmed then ("Armed & active" :: Text) else "Ready to arm"}</div>
                </div>
                <div class="wanaka-kpi">
                    <div class="wanaka-kpi-label">Active Zones</div>
                    <div class="wanaka-kpi-value">{enabledZoneCount}</div>
                    <div class="wanaka-kpi-meta tabular-nums">of {length allZones} configured</div>
                </div>
                <div class="wanaka-kpi">
                    <div class="wanaka-kpi-label">Online Sensors</div>
                    <div class="wanaka-kpi-value">{activeSensorCount}</div>
                    <div class="wanaka-kpi-meta tabular-nums">of {length allSensors} registered</div>
                </div>
                <div class="wanaka-kpi">
                    <div class="wanaka-kpi-label">Active Notices</div>
                    <div class="wanaka-kpi-value">{alertCount}</div>
                    <div class="wanaka-kpi-meta tabular-nums">{criticalNoticeCount} red · {warningNoticeCount} yellow</div>
                </div>
            </div>
        |]

        renderMonitoredCard :: Html
        renderMonitoredCard = [hsx|
            <section class="wanaka-card">
                <div class="wanaka-card-header">
                    <div>
                        <h2 class="wanaka-card-title">
                            {if armedSnapshot.isArmed then ("Actively Armed Coverage" :: Text) else "Configured Zones"}
                        </h2>
                        <p class="wanaka-card-subtitle">
                            {if armedSnapshot.isArmed
                                then ("Zones and sensors armed in the current " <> modeText <> " session")
                                else ("Enable STAY / AWAY presets or add sensors in Zones & Sensors")}
                        </p>
                    </div>
                    <a href="/zones" class="wanaka-btn wanaka-btn-ghost wanaka-btn-sm">Configure</a>
                </div>

                {if armedSnapshot.isArmed then renderArmedCoverageList else renderZonesOverviewList}
            </section>
        |]

        renderArmedZonesBody :: Html
        renderArmedZonesBody =
            if null armedSnapshot.armedZones
                then [hsx|<p class="wanaka-card-subtitle">No zones explicitly selected (individual sensors only).</p>|]
                else [hsx|
                    <div class="wanaka-chip-list">
                        {forEach armedSnapshot.armedZones zoneChip}
                    </div>
                |]

        sensorLabel :: Sensor -> Text
        sensorLabel s = if Text.null s.name then s.location else s.name

        renderArmedSensorRow :: Sensor -> Html
        renderArmedSensorRow s = [hsx|
            <div class="wanaka-list-row" style="background: var(--surface);">
                <div class="wanaka-row">
                    {sensorTypeIcon s.sensorType}
                    <div>
                        <div class="wanaka-row">
                            <strong>{sensorLabel s}</strong>
                            <span class="wanaka-badge wanaka-badge-slate">{sensorTypeToText s.sensorType}</span>
                        </div>
                        <div style="font-size: 11px; color: var(--text-muted); font-family: ui-monospace, SFMono-Regular, Menlo, monospace;">{s.location} · {UUID.toText s.sensorId}</div>
                    </div>
                </div>
                {sensorStatusBadge s.status}
            </div>
        |]

        renderArmedSensorsBody :: Html
        renderArmedSensorsBody =
            if null armedSnapshot.armedSensors
                then [hsx|<p class="wanaka-card-subtitle">No sensors selected.</p>|]
                else [hsx|
                    <div class="wanaka-list">
                        {forEach armedSnapshot.armedSensors renderArmedSensorRow}
                    </div>
                |]

        renderArmedCoverageList :: Html
        renderArmedCoverageList = [hsx|
            <div class="wanaka-stack">
                <div class="wanaka-section-card">
                    <div class="wanaka-label" style="margin-bottom: 8px;">Armed Zones ({length armedSnapshot.armedZones})</div>
                    {renderArmedZonesBody}
                </div>
                <div class="wanaka-section-card">
                    <div class="wanaka-label" style="margin-bottom: 8px;">Armed Sensors ({length armedSnapshot.armedSensors})</div>
                    {renderArmedSensorsBody}
                </div>
            </div>
        |]

        stayBadge :: Html
        stayBadge = [hsx|<span class="wanaka-badge wanaka-badge-amber">STAY</span>|]

        awayBadge :: Html
        awayBadge = [hsx|<span class="wanaka-badge wanaka-badge-rose">AWAY</span>|]

        customOnlyBadge :: Html
        customOnlyBadge = [hsx|<span class="wanaka-badge wanaka-badge-slate">Custom only</span>|]

        renderZoneOverviewRow :: Zone -> Html
        renderZoneOverviewRow z = [hsx|
            <div class="wanaka-list-row">
                <div>
                    <strong>{z.name}</strong>
                    <div class="wanaka-chip-list" style="margin-top: 4px;">
                        {when z.armStay stayBadge}
                        {when z.armAway awayBadge}
                        {when (not z.armStay && not z.armAway) customOnlyBadge}
                    </div>
                </div>
                <span class="wanaka-badge wanaka-badge-slate tabular-nums">
                    {countSensorsInZone z.id} sensor(s)
                </span>
            </div>
        |]

        renderZonesOverviewList :: Html
        renderZonesOverviewList =
            if null allZones
                then [hsx|
                    <div class="wanaka-empty-state">
                        <p style="margin: 0 0 12px;">No zones configured yet. Create your first zone and attach ESP32-C6 sensors.</p>
                        <a href="/zones" class="wanaka-btn wanaka-btn-primary">Set up Zones &amp; Sensors</a>
                    </div>
                |]
                else [hsx|
                    <div class="wanaka-list">
                        {forEach allZones renderZoneOverviewRow}
                    </div>
                |]

        countSensorsInZone :: Id Zone -> Int
        countSensorsInZone zId = length (filter (\l -> l.zoneId == zId) zoneSensorLinks)

        sensorIdsCsvForZone :: Id Zone -> Text
        sensorIdsCsvForZone zId =
            Text.intercalate "," (map (\l -> UUID.toText (unpackId l.sensorId)) (filter (\l -> l.zoneId == zId) zoneSensorLinks))

        renderMessageRow :: Message -> Html
        renderMessageRow m = [hsx|
            <div class="wanaka-list-row">
                <div style="min-width: 0; flex: 1;">
                    <div class="wanaka-row">
                        {messageTypeBadge m.messageType}
                        <span style="font-size: 13px; font-weight: 500;">{m.content}</span>
                    </div>
                </div>
            </div>
        |]

        renderEventsBody :: Html
        renderEventsBody =
            if null recentMessages
                then [hsx|
                    <div class="wanaka-empty-state">
                        <p style="margin: 0;">No MQTT or security events recorded yet.</p>
                    </div>
                |]
                else [hsx|
                    <div class="wanaka-list">
                        {forEach recentMessages renderMessageRow}
                    </div>
                |]

        renderEventsPrevBtn :: Html
        renderEventsPrevBtn =
            if eventsPage > 1
                then
                    let prevHref :: Text
                        prevHref = "/?page=" <> tshow (eventsPage - 1)
                    in [hsx|<a href={prevHref} data-events-page-link="true" class="wanaka-btn wanaka-btn-secondary wanaka-btn-sm">Previous</a>|]
                else [hsx|<span class="wanaka-btn wanaka-btn-secondary wanaka-btn-sm is-disabled" aria-disabled="true">Previous</span>|]

        renderEventsNextBtn :: Html
        renderEventsNextBtn =
            if eventsPage < totalEventPages
                then
                    let nextHref :: Text
                        nextHref = "/?page=" <> tshow (eventsPage + 1)
                    in [hsx|<a href={nextHref} data-events-page-link="true" class="wanaka-btn wanaka-btn-secondary wanaka-btn-sm">Next</a>|]
                else [hsx|<span class="wanaka-btn wanaka-btn-secondary wanaka-btn-sm is-disabled" aria-disabled="true">Next</span>|]

        renderEventsPagination :: Html
        renderEventsPagination =
            if totalEventCount <= 0
                then mempty
                else
                    let startIdx = ((eventsPage - 1) * 5) + 1
                        endIdx = min totalEventCount (eventsPage * 5)
                    in [hsx|
                        <div class="wanaka-pagination">
                            <span class="wanaka-card-subtitle tabular-nums">
                                Showing {startIdx}–{endIdx} of {totalEventCount}
                            </span>
                            <div class="wanaka-row" style="gap: 6px;">
                                {renderEventsPrevBtn}
                                <span class="wanaka-badge wanaka-badge-slate tabular-nums">Page {eventsPage} / {totalEventPages}</span>
                                {renderEventsNextBtn}
                            </div>
                        </div>
                    |]

        renderEventsCard :: Html
        renderEventsCard = [hsx|
            <section id="recent-events-card" class="wanaka-card">
                <div class="wanaka-card-header">
                    <div>
                        <h2 class="wanaka-card-title">Recent MQTT &amp; Security Events</h2>
                        <p class="wanaka-card-subtitle">Latest telemetry from Mosquitto topics &amp; arming audit trail</p>
                    </div>
                    <span class="wanaka-badge wanaka-badge-emerald">MQTT Live</span>
                </div>

                {renderEventsBody}
                {renderEventsPagination}
            </section>
        |]

        renderCustomArmModal :: Html
        renderCustomArmModal =
            modalSheet
                "custom-arm-modal"
                "Custom Arm Selection"
                "Select the exact zones and sensors to monitor right now. Selecting a zone automatically selects its assigned sensors."
                "tone-sky"
                slidersIcon
                "/arm/custom"
                True
                customArmBody
                [hsx|<span class="wanaka-card-subtitle tabular-nums" data-custom-arm-summary="true">0 zone(s) · 0 sensor(s) selected</span>|]
                [hsx|<button type="submit" class="wanaka-btn wanaka-btn-sky" data-custom-arm-submit="true" disabled="disabled">Arm Custom Selection</button>|]

        renderCustomZoneCheckbox :: Zone -> Html
        renderCustomZoneCheckbox z = [hsx|
            <label class="wanaka-toggle-card">
                <div>
                    <div class="wanaka-toggle-title">{z.name}</div>
                    <div class="wanaka-toggle-sub tabular-nums">
                        {countSensorsInZone z.id} linked sensor(s)
                    </div>
                </div>
                <input
                    type="checkbox"
                    name="zoneIds"
                    value={UUID.toText (unpackId z.id)}
                    data-zone-sensors={sensorIdsCsvForZone z.id}
                    class="wanaka-checkbox"
                />
            </label>
        |]

        renderCustomSensorCheckbox :: Sensor -> Html
        renderCustomSensorCheckbox s = [hsx|
            <label class="wanaka-toggle-card">
                <div class="wanaka-row">
                    {sensorTypeIcon s.sensorType}
                    <div>
                        <div class="wanaka-toggle-title">{sensorLabel s}</div>
                        <div class="wanaka-toggle-sub">
                            {sensorTypeToText s.sensorType} · {s.location} · <span style="font-family: ui-monospace, SFMono-Regular, Menlo, monospace;">{UUID.toText s.sensorId}</span>
                        </div>
                    </div>
                </div>
                <input
                    type="checkbox"
                    name="sensorIds"
                    value={UUID.toText (unpackId s.id)}
                    class="wanaka-checkbox"
                />
            </label>
        |]

        renderCustomZonesList :: Html
        renderCustomZonesList =
            if null allZones
                then [hsx|<p class="wanaka-card-subtitle">No zones available.</p>|]
                else [hsx|<div class="wanaka-list">{forEach allZones renderCustomZoneCheckbox}</div>|]

        renderCustomSensorsList :: Html
        renderCustomSensorsList =
            if null allSensors
                then [hsx|<p class="wanaka-card-subtitle">No sensors registered yet.</p>|]
                else [hsx|<div class="wanaka-list">{forEach allSensors renderCustomSensorCheckbox}</div>|]

        customArmBody :: Html
        customArmBody = [hsx|
            <div class="wanaka-section-card">
                <div class="wanaka-label" style="margin-bottom: 10px;">Zones</div>
                {renderCustomZonesList}
            </div>

            <div class="wanaka-section-card">
                <div class="wanaka-label" style="margin-bottom: 10px;">Individual Sensors</div>
                {renderCustomSensorsList}
            </div>
        |]
