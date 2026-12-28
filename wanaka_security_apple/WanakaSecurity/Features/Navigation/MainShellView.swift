import SwiftUI
import WanakaSecurityKit

enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case dashboard
    case zones
    case sensors
    case activity
    case users
    case account

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dashboard: return "Dashboard"
        case .zones: return "Zones"
        case .sensors: return "Sensors"
        case .activity: return "Activity"
        case .users: return "Users"
        case .account: return "Account"
        }
    }

    var symbol: String {
        switch self {
        case .dashboard: return "shield.lefthalf.filled"
        case .zones: return "square.grid.2x2"
        case .sensors: return "sensor.tag.radiowaves.forward"
        case .activity: return "bell.badge"
        case .users: return "person.2"
        case .account: return "person.crop.circle"
        }
    }
}

struct MainShellView: View {
    @Environment(AppStore.self) private var store
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var selectedSection: AppSection? = .dashboard
    @State private var selectedTab: AppSection = .dashboard

    var body: some View {
        #if os(macOS)
        splitViewShell
        #else
        if horizontalSizeClass == .compact {
            tabViewShell
        } else {
            splitViewShell
        }
        #endif
    }

    private var splitViewShell: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(selection: $selectedSection) {
                Section("Security") {
                    sidebarRow(.dashboard, badge: store.dashboard?.counts.criticalEvents ?? 0)
                    sidebarRow(.zones)
                    sidebarRow(.sensors)
                    sidebarRow(.activity, badge: store.dashboard?.activeEvents.count ?? 0)
                }

                Section("Administration") {
                    if store.isAdmin {
                        sidebarRow(.users)
                    }
                    sidebarRow(.account)
                }
            }
            .listStyle(.sidebar)
            .navigationTitle("Wanaka")
            .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 260)
        } detail: {
            NavigationStack {
                sectionView(for: selectedSection ?? .dashboard)
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    @ViewBuilder
    private func sidebarRow(_ section: AppSection, badge: Int = 0) -> some View {
        Label(section.title, systemImage: section.symbol)
            .badge(badge)
            .tag(section)
    }

    private var tabViewShell: some View {
        TabView(selection: $selectedTab) {
            NavigationStack { DashboardView() }
                .tabItem { Label("Dashboard", systemImage: AppSection.dashboard.symbol) }
                .badge(store.dashboard?.counts.criticalEvents ?? 0)
                .tag(AppSection.dashboard)

            NavigationStack { ZonesView() }
                .tabItem { Label("Zones", systemImage: AppSection.zones.symbol) }
                .tag(AppSection.zones)

            NavigationStack { SensorsView() }
                .tabItem { Label("Sensors", systemImage: AppSection.sensors.symbol) }
                .tag(AppSection.sensors)

            NavigationStack { ActivityLogView() }
                .tabItem { Label("Activity", systemImage: AppSection.activity.symbol) }
                .badge(store.dashboard?.activeEvents.count ?? 0)
                .tag(AppSection.activity)

            NavigationStack {
                AccountView(showAdminUsersLink: store.isAdmin)
            }
            .tabItem { Label("Account", systemImage: AppSection.account.symbol) }
            .tag(AppSection.account)
        }
    }

    @ViewBuilder
    private func sectionView(for section: AppSection) -> some View {
        switch section {
        case .dashboard:
            DashboardView()
        case .zones:
            ZonesView()
        case .sensors:
            SensorsView()
        case .activity:
            ActivityLogView()
        case .users:
            UsersView()
        case .account:
            AccountView(showAdminUsersLink: false)
        }
    }
}
