module Web.View.Sessions.New where

import Web.View.Prelude
import Web.View.Components (shieldIcon)

data NewSessionView = NewSessionView
    { maybeSuccess :: !(Maybe Text)
    , maybeError :: !(Maybe Text)
    , prefillUsername :: !Text
    }

instance View NewSessionView where
    html NewSessionView { .. } = authLayout [hsx|
        <div class="wanaka-auth-card">
            <div class="wanaka-auth-header">
                <div class="wanaka-auth-emblem" aria-hidden="true">
                    {shieldIcon}
                </div>
                <div>
                    <h1 class="wanaka-page-title" style="font-size: 22px;">Wanaka Security</h1>
                    <p class="wanaka-page-subtitle">Sign in to manage sensors, zones, and alarm status</p>
                </div>
            </div>

            {renderSuccessBanner maybeSuccess}
            {renderErrorBanner maybeError}

            <form method="POST" action="/login" class="wanaka-stack">
                <div class="wanaka-field">
                    <div class="wanaka-field-header">
                        <label for="login-username" class="wanaka-label">Username</label>
                    </div>
                    <input
                        id="login-username"
                        name="username"
                        type="text"
                        class="wanaka-input"
                        value={prefillUsername}
                        placeholder="admin"
                        autocomplete="username"
                        required="required"
                    />
                </div>

                <div class="wanaka-field">
                    <div class="wanaka-field-header">
                        <label for="login-password" class="wanaka-label">Password</label>
                    </div>
                    <input
                        id="login-password"
                        name="password"
                        type="password"
                        class="wanaka-input"
                        placeholder="Enter your password"
                        autocomplete="current-password"
                        required="required"
                    />
                </div>

                <button type="submit" class="wanaka-btn wanaka-btn-primary wanaka-btn-lg wanaka-btn-full" style="margin-top: 6px;">
                    Sign in
                </button>
            </form>

            <div class="wanaka-section-card" style="margin-top: 18px; font-size: 12px; color: var(--text-muted);">
                <strong>Initial setup:</strong> Default admin user is <code>admin</code> (override via <code>WANAKA_ADMIN_USER</code> / <code>WANAKA_ADMIN_PASSWORD</code>).
            </div>
        </div>
    |]
      where
        renderSuccessBanner :: Maybe Text -> Html
        renderSuccessBanner (Just msg) = [hsx|<div class="wanaka-alert wanaka-alert-success" role="status">{msg}</div>|]
        renderSuccessBanner Nothing = mempty

        renderErrorBanner :: Maybe Text -> Html
        renderErrorBanner (Just msg) = [hsx|<div class="wanaka-alert wanaka-alert-error" role="alert">{msg}</div>|]
        renderErrorBanner Nothing = mempty
