module Web.View.Layout (defaultLayout, authLayout, appShellLayout, Html) where

import IHP.ViewPrelude
import Generated.Types
import Web.Types
import Web.Routes
import Application.Helper.View
import Application.Security.Session (isAdmin, roleLabel)

defaultLayout :: Html -> Html
defaultLayout inner = [hsx|
<!DOCTYPE html>
<html lang="en">
    <head>
        <meta charset="utf-8"/>
        <meta name="viewport" content="width=device-width, initial-scale=1"/>
        <title>Wanaka Security</title>
        <link rel="stylesheet" href={assetPath "/app.css"}/>
    </head>
    <body>
        <div id="wanaka-progress-bar" aria-hidden="true"></div>
        {inner}
        <script src={assetPath "/app.js"} defer="defer"></script>
    </body>
</html>
|]

authLayout :: Html -> Html
authLayout inner = defaultLayout [hsx|
    <div class="wanaka-auth-wrap">
        {inner}
    </div>
|]

appShellLayout :: Tenant -> Text -> Maybe Text -> Maybe Text -> Html -> Html
appShellLayout currentTenant activeTab maybeSuccess maybeError content =
    defaultLayout [hsx|
        <div class="wanaka-shell">
            <aside class="wanaka-sidebar" aria-label="Main navigation">
                <a href="/" class="wanaka-brand">
                    <div class="wanaka-brand-emblem" aria-hidden="true">
                        {shieldSvg}
                    </div>
                    <div>
                        <div class="wanaka-brand-title">Wanaka Security</div>
                        <div class="wanaka-brand-sub">Raspberry Pi · MQTT Hub</div>
                    </div>
                </a>

                <nav class="wanaka-nav">
                    {navLink "/" "dashboard" "Alarm & Overview" homeSvg}
                    {navLink "/zones" "zones" "Zones & Sensors" layersSvg}
                    {when (isAdmin currentTenant) (navLink "/users" "users" "Users & Access" usersSvg)}
                </nav>

                <div class="wanaka-sidebar-footer">
                    <div class="wanaka-user-card">
                        <div style="min-width: 0;">
                            <div class="wanaka-user-name">{currentTenant.username}</div>
                            <span class={roleBadgeClass currentTenant.role_}>{roleLabel currentTenant.role_}</span>
                        </div>
                        <form method="POST" action="/logout">
                            <button type="submit" class="wanaka-btn wanaka-btn-ghost wanaka-btn-sm" title="Sign out">
                                Sign out
                            </button>
                        </form>
                    </div>
                </div>
            </aside>

            <div class="wanaka-main">
                <header class="wanaka-mobile-bar">
                    <a href="/" class="wanaka-row">
                        <div class="wanaka-brand-emblem" style="width: 32px; height: 32px; border-radius: 10px;" aria-hidden="true">
                            {shieldSvg}
                        </div>
                        <strong>Wanaka Security</strong>
                    </a>
                    <div class="wanaka-row">
                        <span class={roleBadgeClass currentTenant.role_}>{currentTenant.username}</span>
                        <form method="POST" action="/logout">
                            <button type="submit" class="wanaka-btn wanaka-btn-secondary wanaka-btn-sm">Sign out</button>
                        </form>
                    </div>
                </header>

                <nav class="wanaka-mobile-nav" aria-label="Mobile navigation">
                    {navLink "/" "dashboard" "Overview" homeSvg}
                    {navLink "/zones" "zones" "Zones & Sensors" layersSvg}
                    {when (isAdmin currentTenant) (navLink "/users" "users" "Users" usersSvg)}
                </nav>

                <main class="wanaka-content">
                    {renderFlash maybeSuccess maybeError}
                    {content}
                </main>
            </div>
        </div>
    |]
  where
    navLink :: Text -> Text -> Text -> Html -> Html
    navLink href key label iconHtml =
        let cls :: Text
            cls = if activeTab == key then "wanaka-nav-item is-active" else "wanaka-nav-item"
        in [hsx|
            <a href={href} class={cls}>
                {iconHtml}
                <span>{label}</span>
            </a>
        |]

    renderFlash :: Maybe Text -> Maybe Text -> Html
    renderFlash mOk mErr = renderOk mOk <> renderErr mErr
      where
        renderOk (Just msg) = [hsx|<div class="wanaka-alert wanaka-alert-success" role="status">{msg}</div>|]
        renderOk Nothing = mempty
        renderErr (Just msg) = [hsx|<div class="wanaka-alert wanaka-alert-error" role="alert">{msg}</div>|]
        renderErr Nothing = mempty

    roleBadgeClass :: TenantRole -> Text
    roleBadgeClass = \case
        RoleAdmin -> "wanaka-badge wanaka-badge-sky"
        RoleOperator -> "wanaka-badge wanaka-badge-emerald"
        RoleViewer -> "wanaka-badge wanaka-badge-slate"

    shieldSvg :: Html
    shieldSvg = preEscapedToHtml ("<svg width='20' height='20' viewBox='0 0 24 24' fill='none' stroke='currentColor' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'><path d='M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z'/></svg>" :: Text)

    homeSvg :: Html
    homeSvg = preEscapedToHtml ("<svg width='18' height='18' viewBox='0 0 24 24' fill='none' stroke='currentColor' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'><path d='m3 9 9-7 9 7v11a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z'/><polyline points='9 22 9 12 15 12 15 22'/></svg>" :: Text)

    layersSvg :: Html
    layersSvg = preEscapedToHtml ("<svg width='18' height='18' viewBox='0 0 24 24' fill='none' stroke='currentColor' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'><polygon points='12 2 2 7 12 12 22 7 12 2'/><polyline points='2 17 12 22 22 17'/><polyline points='2 12 12 17 22 12'/></svg>" :: Text)

    usersSvg :: Html
    usersSvg = preEscapedToHtml ("<svg width='18' height='18' viewBox='0 0 24 24' fill='none' stroke='currentColor' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'><path d='M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2'/><circle cx='9' cy='7' r='4'/><path d='M22 21v-2a4 4 0 0 0-3-3.87'/><path d='M16 3.13a4 4 0 0 1 0 7.75'/></svg>" :: Text)
