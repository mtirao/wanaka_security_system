import SwiftUI
import WanakaSecurityKit

struct CreateUserSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var username = ""
    @State private var password = ""
    @State private var role: TenantRole = .operator
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var saved = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    SheetIntroHeader(
                        symbol: "person.badge.plus",
                        tint: .indigo,
                        description: "Create a family or household account with Admin, Operator (arm/disarm & devices), or Viewer (read-only) access."
                    )

                    if let errorMessage {
                        InlineAlertBanner(tone: .error, message: errorMessage) {
                            self.errorMessage = nil
                        }
                    }

                    SheetSectionCard {
                        SheetField(label: "Username") {
                            TextField("e.g. maria", text: $username)
                                .textFieldStyle(.plain)
                                .noAutocapitalization()
                        }
                        SheetField(label: "Password", trailing: "Min 6 chars") {
                            SecureField("Enter password", text: $password)
                                .textFieldStyle(.plain)
                        }
                        SheetField(label: "Role") {
                            Picker("Role", selection: $role) {
                                ForEach(TenantRole.allCases) { r in
                                    Text(r.displayName).tag(r)
                                }
                            }
                            .pickerStyle(.segmented)
                        }
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("New User")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Add") { save() }
                            .fontWeight(.semibold)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                SheetBottomActionBar(
                    title: "Create User",
                    isSaving: isSaving,
                    isDisabled: username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.count < 6,
                    action: save
                )
            }
            .interactiveDismissDisabled(isSaving)
            .sensoryFeedback(.success, trigger: saved)
            .macOSSheetFrame()
        }
    }

    private func save() {
        isSaving = true
        errorMessage = nil
        let u = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let p = password
        let r = role
        Task {
            defer { isSaving = false }
            do {
                try await store.createUser(CreateUserRequest(username: u, password: p, role: r))
                saved = true
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

struct ResetUserPasswordSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let user: UserSummary

    @State private var newPassword = ""
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var saved = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    SheetIdentityCard(
                        symbol: "key.fill",
                        tint: .orange,
                        title: user.username,
                        subtitle: "Role: \(user.role.displayName)"
                    )

                    if let errorMessage {
                        InlineAlertBanner(tone: .error, message: errorMessage) {
                            self.errorMessage = nil
                        }
                    }

                    SheetField(label: "New Password", trailing: "Min 6 chars") {
                        SecureField("Enter new password", text: $newPassword)
                            .textFieldStyle(.plain)
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Reset Password")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Save") { save() }
                            .fontWeight(.semibold)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                SheetBottomActionBar(
                    title: "Update Password",
                    isSaving: isSaving,
                    isDisabled: newPassword.count < 6,
                    action: save
                )
            }
            .interactiveDismissDisabled(isSaving)
            .sensoryFeedback(.success, trigger: saved)
            .macOSSheetFrame(minHeight: 360, idealHeight: 400)
        }
    }

    private func save() {
        isSaving = true
        errorMessage = nil
        let p = newPassword
        Task {
            defer { isSaving = false }
            do {
                try await store.resetUserPassword(id: user.id, password: p)
                saved = true
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
