import SwiftUI
import WanakaSecurityKit

struct UsersView: View {
    @Environment(AppStore.self) private var store

    @State private var showingNewUser = false
    @State private var resetPasswordTarget: UserSummary?

    var body: some View {
        Group {
            if !store.isAdmin {
                ContentUnavailableView(
                    "Administrator Access Required",
                    systemImage: "lock.fill",
                    description: Text("Only Admin accounts can manage users and roles.")
                )
            } else {
                List {
                    if let banner = store.bannerMessage {
                        Section {
                            InlineAlertBanner(
                                tone: store.bannerIsError ? .error : .success,
                                message: banner
                            ) {
                                store.clearBanner()
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                        .listRowBackground(Color.clear)
                    }

                    Section("Users & Roles (\(store.users.count))") {
                        ForEach(store.users) { user in
                            userRow(user)
                        }
                    }
                }
                .insetGroupedList()
                .refreshable {
                    await store.refreshUsers()
                }
                .task {
                    await store.refreshUsers()
                }
            }
        }
        .navigationTitle("Users")
        .toolbar {
            if store.isAdmin {
                ToolbarItem(placement: .trailingAction) {
                    Button {
                        showingNewUser = true
                    } label: {
                        Label("Add User", systemImage: "person.badge.plus")
                    }
                }
            }
        }
        .sheet(isPresented: $showingNewUser) {
            CreateUserSheet()
        }
        .sheet(item: $resetPasswordTarget) { user in
            ResetUserPasswordSheet(user: user)
        }
    }

    private func userRow(_ user: UserSummary) -> some View {
        let isSelf = store.currentUser?.id == user.id
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(user.username)
                            .font(.body.weight(.semibold))
                        if isSelf {
                            StatusPill(text: "You", tint: .brandSky)
                        }
                    }
                    Text("Created \(user.createdAt.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer()
                StatusPill(
                    text: user.role.displayName,
                    tint: roleColor(user.role)
                )
                StatusPill(
                    text: user.isEnabled ? "Enabled" : "Disabled",
                    tint: user.isEnabled ? .brand : .secondary
                )
            }

            HStack(spacing: 10) {
                Menu {
                    ForEach(TenantRole.allCases) { role in
                        Button {
                            Task { await store.updateUserRole(id: user.id, role: role) }
                        } label: {
                            if user.role == role {
                                Label(role.displayName, systemImage: "checkmark")
                            } else {
                                Text(role.displayName)
                            }
                        }
                    }
                } label: {
                    Label("Role", systemImage: "person.badge.key")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    resetPasswordTarget = user
                } label: {
                    Label("Reset Password", systemImage: "key.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if !isSelf {
                    Button {
                        Task { await store.toggleUserStatus(user: user) }
                    } label: {
                        Text(user.isEnabled ? "Disable" : "Enable")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .tint(user.isEnabled ? .orange : .brand)
                    .controlSize(.small)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func roleColor(_ role: TenantRole) -> Color {
        switch role {
        case .admin: return .indigo
        case .operator: return .brand
        case .viewer: return .secondary
        }
    }
}
