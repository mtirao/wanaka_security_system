module Web.View.Devices.Index where

import Web.View.Prelude
import Web.View.Components
import Application.Api.Models (sensorStatusToText, sensorTypeToText, zoneStateToText)
import Application.Security.Session (canOperate)
import IHP.ModelSupport (unpackId)
import qualified Data.Text as Text
import Data.Time.Clock.POSIX (utcTimeToPOSIXSeconds)
import Data.UUID (UUID)
import qualified Data.UUID as UUID

data DevicesView = DevicesView
    { currentTenant :: !Tenant
    , maybeSuccess :: !(Maybe Text)
    , maybeError :: !(Maybe Text)
    , allZones :: ![Zone]
    , allSensors :: ![Sensor]
    , zoneSensorLinks :: ![ZoneSensor]
    , activeDiscoverySession :: !(Maybe (UUID, UTCTime))
    }

instance View DevicesView where
    html DevicesView { .. } =
        appShellLayout currentTenant "zones" maybeSuccess maybeError [hsx|
            <div class="wanaka-page-header">
                <div>
                    <h1 class="wanaka-page-title">Zones &amp; Sensors</h1>
                    <p class="wanaka-page-subtitle">Register ESP32-C6 sensors, assign them to zones, and configure STAY / AWAY arming presets</p>
                </div>
                {when (canOperate currentTenant) renderHeaderButtons}
            </div>

            <div class="wanaka-stack" style="gap: 22px;">
                {renderZonesSection}
                {renderSensorsSection}
            </div>

            {when (canOperate currentTenant) renderCreateZoneModal}
            {when (canOperate currentTenant) renderRegisterSensorModal}
        |]
      where
        sensorDisplayName :: Sensor -> Text
        sensorDisplayName s =
            if Text.null s.name then s.location else s.name

        renderHeaderButtons :: Html
        renderHeaderButtons = [hsx|
            <div class="wanaka-header-actions">
                <button type="button" class="wanaka-btn wanaka-btn-secondary" data-modal-open="create-zone-modal">
                    {plusIcon}
                    <span>Add Zone</span>
                </button>
                <form method="POST" action="/sensors/auto-configure" style="display: inline-flex;">
                    <button type="submit" class="wanaka-btn wanaka-btn-sky">
                        {radioIcon}
                        <span>Auto Configuration</span>
                    </button>
                </form>
                <button type="button" class="wanaka-btn wanaka-btn-primary" data-modal-open="register-sensor-modal">
                    {plusIcon}
                    <span>Register Sensor</span>
                </button>
            </div>
        |]

        sensorsForZone :: Id Zone -> [Sensor]
        sensorsForZone zId =
            let linkedIds = map (.sensorId) (filter (\l -> l.zoneId == zId) zoneSensorLinks)
            in filter (\s -> s.id `elem` linkedIds) allSensors

        unassignedSensorsForZone :: Id Zone -> [Sensor]
        unassignedSensorsForZone zId =
            let linkedIds = map (.sensorId) (filter (\l -> l.zoneId == zId) zoneSensorLinks)
            in filter (\s -> s.id `notElem` linkedIds) allSensors

        zonesForSensor :: Id Sensor -> [Zone]
        zonesForSensor sId =
            let linkedIds = map (.zoneId) (filter (\l -> l.sensorId == sId) zoneSensorLinks)
            in filter (\z -> z.id `elem` linkedIds) allZones

        createFirstZoneBtn :: Html
        createFirstZoneBtn = [hsx|
            <button type="button" class="wanaka-btn wanaka-btn-primary" data-modal-open="create-zone-modal">
                Create First Zone
            </button>
        |]

        renderZonesBody :: Html
        renderZonesBody =
            if null allZones
                then [hsx|
                    <div class="wanaka-empty-state">
                        <p style="margin: 0 0 12px;">No zones yet. Create zones like <strong>Perimeter</strong>, <strong>Ground Floor</strong>, or <strong>Garage</strong>.</p>
                        {when (canOperate currentTenant) createFirstZoneBtn}
                    </div>
                |]
                else [hsx|
                    <div class="wanaka-grid-2">
                        {forEach allZones renderZoneCard}
                    </div>
                |]

        renderZonesSection :: Html
        renderZonesSection = [hsx|
            <section class="wanaka-card">
                <div class="wanaka-card-header">
                    <div>
                        <h2 class="wanaka-card-title">Security Zones ({length allZones})</h2>
                        <p class="wanaka-card-subtitle">Choose which zones are preconfigured for STAY and AWAY modes and manage assigned sensors</p>
                    </div>
                </div>

                {renderZonesBody}
            </section>
        |]

        stayPresetBadge :: Html
        stayPresetBadge = [hsx|<span class="wanaka-badge wanaka-badge-amber">STAY preset</span>|]

        awayPresetBadge :: Html
        awayPresetBadge = [hsx|<span class="wanaka-badge wanaka-badge-rose">AWAY preset</span>|]

        customOnlyBadge :: Html
        customOnlyBadge = [hsx|<span class="wanaka-badge wanaka-badge-slate">Custom only</span>|]

        renderZoneToggleForm :: Zone -> Text -> Html
        renderZoneToggleForm zone zIdText = [hsx|
            <form method="POST" action={"/zones/" <> zIdText <> "/toggle-state"}>
                <button type="submit" class="wanaka-btn wanaka-btn-secondary wanaka-btn-sm">
                    {if zone.state == ZoneEnabled then ("Disable" :: Text) else "Enable"}
                </button>
            </form>
        |]

        renderZonePresetsForm :: Zone -> Text -> Html
        renderZonePresetsForm zone zIdText = [hsx|
            <form method="POST" action={"/zones/" <> zIdText <> "/presets"} class="wanaka-row-between" style="padding: 8px 10px; border-radius: 10px; background: var(--surface); border: 1px solid var(--border-subtle);">
                <div class="wanaka-row" style="gap: 14px;">
                    <label class="wanaka-row" style="font-size: 12px; font-weight: 600; cursor: pointer;">
                        <input type="checkbox" name="armStay" value="true" checked={zone.armStay} class="wanaka-checkbox"/>
                        <span>STAY</span>
                    </label>
                    <label class="wanaka-row" style="font-size: 12px; font-weight: 600; cursor: pointer;">
                        <input type="checkbox" name="armAway" value="true" checked={zone.armAway} class="wanaka-checkbox"/>
                        <span>AWAY</span>
                    </label>
                </div>
                <button type="submit" class="wanaka-btn wanaka-btn-ghost wanaka-btn-sm">Save presets</button>
            </form>
        |]

        renderDetachForm :: Text -> Sensor -> Html
        renderDetachForm zIdText s = [hsx|
            <form method="POST" action={"/zones/" <> zIdText <> "/detach-sensor/" <> UUID.toText (unpackId s.id)}>
                <button type="submit" class="wanaka-btn wanaka-btn-ghost wanaka-btn-sm" title="Remove sensor from zone">Remove</button>
            </form>
        |]

        renderAttachedSensorItem :: Text -> Sensor -> Html
        renderAttachedSensorItem zIdText s = [hsx|
            <div class="wanaka-row-between" style="padding: 8px 10px; border-radius: 10px; background: var(--surface); border: 1px solid var(--border-subtle);">
                <div class="wanaka-row">
                    {sensorTypeIcon s.sensorType}
                    <div>
                        <div class="wanaka-row">
                            <span style="font-size: 13px; font-weight: 500;">{sensorDisplayName s}</span>
                            <span class="wanaka-badge wanaka-badge-slate">{sensorTypeToText s.sensorType}</span>
                        </div>
                        <div style="font-size: 11px; color: var(--text-muted); font-family: ui-monospace, SFMono-Regular, Menlo, monospace;">{s.location} · {UUID.toText s.sensorId}</div>
                    </div>
                </div>
                {when (canOperate currentTenant) (renderDetachForm zIdText s)}
            </div>
        |]

        renderAttachedSensorsBody :: Text -> [Sensor] -> Html
        renderAttachedSensorsBody zIdText attached =
            if null attached
                then [hsx|<p class="wanaka-card-subtitle">No sensors assigned to this zone yet.</p>|]
                else [hsx|
                    <div class="wanaka-list" style="gap: 6px;">
                        {forEach attached (renderAttachedSensorItem zIdText)}
                    </div>
                |]

        renderSensorOption :: Sensor -> Html
        renderSensorOption s = [hsx|
            <option value={UUID.toText (unpackId s.id)}>
                {sensorDisplayName s} — {s.location} ({sensorTypeToText s.sensorType})
            </option>
        |]

        renderAttachSensorForm :: Text -> [Sensor] -> Html
        renderAttachSensorForm zIdText available = [hsx|
            <form method="POST" action={"/zones/" <> zIdText <> "/attach-sensor"} class="wanaka-row" style="align-items: stretch;">
                <select name="sensorId" class="wanaka-select" style="flex: 1; min-width: 160px;" required="required">
                    <option value="">Assign existing sensor...</option>
                    {forEach available renderSensorOption}
                </select>
                <button type="submit" class="wanaka-btn wanaka-btn-primary" style="height: 44px;">Add to Zone</button>
            </form>
        |]

        renderZoneCard :: Zone -> Html
        renderZoneCard zone =
            let zIdText = UUID.toText (unpackId zone.id)
                attached = sensorsForZone zone.id
                available = unassignedSensorsForZone zone.id
                stateBadgeClass :: Text
                stateBadgeClass = if zone.state == ZoneEnabled then "wanaka-badge wanaka-badge-emerald" else "wanaka-badge wanaka-badge-slate"
            in [hsx|
                <div class="wanaka-section-card wanaka-stack" style="gap: 12px;">
                    <div class="wanaka-row-between">
                        <div>
                            <div class="wanaka-row">
                                <strong style="font-size: 15px;">{zone.name}</strong>
                                <span class={stateBadgeClass}>{zoneStateToText zone.state}</span>
                            </div>
                            <div class="wanaka-chip-list" style="margin-top: 6px;">
                                {when zone.armStay stayPresetBadge}
                                {when zone.armAway awayPresetBadge}
                                {when (not zone.armStay && not zone.armAway) customOnlyBadge}
                            </div>
                        </div>

                        {when (canOperate currentTenant) (renderZoneToggleForm zone zIdText)}
                    </div>

                    {when (canOperate currentTenant) (renderZonePresetsForm zone zIdText)}

                    <div>
                        <div class="wanaka-label" style="margin-bottom: 6px;">Assigned Sensors ({length attached})</div>
                        {renderAttachedSensorsBody zIdText attached}
                    </div>

                    {when (canOperate currentTenant && not (null available)) (renderAttachSensorForm zIdText available)}
                </div>
            |]

        registerSensorSmallBtn :: Html
        registerSensorSmallBtn = [hsx|
            <div class="wanaka-row">
                <form method="POST" action="/sensors/auto-configure" style="display: inline-flex;">
                    <button type="submit" class="wanaka-btn wanaka-btn-sky wanaka-btn-sm">
                        {radioIcon}
                        <span>Auto Configuration</span>
                    </button>
                </form>
                <button type="button" class="wanaka-btn wanaka-btn-primary wanaka-btn-sm" data-modal-open="register-sensor-modal">
                    {plusIcon}
                    <span>Register Sensor</span>
                </button>
            </div>
        |]

        renderAutoConfigProtocolHint :: Html
        renderAutoConfigProtocolHint = [hsx|
            <details class="wanaka-section-card" style="margin-bottom: 16px;">
                <summary style="cursor: pointer; font-size: 12px; font-weight: 600; color: var(--text-secondary);">
                    MQTT Auto Configuration Protocol (topic: <code>info</code>)
                </summary>
                <div class="wanaka-grid-2" style="margin-top: 12px; gap: 12px; font-size: 12px;">
                    <div>
                        <div class="wanaka-label" style="margin-bottom: 6px;">1. Backend publishes discovery to <code>info</code></div>
                        <pre style="margin: 0; padding: 10px; border-radius: 10px; background: var(--surface); border: 1px solid var(--border); overflow-x: auto; font-size: 11px;">{discoverySampleJson}</pre>
                    </div>
                    <div>
                        <div class="wanaka-label" style="margin-bottom: 6px;">2. ESP32-C6 sensor replies to <code>info</code></div>
                        <pre style="margin: 0; padding: 10px; border-radius: 10px; background: var(--surface); border: 1px solid var(--border); overflow-x: auto; font-size: 11px;">{registerSampleJson}</pre>
                    </div>
                </div>
            </details>
        |]

        activeRequestIdDisplay :: Text
        activeRequestIdDisplay = case activeDiscoverySession of
            Just (reqId, _) -> UUID.toText reqId
            Nothing -> "<same-requestId-from-discover>"

        activeExpiresUnixDisplay :: Text
        activeExpiresUnixDisplay = case activeDiscoverySession of
            Just (_, expiresAt) -> tshow (floor (utcTimeToPOSIXSeconds expiresAt) :: Int64)
            Nothing -> "<expires-at-unix-timestamp>"

        discoverySampleJson :: Text
        discoverySampleJson = "{\n  \"action\": \"discover\",\n  \"requestId\": \"" <> activeRequestIdDisplay <> "\",\n  \"timestamp\": " <> activeExpiresUnixDisplay <> "\n}"

        registerSampleJson :: Text
        registerSampleJson = "{\n  \"action\": \"register\",\n  \"requestId\": \"" <> activeRequestIdDisplay <> "\",\n  \"id\": \"550e8400-e29b-41d4-a716-446655440000\",\n  \"name\": \"Front Door Contact\",\n  \"type\": \"DOOR\",\n  \"location\": \"Front Entrance\"\n}"

        registerFirstSensorBtn :: Html
        registerFirstSensorBtn = [hsx|
            <button type="button" class="wanaka-btn wanaka-btn-primary" data-modal-open="register-sensor-modal">
                Register First Sensor
            </button>
        |]

        renderSensorsBody :: Html
        renderSensorsBody =
            if null allSensors
                then [hsx|
                    <div class="wanaka-empty-state">
                        <p style="margin: 0 0 12px;">No sensors registered yet. Add your ESP32-C6 door, window, motion, or smoke sensors.</p>
                        {when (canOperate currentTenant) registerFirstSensorBtn}
                    </div>
                |]
                else [hsx|
                    <div class="wanaka-list">
                        {forEach allSensors renderSensorRow}
                    </div>
                |]

        renderSensorsSection :: Html
        renderSensorsSection = [hsx|
            <section class="wanaka-card">
                <div class="wanaka-card-header">
                    <div>
                        <h2 class="wanaka-card-title">Registered Sensors ({length allSensors})</h2>
                        <p class="wanaka-card-subtitle">ESP32-C6 sensor inventory, operational status, and per-sensor STAY / AWAY inclusion</p>
                    </div>
                    {when (canOperate currentTenant) registerSensorSmallBtn}
                </div>

                {renderAutoConfigProtocolHint}
                {renderSensorsBody}
            </section>
        |]

        zonePill :: Zone -> Html
        zonePill z = [hsx|<span class="wanaka-badge wanaka-badge-emerald">{z.name}</span>|]

        unassignedPill :: Html
        unassignedPill = [hsx|<span class="wanaka-badge wanaka-badge-slate">Unassigned</span>|]

        stayShortBadge :: Html
        stayShortBadge = [hsx|<span class="wanaka-badge wanaka-badge-amber">STAY</span>|]

        awayShortBadge :: Html
        awayShortBadge = [hsx|<span class="wanaka-badge wanaka-badge-rose">AWAY</span>|]

        renderSensorControls :: Sensor -> Text -> Html
        renderSensorControls sensor sIdText = [hsx|
            <form method="POST" action={"/sensors/" <> sIdText <> "/presets"} class="wanaka-row" style="gap: 10px;">
                <select name="status" class="wanaka-select" style="width: 155px; height: 36px; font-size: 12px;">
                    <option value="ACTIVE" selected={sensor.status == SensorActive}>ACTIVE</option>
                    <option value="INACTIVE" selected={sensor.status == SensorInactive}>INACTIVE</option>
                    <option value="TRIGGERED" selected={sensor.status == SensorTriggered}>TRIGGERED</option>
                    <option value="MALFUNCTIONING" selected={sensor.status == SensorMalfunctioning}>MALFUNCTIONING</option>
                </select>
                <label class="wanaka-row" style="font-size: 12px; font-weight: 600; cursor: pointer;">
                    <input type="checkbox" name="armStay" value="true" checked={sensor.armStay} class="wanaka-checkbox"/>
                    <span>STAY</span>
                </label>
                <label class="wanaka-row" style="font-size: 12px; font-weight: 600; cursor: pointer;">
                    <input type="checkbox" name="armAway" value="true" checked={sensor.armAway} class="wanaka-checkbox"/>
                    <span>AWAY</span>
                </label>
                <button type="submit" class="wanaka-btn wanaka-btn-secondary wanaka-btn-sm">Update</button>
            </form>
        |]

        renderSensorRow :: Sensor -> Html
        renderSensorRow sensor =
            let sIdText = UUID.toText (unpackId sensor.id)
                linkedZones = zonesForSensor sensor.id
            in [hsx|
                <div class="wanaka-list-row">
                    <div class="wanaka-row" style="gap: 12px;">
                        <div class="wanaka-icon-badge wanaka-icon-badge-sm tone-sky" aria-hidden="true">
                            {sensorTypeIcon sensor.sensorType}
                        </div>
                        <div>
                            <div class="wanaka-row">
                                <strong>{sensorDisplayName sensor}</strong>
                                <span class="wanaka-badge wanaka-badge-slate">{sensorTypeToText sensor.sensorType}</span>
                                {sensorStatusBadge sensor.status}
                            </div>
                            <div style="margin-top: 3px; font-size: 11px; color: var(--text-muted); font-family: ui-monospace, SFMono-Regular, Menlo, monospace;">
                                {sensor.location} · ID: {UUID.toText sensor.sensorId}
                            </div>
                            <div class="wanaka-chip-list" style="margin-top: 5px;">
                                {if null linkedZones then unassignedPill else forEach linkedZones zonePill}
                                {when sensor.armStay stayShortBadge}
                                {when sensor.armAway awayShortBadge}
                            </div>
                        </div>
                    </div>

                    {when (canOperate currentTenant) (renderSensorControls sensor sIdText)}
                </div>
            |]

        renderCreateZoneModal :: Html
        renderCreateZoneModal =
            modalSheet
                "create-zone-modal"
                "Create Security Zone"
                "Group related sensors into a logical area and choose its default STAY / AWAY arming presets."
                "tone-emerald"
                layersIcon
                "/zones/create"
                False
                createZoneBody
                [hsx|<span class="wanaka-card-subtitle">Zones can be toggled anytime</span>|]
                [hsx|<button type="submit" class="wanaka-btn wanaka-btn-primary">Create Zone</button>|]

        createZoneBody :: Html
        createZoneBody = [hsx|
            <div class="wanaka-section-card wanaka-field">
                <div class="wanaka-field-header">
                    <label for="sensor-physical-id-input" class="wanaka-label">Physical Sensor ID (UUID)</label>
                    <span style="font-size: 11px; color: var(--text-muted);">Auto-generated if left blank</span>
                </div>
                <div class="wanaka-row" style="align-items: stretch;">
                    <input
                        id="sensor-physical-id-input"
                        name="sensorId"
                        type="text"
                        class="wanaka-input"
                        style="flex: 1; font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 13px;"
                        placeholder="e.g. 550e8400-e29b-41d4-a716-446655440000"
                        pattern="[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"
                    />
                    <button
                        type="button"
                        class="wanaka-btn wanaka-btn-secondary"
                        style="height: 44px;"
                        data-generate-uuid="sensor-physical-id-input"
                    >
                        Generate UUID
                    </button>
                </div>
            </div>

            <div class="wanaka-section-card wanaka-grid-2">
                <div class="wanaka-field">
                    <div class="wanaka-field-header">
                        <label for="zone-name-input" class="wanaka-label">Zone Name</label>
                    </div>
                    <input id="zone-name-input" name="name" type="text" class="wanaka-input" placeholder="e.g. Ground Floor" required="required"/>
                </div>
                <div class="wanaka-field">
                    <div class="wanaka-field-header">
                        <label for="zone-state-select" class="wanaka-label">Initial State</label>
                    </div>
                    <select id="zone-state-select" name="state" class="wanaka-select">
                        <option value="ENABLED" selected="selected">ENABLED</option>
                        <option value="DISABLED">DISABLED</option>
                    </select>
                </div>
            </div>

            <div class="wanaka-section-card wanaka-stack" style="gap: 10px;">
                <div class="wanaka-label">Preconfigured Arming Presets</div>
                <label class="wanaka-toggle-card">
                    <div>
                        <div class="wanaka-toggle-title">Include in STAY mode</div>
                        <div class="wanaka-toggle-sub">Automatically armed when someone chooses Arm Stay</div>
                    </div>
                    <input type="checkbox" name="armStay" value="true" class="wanaka-checkbox"/>
                </label>
                <label class="wanaka-toggle-card">
                    <div>
                        <div class="wanaka-toggle-title">Include in AWAY mode</div>
                        <div class="wanaka-toggle-sub">Automatically armed when everyone leaves (Arm Away)</div>
                    </div>
                    <input type="checkbox" name="armAway" value="true" checked="checked" class="wanaka-checkbox"/>
                </label>
            </div>
        |]

        renderRegisterSensorModal :: Html
        renderRegisterSensorModal =
            modalSheet
                "register-sensor-modal"
                "Register ESP32-C6 Sensor"
                "Add a new hardware sensor, configure STAY / AWAY presets, and optionally attach it to zones immediately."
                "tone-sky"
                cpuIcon
                "/sensors/create"
                True
                registerSensorBody
                [hsx|<span class="wanaka-card-subtitle">Presets default by sensor type</span>|]
                [hsx|<button type="submit" class="wanaka-btn wanaka-btn-primary">Register Sensor</button>|]

        renderZoneAssignRow :: Zone -> Html
        renderZoneAssignRow z = [hsx|
            <label class="wanaka-toggle-card">
                <div>
                    <div class="wanaka-toggle-title">{z.name}</div>
                    <div class="wanaka-toggle-sub">{zoneStateToText z.state}</div>
                </div>
                <input type="checkbox" name="zoneIds" value={UUID.toText (unpackId z.id)} class="wanaka-checkbox"/>
            </label>
        |]

        renderOptionalZonesBlock :: Html
        renderOptionalZonesBlock = [hsx|
            <div class="wanaka-section-card wanaka-stack" style="gap: 8px;">
                <div class="wanaka-label">Assign to Zone(s) (Optional)</div>
                {forEach allZones renderZoneAssignRow}
            </div>
        |]

        registerSensorBody :: Html
        registerSensorBody = [hsx|
            <div class="wanaka-section-card">
                <div class="wanaka-label" style="margin-bottom: 10px;">Sensor Type</div>
                <div class="wanaka-tile-grid-5">
                    {sensorTile "DOOR" "Door" SensorDoor True}
                    {sensorTile "WINDOW" "Window" SensorWindow False}
                    {sensorTile "MOTION" "Motion" SensorMotion False}
                    {sensorTile "SMOKE" "Smoke" SensorSmoke False}
                    {sensorTile "SIREN" "Siren" SensorSiren False}
                </div>
            </div>

            <div class="wanaka-section-card wanaka-field">
                <div class="wanaka-field-header">
                    <label for="sensor-physical-id-input" class="wanaka-label">Physical Sensor ID (UUID)</label>
                    <span style="font-size: 11px; color: var(--text-muted);">Auto-generated if left blank</span>
                </div>
                <div class="wanaka-row" style="align-items: stretch;">
                    <input
                        id="sensor-physical-id-input"
                        name="sensorId"
                        type="text"
                        class="wanaka-input"
                        style="flex: 1; font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 13px;"
                        placeholder="e.g. 550e8400-e29b-41d4-a716-446655440000"
                        pattern="[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"
                    />
                    <button
                        type="button"
                        class="wanaka-btn wanaka-btn-secondary"
                        style="height: 44px;"
                        data-generate-uuid="sensor-physical-id-input"
                    >
                        Generate UUID
                    </button>
                </div>
            </div>

            <div class="wanaka-section-card wanaka-grid-2">
                <div class="wanaka-field">
                    <div class="wanaka-field-header">
                        <label for="sensor-name-input" class="wanaka-label">Sensor Name</label>
                    </div>
                    <input id="sensor-name-input" name="name" type="text" class="wanaka-input" placeholder="e.g. Front Door Contact"/>
                </div>
                <div class="wanaka-field">
                    <div class="wanaka-field-header">
                        <label for="sensor-location-input" class="wanaka-label">Location</label>
                    </div>
                    <input id="sensor-location-input" name="location" type="text" class="wanaka-input" placeholder="e.g. Front Entrance" required="required"/>
                </div>
            </div>

            <div class="wanaka-section-card wanaka-field">
                <div class="wanaka-field-header">
                    <label for="sensor-status-select" class="wanaka-label">Status</label>
                </div>
                <select id="sensor-status-select" name="status" class="wanaka-select">
                    <option value="ACTIVE" selected="selected">ACTIVE</option>
                    <option value="INACTIVE">INACTIVE</option>
                    <option value="MALFUNCTIONING">MALFUNCTIONING</option>
                </select>
            </div>

            <div class="wanaka-section-card wanaka-stack" style="gap: 10px;">
                <div class="wanaka-label">Arming Presets</div>
                <label class="wanaka-toggle-card">
                    <div>
                        <div class="wanaka-toggle-title">Active in STAY preset</div>
                        <div class="wanaka-toggle-sub">Recommended for perimeter doors, windows &amp; smoke detectors</div>
                    </div>
                    <input type="checkbox" name="armStay" value="true" checked="checked" class="wanaka-checkbox"/>
                </label>
                <label class="wanaka-toggle-card">
                    <div>
                        <div class="wanaka-toggle-title">Active in AWAY preset</div>
                        <div class="wanaka-toggle-sub">Monitored whenever the system is armed in AWAY mode</div>
                    </div>
                    <input type="checkbox" name="armAway" value="true" checked="checked" class="wanaka-checkbox"/>
                </label>
            </div>

            {when (not (null allZones)) renderOptionalZonesBlock}
        |]

        sensorTile :: Text -> Text -> SensorType -> Bool -> Html
        sensorTile val label st isDefault = [hsx|
            <label class="wanaka-tile-option">
                <input type="radio" name="sensorType" value={val} checked={isDefault}/>
                <div class="wanaka-tile-card">
                    {sensorTypeIcon st}
                    <span>{label}</span>
                </div>
            </label>
        |]
