import SwiftUI
import WanakaSecurityKit

struct AccountView: View {
    @Environment(AppStore.self) private var store
    let showAdminUsersLink: Bool

    @State private var showingProfileEditor = false
    @State private var showingChangePassword = false

    var body: some View {
        List {
            if let user = store.currentUser {
                Section("Signed In") {
                    HStack(spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(.brandGradient)
                                .frame(width: 48, height: 48)
                            Text(String(user.username.prefix(1)).uppercased())
                                .font(.title3.weight(.bold))
                                .foregroundStyle(.white)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(user.username)
                                .font(.headline)
                            Text("Role: \(user.role.displayName)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        StatusPill(text: user.role.displayName, tint: .brand)
                    }
                    .padding(.vertical, 4)

                    Button {
                        showingProfileEditor = true
                    } label: {
                        Label(store.currentProfile == nil ? "Set Up Contact Profile" : "Edit Contact Profile", systemImage: "person.text.rectangle")
                    }

                    Button {
                        showingChangePassword = true
                    } label: {
                        Label("Change Password", systemImage: "key.fill")
                    }
                }
            }

            if showAdminUsersLink {
                Section("Administration") {
                    NavigationLink {
                        UsersView()
                    } label: {
                        Label("Users & Access", systemImage: "person.2")
                    }
                }
            }

            Section("Hub Connection") {
                LabeledContent("Server URL") {
                    Text(store.serverURLText)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Live Stream") {
                    Text(realtimeLabel)
                        .foregroundStyle(store.realtimeState == .connected ? Color.brand : Color.secondary)
                }
                if let dash = store.dashboard {
                    LabeledContent("Mosquitto MQTT") {
                        Text(dash.mqttConnected ? "Connected" : "Disconnected")
                            .foregroundStyle(dash.mqttConnected ? Color.brand : Color.orange)
                    }
                }
            }

            Section {
                Button(role: .destructive) {
                    Task { await store.signOut() }
                } label: {
                    Label("Sign Out & Change Server", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
        }
        .insetGroupedList()
        .navigationTitle("Account")
        .sheet(isPresented: $showingProfileEditor) {
            ProfileEditorSheet()
        }
        .sheet(isPresented: $showingChangePassword) {
            ChangeOwnPasswordSheet()
        }
    }

    private var realtimeLabel: String {
        switch store.realtimeState {
        case .connected: return "Connected"
        case .connecting: return "Reconnecting…"
        case .disconnected: return "Disconnected"
        }
    }
}

struct ProfileEditorSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var firstName = ""
    @State private var lastName = ""
    @State private var email = ""
    @State private var cellPhone = ""
    @State private var phone = ""
    @State private var address = ""
    @State private var city = ""
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var saved = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    SheetIntroHeader(
                        symbol: "person.text.rectangle.fill",
                        tint: .brand,
                        description: "Keep your emergency contact details up to date on your Wanaka Security hub."
                    )

                    if let errorMessage {
                        InlineAlertBanner(tone: .error, message: errorMessage) {
                            self.errorMessage = nil
                        }
                    }

                    SheetSectionCard {
                        SheetField(label: "First Name") {
                            TextField("First name", text: $firstName)
                                .textFieldStyle(.plain)
                        }
                        SheetField(label: "Last Name") {
                            TextField("Last name", text: $lastName)
                                .textFieldStyle(.plain)
                        }
                        SheetField(label: "Email") {
                            TextField("you@example.com", text: $email)
                                .textFieldStyle(.plain)
                                .noAutocapitalization()
                                .keyboard(.email)
                        }
                        SheetField(label: "Mobile Phone") {
                            TextField("+1 555 000 0000", text: $cellPhone)
                                .textFieldStyle(.plain)
                                .keyboard(.phone)
                        }
                        SheetField(label: "Home Phone", trailing: "Optional") {
                            TextField("Optional", text: $phone)
                                .textFieldStyle(.plain)
                                .keyboard(.phone)
                        }
                        SheetField(label: "Address", trailing: "Optional") {
                            TextField("Street address", text: $address)
                                .textFieldStyle(.plain)
                        }
                        SheetField(label: "City", trailing: "Optional") {
                            TextField("City", text: $city)
                                .textFieldStyle(.plain)
                        }
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Contact Profile")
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
                    title: "Save Profile",
                    isSaving: isSaving,
                    isDisabled: firstName.isEmpty || lastName.isEmpty || email.isEmpty || cellPhone.isEmpty,
                    action: save
                )
            }
            .interactiveDismissDisabled(isSaving)
            .sensoryFeedback(.success, trigger: saved)
            .macOSSheetFrame()
            .onAppear {
                if let p = store.currentProfile {
                    firstName = p.firstname
                    lastName = p.lastname
                    email = p.email
                    cellPhone = p.cellphone
                    phone = p.phone
                    address = p.address
                    city = p.city
                }
            }
        }
    }

    private func save() {
        isSaving = true
        errorMessage = nil
        let dto = ProfileDTO(
            cellphone: cellPhone,
            email: email,
            firstname: firstName,
            lastname: lastName,
            phone: phone,
            gender: store.currentProfile?.gender ?? "",
            address: address,
            city: city,
            profileid: store.currentUser?.id
        )
        Task {
            defer { isSaving = false }
            do {
                try await store.saveProfile(dto)
                saved = true
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

struct ChangeOwnPasswordSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var saved = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    SheetIntroHeader(
                        symbol: "key.fill",
                        tint: .brand,
                        description: "Update your Wanaka Security password. Passwords are stored using Argon2id on your Raspberry Pi hub."
                    )

                    if let errorMessage {
                        InlineAlertBanner(tone: .error, message: errorMessage) {
                            self.errorMessage = nil
                        }
                    }

                    SheetSectionCard {
                        SheetField(label: "Current Password") {
                            SecureField("Current password", text: $currentPassword)
                                .textFieldStyle(.plain)
                        }
                        SheetField(label: "New Password", trailing: "Min 6 chars") {
                            SecureField("New password", text: $newPassword)
                                .textFieldStyle(.plain)
                        }
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Change Password")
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
                    isDisabled: currentPassword.isEmpty || newPassword.count < 6,
                    action: save
                )
            }
            .interactiveDismissDisabled(isSaving)
            .sensoryFeedback(.success, trigger: saved)
            .macOSSheetFrame(minHeight: 400, idealHeight: 440)
        }
    }

    private func save() {
        isSaving = true
        errorMessage = nil
        let cur = currentPassword
        let next = newPassword
        Task {
            defer { isSaving = false }
            do {
                try await store.changeOwnPassword(currentPassword: cur, newPassword: next)
                saved = true
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
