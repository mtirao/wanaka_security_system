import SwiftUI
import WanakaSecurityKit

struct LoginView: View {
    @Environment(AppStore.self) private var store

    @State private var serverURL: String = ""
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var isSigningIn = false
    @State private var isTestingConnection = false
    @State private var connectionResult: (ok: Bool, message: String)?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    // Brand header
                    VStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(.brandGradient)
                                .frame(width: 72, height: 72)
                                .shadow(color: Color.brand.opacity(0.28), radius: 14, y: 6)
                            Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                                .font(.system(size: 34, weight: .semibold))
                                .foregroundStyle(.white)
                                .accessibilityHidden(true)
                        }
                        Text("Wanaka Security")
                            .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        Text("Connect to your Raspberry Pi hub on your home network or VPN.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 20)

                    if let errorMessage {
                        InlineAlertBanner(tone: .error, message: errorMessage) {
                            self.errorMessage = nil
                        }
                    }

                    // Server URL Card
                    SheetSectionCard {
                        SheetField(label: "Server URL", trailing: "LAN / Tailscale / HTTPS") {
                            TextField("http://wanaka.local:8000", text: $serverURL)
                                .textFieldStyle(.plain)
                                .noAutocapitalization()
                                .keyboard(.url)
                                .accessibilityIdentifier("login.serverUrl")
                        }

                        HStack(spacing: 10) {
                            Button {
                                testServer()
                            } label: {
                                HStack(spacing: 6) {
                                    if isTestingConnection {
                                        ProgressView()
                                            .controlSize(.small)
                                    } else {
                                        Image(systemName: "antenna.radiowaves.left.and.right")
                                    }
                                    Text(isTestingConnection ? "Checking…" : "Test Connection")
                                }
                                .font(.subheadline.weight(.semibold))
                            }
                            .buttonStyle(SecondaryButtonStyle())
                            .disabled(isTestingConnection || serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            if let result = connectionResult {
                                StatusPill(
                                    text: result.ok ? "Reachable" : "Failed",
                                    tint: result.ok ? .brand : .red,
                                    symbol: result.ok ? "checkmark.circle.fill" : "xmark.circle.fill"
                                )
                            }
                        }

                        if let result = connectionResult {
                            Text(result.message)
                                .font(.caption)
                                .foregroundStyle(result.ok ? Color.brand : Color.red)
                        }
                    }

                    // Credentials Card
                    SheetSectionCard {
                        SheetField(label: "Username") {
                            TextField("admin", text: $username)
                                .textFieldStyle(.plain)
                                .noAutocapitalization()
                                .accessibilityIdentifier("login.username")
                        }

                        SheetField(label: "Password") {
                            SecureField("Enter password", text: $password)
                                .textFieldStyle(.plain)
                                .accessibilityIdentifier("login.password")
                                .onSubmit { performSignIn() }
                        }

                        Button {
                            performSignIn()
                        } label: {
                            HStack(spacing: 10) {
                                if isSigningIn {
                                    ProgressView()
                                        .tint(.white)
                                }
                                Text(isSigningIn ? "Signing In…" : "Sign In")
                            }
                        }
                        .buttonStyle(BrandButtonStyle())
                        .disabled(isSigningIn || username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
                        .opacity((username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty) ? 0.55 : 1)
                        .accessibilityIdentifier("login.signIn")
                    }
                }
                .padding(24)
                .frame(maxWidth: 460)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onAppear {
                if serverURL.isEmpty {
                    serverURL = store.serverURLText
                }
            }
        }
    }

    private func testServer() {
        isTestingConnection = true
        connectionResult = nil
        errorMessage = nil
        let target = serverURL
        Task {
            defer { isTestingConnection = false }
            do {
                let health = try await store.testConnection(rawURL: target)
                let mqtt = health.mqttConnected ? "MQTT Connected" : "MQTT Offline"
                connectionResult = (true, "Connected to \(health.service) v\(health.version) · \(mqtt)")
            } catch {
                connectionResult = (false, error.localizedDescription)
            }
        }
    }

    private func performSignIn() {
        guard !isSigningIn else { return }
        isSigningIn = true
        errorMessage = nil
        let target = serverURL
        let user = username
        let pass = password
        Task {
            defer { isSigningIn = false }
            do {
                try await store.signIn(rawServerURL: target, username: user, password: pass)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
