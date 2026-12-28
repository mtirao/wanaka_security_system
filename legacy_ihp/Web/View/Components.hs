module Web.View.Components
    ( modalSheet
    , sensorTypeIcon
    , sensorStatusBadge
    , messageTypeBadge
    , shieldIcon
    , lockIcon
    , unlockIcon
    , slidersIcon
    , plusIcon
    , usersIcon
    , layersIcon
    , cpuIcon
    , radioIcon
    ) where

import IHP.ViewPrelude
import Generated.Types
import Application.Api.Models (messageTypeToText, sensorStatusToText)

-- | Unified Wanaka Modal Sheet (pinned tinted header + scrollable body + pinned footer)
modalSheet
    :: Text    -- ^ Modal DOM id
    -> Text    -- ^ Title
    -> Text    -- ^ Subtitle
    -> Text    -- ^ Tone class ("tone-emerald", "tone-sky", "tone-amber", "tone-rose")
    -> Html    -- ^ Header icon SVG
    -> Text    -- ^ Form action URL
    -> Bool    -- ^ Large modal width
    -> Html    -- ^ Scrollable body fields
    -> Html    -- ^ Footer left metadata
    -> Html    -- ^ Footer right submit button
    -> Html
modalSheet modalId title subtitle toneClass iconHtml formAction isLarge bodyHtml footerLeft submitBtn =
    let modalClass :: Text
        modalClass = if isLarge then "wanaka-modal wanaka-modal-lg" else "wanaka-modal"
        titleId = modalId <> "-title"
    in [hsx|
        <div id={modalId} class="wanaka-modal-backdrop" role="dialog" aria-modal="true" aria-labelledby={titleId} aria-hidden="true">
            <div class={modalClass}>
                <div class="wanaka-modal-header">
                    <div class="wanaka-modal-header-left">
                        <div class={"wanaka-icon-badge " <> toneClass} aria-hidden="true">
                            {iconHtml}
                        </div>
                        <div>
                            <h2 id={titleId} class="wanaka-modal-title">{title}</h2>
                            <p class="wanaka-modal-subtitle">{subtitle}</p>
                        </div>
                    </div>
                    <button type="button" class="wanaka-modal-close" data-modal-close="true" aria-label="Close modal">
                        {closeIcon}
                    </button>
                </div>

                <form method="POST" action={formAction} class="wanaka-modal-form">
                    <div class="wanaka-modal-body">
                        {bodyHtml}
                    </div>
                    <div class="wanaka-modal-footer">
                        <div>{footerLeft}</div>
                        <div class="wanaka-modal-footer-actions">
                            <button type="button" class="wanaka-btn wanaka-btn-secondary" data-modal-close="true">Cancel</button>
                            {submitBtn}
                        </div>
                    </div>
                </form>
            </div>
        </div>
    |]

sensorStatusBadge :: SensorStatus -> Html
sensorStatusBadge st =
    let cls :: Text
        cls = case st of
            SensorActive -> "wanaka-badge wanaka-badge-emerald"
            SensorInactive -> "wanaka-badge wanaka-badge-slate"
            SensorTriggered -> "wanaka-badge wanaka-badge-rose"
            SensorMalfunctioning -> "wanaka-badge wanaka-badge-amber"
    in [hsx|<span class={cls}>{sensorStatusToText st}</span>|]

messageTypeBadge :: MessageType -> Html
messageTypeBadge mt =
    let cls :: Text
        cls = case mt of
            MessageInfo -> "wanaka-badge wanaka-badge-sky"
            MessageWarn -> "wanaka-badge wanaka-badge-amber"
            MessageFail -> "wanaka-badge wanaka-badge-rose"
            MessageAlert -> "wanaka-badge wanaka-badge-rose"
    in [hsx|<span class={cls}>{messageTypeToText mt}</span>|]

sensorTypeIcon :: SensorType -> Html
sensorTypeIcon = \case
    SensorDoor ->
        preEscapedToHtml ("<svg width='18' height='18' viewBox='0 0 24 24' fill='none' stroke='currentColor' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'><path d='M13 4h3a2 2 0 0 1 2 2v14'/><path d='M2 20h3'/><path d='M13 20h9'/><path d='M10 12v.01'/><path d='M13 4.562v16.157a1 1 0 0 1-1.242.97L5 20V5.562a2 2 0 0 1 1.515-1.94l4-1A2 2 0 0 1 13 4.561Z'/></svg>" :: Text)
    SensorWindow ->
        preEscapedToHtml ("<svg width='18' height='18' viewBox='0 0 24 24' fill='none' stroke='currentColor' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'><rect x='3' y='3' width='18' height='18' rx='2'/><path d='M12 3v18'/><path d='M3 12h18'/></svg>" :: Text)
    SensorMotion ->
        preEscapedToHtml ("<svg width='18' height='18' viewBox='0 0 24 24' fill='none' stroke='currentColor' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'><path d='M4.9 19.1C1 15.2 1 8.8 4.9 4.9'/><path d='M7.8 16.2c-2.3-2.3-2.3-6.1 0-8.5'/><circle cx='12' cy='12' r='2'/><path d='M16.2 7.8c2.3 2.3 2.3 6.1 0 8.5'/><path d='M19.1 4.9C23 8.8 23 15.1 19.1 19'/></svg>" :: Text)
    SensorSmoke ->
        preEscapedToHtml ("<svg width='18' height='18' viewBox='0 0 24 24' fill='none' stroke='currentColor' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'><path d='M8.5 14.5A2.5 2.5 0 0 0 11 12c0-1.38-.5-2-1-3-1.072-2.143-.224-4.054 2-6 .5 2.5 2 4.9 4 6.5 2 1.6 3 3.5 3 5.5a7 7 0 1 1-14 0c0-1.153.433-2.294 1-3a2.5 2.5 0 0 0 2.5 2.5z'/></svg>" :: Text)
    SensorSiren ->
        preEscapedToHtml ("<svg width='18' height='18' viewBox='0 0 24 24' fill='none' stroke='currentColor' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'><path d='M7 18v-6a5 5 0 1 1 10 0v6'/><path d='M5 21a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-1a2 2 0 0 0-2-2H7a2 2 0 0 0-2 2z'/><path d='M21 12h1'/><path d='M18.5 4.5 18 5'/><path d='M2 12h1'/><path d='M12 2v1'/><path d='m4.929 4.929.707.707'/></svg>" :: Text)

closeIcon :: Html
closeIcon = preEscapedToHtml ("<svg width='18' height='18' viewBox='0 0 24 24' fill='none' stroke='currentColor' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'><line x1='18' y1='6' x2='6' y2='18'/><line x1='6' y1='6' x2='18' y2='18'/></svg>" :: Text)

shieldIcon :: Html
shieldIcon = preEscapedToHtml ("<svg width='22' height='22' viewBox='0 0 24 24' fill='none' stroke='currentColor' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'><path d='M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z'/></svg>" :: Text)

lockIcon :: Html
lockIcon = preEscapedToHtml ("<svg width='20' height='20' viewBox='0 0 24 24' fill='none' stroke='currentColor' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'><rect x='3' y='11' width='18' height='11' rx='2' ry='2'/><path d='M7 11V7a5 5 0 0 1 10 0v4'/></svg>" :: Text)

unlockIcon :: Html
unlockIcon = preEscapedToHtml ("<svg width='20' height='20' viewBox='0 0 24 24' fill='none' stroke='currentColor' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'><rect x='3' y='11' width='18' height='11' rx='2' ry='2'/><path d='M7 11V7a5 5 0 0 1 9.9-1'/></svg>" :: Text)

slidersIcon :: Html
slidersIcon = preEscapedToHtml ("<svg width='20' height='20' viewBox='0 0 24 24' fill='none' stroke='currentColor' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'><line x1='4' y1='21' x2='4' y2='14'/><line x1='4' y1='10' x2='4' y2='3'/><line x1='12' y1='21' x2='12' y2='12'/><line x1='12' y1='8' x2='12' y2='3'/><line x1='20' y1='21' x2='20' y2='16'/><line x1='20' y1='12' x2='20' y2='3'/><line x1='1' y1='14' x2='7' y2='14'/><line x1='9' y1='8' x2='15' y2='8'/><line x1='17' y1='16' x2='23' y2='16'/></svg>" :: Text)

plusIcon :: Html
plusIcon = preEscapedToHtml ("<svg width='16' height='16' viewBox='0 0 24 24' fill='none' stroke='currentColor' stroke-width='2.2' stroke-linecap='round' stroke-linejoin='round'><line x1='12' y1='5' x2='12' y2='19'/><line x1='5' y1='12' x2='19' y2='12'/></svg>" :: Text)

usersIcon :: Html
usersIcon = preEscapedToHtml ("<svg width='20' height='20' viewBox='0 0 24 24' fill='none' stroke='currentColor' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'><path d='M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2'/><circle cx='9' cy='7' r='4'/><path d='M22 21v-2a4 4 0 0 0-3-3.87'/><path d='M16 3.13a4 4 0 0 1 0 7.75'/></svg>" :: Text)

layersIcon :: Html
layersIcon = preEscapedToHtml ("<svg width='20' height='20' viewBox='0 0 24 24' fill='none' stroke='currentColor' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'><polygon points='12 2 2 7 12 12 22 7 12 2'/><polyline points='2 17 12 22 22 17'/><polyline points='2 12 12 17 22 12'/></svg>" :: Text)

cpuIcon :: Html
cpuIcon = preEscapedToHtml ("<svg width='20' height='20' viewBox='0 0 24 24' fill='none' stroke='currentColor' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'><rect x='4' y='4' width='16' height='16' rx='2'/><rect x='9' y='9' width='6' height='6'/><path d='M15 2v2'/><path d='M15 20v2'/><path d='M2 15h2'/><path d='M2 9h2'/><path d='M20 15h2'/><path d='M20 9h2'/><path d='M9 2v2'/><path d='M9 20v2'/></svg>" :: Text)

radioIcon :: Html
radioIcon = preEscapedToHtml ("<svg width='16' height='16' viewBox='0 0 24 24' fill='none' stroke='currentColor' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'><path d='M4.9 19.1C1 15.2 1 8.8 4.9 4.9'/><path d='M7.8 16.2c-2.3-2.3-2.3-6.1 0-8.5'/><circle cx='12' cy='12' r='2'/><path d='M16.2 7.8c2.3 2.3 2.3 6.1 0 8.5'/><path d='M19.1 4.9C23 8.8 23 15.1 19.1 19'/></svg>" :: Text)
