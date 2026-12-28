import SwiftUI

@main
struct WanakaSecurityApp: App {
    @State private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .tint(.brand)
                .task {
                    await store.restoreSessionIfAvailable()
                }
        }
        #if os(macOS)
        .defaultSize(width: 1120, height: 760)
        #endif
    }
}

struct RootView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        Group {
            if store.isRestoringSession {
                VStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(.brandGradient)
                            .frame(width: 64, height: 64)
                        Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    ProgressView("Connecting to Wanaka Security…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.isAuthenticated {
                MainShellView()
            } else {
                LoginView()
            }
        }
    }
}
