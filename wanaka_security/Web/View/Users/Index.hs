module Web.View.Users.Index where

import Web.View.Prelude
import Web.View.Components
import Application.Security.Session (roleLabel)
import IHP.ModelSupport (unpackId)
import qualified Data.UUID as UUID

data UsersView = UsersView
    { currentTenant :: !Tenant
    , maybeSuccess :: !(Maybe Text)
    , maybeError :: !(Maybe Text)
    , allTenants :: ![Tenant]
    }

instance View UsersView where
    html UsersView { .. } =
        appShellLayout currentTenant "users" maybeSuccess maybeError [hsx|
            <div class="wanaka-page-header">
                <div>
                    <h1 class="wanaka-page-title">Users &amp; Access Control</h1>
                    <p class="wanaka-page-subtitle">Configure accounts and permission levels (Admin, Operator, Viewer)</p>
                </div>
                <div class="wanaka-header-actions">
                    <button type="button" class="wanaka-btn wanaka-btn-primary" data-modal-open="create-user-modal">
                        {plusIcon}
                        <span>Add User</span>
                    </button>
                </div>
            </div>

            <div class="wanaka-grid-3" style="margin-bottom: 20px;">
                <div class="wanaka-kpi">
                    <div class="wanaka-kpi-label">Admin</div>
                    <div class="wanaka-kpi-value">{countRole RoleAdmin}</div>
                    <div class="wanaka-kpi-meta">Full system setup, users, devices &amp; alarm control</div>
                </div>
                <div class="wanaka-kpi">
                    <div class="wanaka-kpi-label">Operator</div>
                    <div class="wanaka-kpi-value">{countRole RoleOperator}</div>
                    <div class="wanaka-kpi-meta">Arm/disarm (Stay, Away, Custom) &amp; manage sensors/zones</div>
                </div>
                <div class="wanaka-kpi">
                    <div class="wanaka-kpi-label">Viewer</div>
                    <div class="wanaka-kpi-value">{countRole RoleViewer}</div>
                    <div class="wanaka-kpi-meta">Read-only access to status, zones, sensors &amp; MQTT log</div>
                </div>
            </div>

            <section class="wanaka-card">
                <div class="wanaka-card-header">
                    <div>
                        <h2 class="wanaka-card-title">Registered Accounts ({length allTenants})</h2>
                        <p class="wanaka-card-subtitle">Changes take effect immediately for active sessions</p>
                    </div>
                </div>

                <div class="wanaka-list">
                    {forEach allTenants renderTenantRow}
                </div>
            </section>

            {renderCreateUserModal}
        |]
      where
        countRole :: TenantRole -> Int
        countRole r = length (filter (\t -> t.role_ == r) allTenants)

        roleBadgeClass :: TenantRole -> Text
        roleBadgeClass = \case
            RoleAdmin -> "wanaka-badge wanaka-badge-sky"
            RoleOperator -> "wanaka-badge wanaka-badge-emerald"
            RoleViewer -> "wanaka-badge wanaka-badge-slate"

        youBadge :: Html
        youBadge = [hsx|<span class="wanaka-badge wanaka-badge-emerald">You</span>|]

        activeStatusBadge :: Html
        activeStatusBadge = [hsx|<span class="wanaka-badge wanaka-badge-emerald">Active</span>|]

        disabledStatusBadge :: Html
        disabledStatusBadge = [hsx|<span class="wanaka-badge wanaka-badge-rose">Disabled</span>|]

        renderToggleAccountForm :: Text -> Bool -> Html
        renderToggleAccountForm tIdText isEnabled = [hsx|
            <form method="POST" action={"/users/" <> tIdText <> "/toggle"}>
                <button type="submit" class={if isEnabled then ("wanaka-btn wanaka-btn-danger wanaka-btn-sm" :: Text) else "wanaka-btn wanaka-btn-primary wanaka-btn-sm"}>
                    {if isEnabled then ("Disable" :: Text) else "Enable"}
                </button>
            </form>
        |]

        renderTenantRow :: Tenant -> Html
        renderTenantRow tenant =
            let tIdText = UUID.toText (unpackId tenant.id)
                isSelf = tenant.id == currentTenant.id
                isEnabled = tenant.status == "enabled"
            in [hsx|
                <div class="wanaka-list-row">
                    <div>
                        <div class="wanaka-row">
                            <strong>{tenant.username}</strong>
                            {when isSelf youBadge}
                            <span class={roleBadgeClass tenant.role_}>{roleLabel tenant.role_}</span>
                            {if isEnabled then activeStatusBadge else disabledStatusBadge}
                        </div>
                    </div>

                    <div class="wanaka-row" style="gap: 8px;">
                        <form method="POST" action={"/users/" <> tIdText <> "/role"} class="wanaka-row" style="gap: 6px;">
                            <select name="role" class="wanaka-select" style="width: 130px; height: 34px; font-size: 12px;">
                                <option value="ADMIN" selected={tenant.role_ == RoleAdmin}>Admin</option>
                                <option value="OPERATOR" selected={tenant.role_ == RoleOperator}>Operator</option>
                                <option value="VIEWER" selected={tenant.role_ == RoleViewer}>Viewer</option>
                            </select>
                            <button type="submit" class="wanaka-btn wanaka-btn-secondary wanaka-btn-sm">Set role</button>
                        </form>

                        <form method="POST" action={"/users/" <> tIdText <> "/password"} class="wanaka-row" style="gap: 6px;">
                            <input
                                type="password"
                                name="password"
                                placeholder="New password"
                                minlength="6"
                                required="required"
                                class="wanaka-input"
                                style="width: 145px; height: 34px; font-size: 12px;"
                            />
                            <button type="submit" class="wanaka-btn wanaka-btn-secondary wanaka-btn-sm">Reset pwd</button>
                        </form>

                        {when (not isSelf) (renderToggleAccountForm tIdText isEnabled)}
                    </div>
                </div>
            |]

        renderCreateUserModal :: Html
        renderCreateUserModal =
            modalSheet
                "create-user-modal"
                "Create User Account"
                "Provision a new user and assign their access level."
                "tone-sky"
                usersIcon
                "/users/create"
                False
                createUserBody
                [hsx|<span class="wanaka-card-subtitle">Passwords are salted &amp; hashed</span>|]
                [hsx|<button type="submit" class="wanaka-btn wanaka-btn-primary">Create User</button>|]

        createUserBody :: Html
        createUserBody = [hsx|
            <div class="wanaka-section-card wanaka-grid-2">
                <div class="wanaka-field">
                    <div class="wanaka-field-header">
                        <label for="new-user-username" class="wanaka-label">Username</label>
                    </div>
                    <input id="new-user-username" name="username" type="text" class="wanaka-input" placeholder="e.g. family_member" required="required"/>
                </div>
                <div class="wanaka-field">
                    <div class="wanaka-field-header">
                        <label for="new-user-password" class="wanaka-label">Password</label>
                    </div>
                    <input id="new-user-password" name="password" type="password" minlength="6" class="wanaka-input" placeholder="Min 6 characters" required="required"/>
                </div>
            </div>

            <div class="wanaka-section-card">
                <div class="wanaka-label" style="margin-bottom: 10px;">Access Level</div>
                <div class="wanaka-tile-grid-3">
                    {roleTile "ADMIN" "Admin" "Full setup & users" False}
                    {roleTile "OPERATOR" "Operator" "Arm/disarm & sensors" True}
                    {roleTile "VIEWER" "Viewer" "Read-only status" False}
                </div>
            </div>
        |]

        roleTile :: Text -> Text -> Text -> Bool -> Html
        roleTile val title desc isDefault = [hsx|
            <label class="wanaka-tile-option">
                <input type="radio" name="role" value={val} checked={isDefault}/>
                <div class="wanaka-tile-card" style="min-height: 78px;">
                    <span>{title}</span>
                    <span style="font-size: 11px; font-weight: 400; color: var(--text-muted);">{desc}</span>
                </div>
            </label>
        |]
