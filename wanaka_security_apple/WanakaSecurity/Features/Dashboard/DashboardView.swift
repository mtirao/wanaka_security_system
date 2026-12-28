import SwiftUI
import WanakaSecurityKit

struct DashboardView: View {
    @Environment(AppStore.self) private var store
    @State private var showCustomArmSheet = false

    var body: some View {
        Group {
            if let dash = store.dashboard {
                dashboardList(dash)
            } else if let error = store.lastError {
                ContentUnavailableView {
                    Label("Unable to Load Dashboard", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try Again") {
                        Task { await store.refreshAll() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.brand)
                }
            } else {
                ProgressView("Loading security status…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Dashboard")
        .toolbar {
            ToolbarItem(placement: .trailingAction) {
                HStack(spacing: 10) {
                    liveConnectionPill
                    Button {
                        Task { await store.refreshAll() }
                    } label: {
                        if store.isRefreshing {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(store.isRefreshing)
                    .accessibilityLabel("Refresh dashboard")
                }
            }
        }
        .sheet(isPresented: $showCustomArmSheet) {
            CustomArmSheet()
        }
    }

    private var liveConnectionPill: some View {
        let (label, color): (String, Color) = switch store.realtimeState {
        case .connected: ("Live", .brand)
        case .connecting: ("Syncing", .orange)
        case .disconnected: ("Offline", .secondary)
        }
        return StatusPill(text: label, tint: color, symbol: "circle.fill")
    }

    @ViewBuilder
    private func dashboardList(_ dash: DashboardResponse) -> some View {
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

            // Hero Status Card
            Section {
                heroStatusCard(dash)
            }
            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
            .listRowBackground(Color.clear)

            // Live Arm/Disarm MQTT Confirmation Tracker
            if !dash.armCommand.isIdle {
                Section("Sensor Confirmation") {
                    armTrackerCard(dash.armCommand)
                }
            }

            // Active Alerts, Warnings & Failures
            if !dash.activeEvents.isEmpty {
                Section {
                    ForEach(dash.activeEvents) { event in
                        activeEventRow(event)
                    }
                } header: {
                    HStack {
                        Text("Active Notices (\(dash.activeEvents.count))")
                        Spacer()
                        if store.canOperate {
                            Button("Clear All") {
                                Task { await store.clearAllEvents() }
                            }
                            .font(.caption.weight(.semibold))
                            .textCase(nil)
                        }
                    }
                }
            }

            // Arming Controls (Operator / Admin)
            if store.canOperate {
                Section("Alarm Controls") {
                    armControlsView(dash)
                }
            }

            // Armed Coverage Summary
            if dash.isArmed {
                Section("Currently Monitored") {
                    HStack {
                        Label("Armed Zones", systemImage: "square.grid.2x2")
                        Spacer()
                        Text("\(dash.armedZones.count)")
                            .font(.body.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Label("Armed Sensors", systemImage: "sensor.tag.radiowaves.forward")
                        Spacer()
                        Text("\(dash.armedSensors.count)")
                            .font(.body.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    ForEach(dash.armedSensors.prefix(6)) { sensor in
                        HStack(spacing: 10) {
                            Image(systemName: sensor.type.sfSymbol)
                                .foregroundStyle(.brand)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(sensor.displayName)
                                    .font(.subheadline.weight(.medium))
                                Text(sensor.location)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            StatusPill(
                                text: sensor.status.displayName,
                                tint: sensorStatusColor(sensor.status)
                            )
                        }
                    }
                }
            }

            // System Overview KPIs
            Section("System Overview") {
                HStack {
                    Label("Mosquitto MQTT", systemImage: "antenna.radiowaves.left.and.right")
                    Spacer()
                    StatusPill(
                        text: dash.mqttConnected ? "Connected" : "Disconnected",
                        tint: dash.mqttConnected ? .brand : .orange
                    )
                }
                HStack {
                    Label("Zones", systemImage: "square.grid.2x2")
                    Spacer()
                    Text("\(dash.counts.zones)")
                        .font(.body.weight(.semibold))
                        .monospacedDigit()
                }
                HStack {
                    Label("Sensors", systemImage: "sensor.tag.radiowaves.forward")
                    Spacer()
                    Text("\(dash.counts.sensors)")
                        .font(.body.weight(.semibold))
                        .monospacedDigit()
                }
            }
        }
        .insetGroupedList()
        .refreshable {
            await store.refreshAll()
        }
    }

    private func heroStatusCard(_ dash: DashboardResponse) -> some View {
        let isCritical = dash.sirenActive || dash.counts.criticalEvents > 0
        let shieldIcon = isCritical
            ? "exclamationmark.shield.fill"
            : (dash.isArmed ? "lock.shield.fill" : "shield.slash.fill")

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(.white.opacity(0.20))
                        .frame(width: 56, height: 56)
                    Image(systemName: shieldIcon)
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(.white)
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(dash.sirenActive ? "ALARM ACTIVE" : dash.mode.displayName)
                        .font(.system(.title2, design: .rounded, weight: .bold))
                        .foregroundStyle(.white)
                    if let since = dash.armedSince {
                        Text("Since \(since.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.85))
                            .monospacedDigit()
                    } else {
                        Text("All sensors standing by")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
                Spacer()
            }

            HStack(spacing: 8) {
                heroPill(
                    text: dash.mqttConnected ? "MQTT Online" : "MQTT Offline",
                    symbol: "dot.radiowaves.left.and.right"
                )
                if dash.sirenActive {
                    heroPill(text: "Siren Firing", symbol: "light.beacon.max.fill")
                }
                if dash.counts.criticalEvents > 0 {
                    heroPill(text: "\(dash.counts.criticalEvents) Critical", symbol: "exclamationmark.triangle.fill")
                } else if dash.counts.warningEvents > 0 {
                    heroPill(text: "\(dash.counts.warningEvents) Warnings", symbol: "exclamationmark.circle.fill")
                }
            }
        }
        .padding(18)
        .background {
            if isCritical {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(.criticalGradient)
            } else if dash.isArmed {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(.armedGradient)
            } else {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.slateHeroTop, Color.slateHeroBottom],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        }
        .shadow(color: (isCritical ? Color.red : Color.brand).opacity(0.18), radius: 12, y: 5)
    }

    private func heroPill(text: String, symbol: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.caption2.weight(.bold))
            Text(text)
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill(.white.opacity(0.20)))
    }

    private func armControlsView(_ dash: DashboardResponse) -> some View {
        VStack(spacing: 12) {
            if dash.isArmed || dash.sirenActive {
                Button {
                    Task { await store.disarm() }
                } label: {
                    HStack(spacing: 8) {
                        if store.isArmActionBusy {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "lock.open.fill")
                        }
                        Text(dash.sirenActive ? "Disarm & Silence Siren" : "Disarm System")
                    }
                }
                .buttonStyle(BrandButtonStyle(tint: dash.sirenActive ? .red : .orange))
                .disabled(store.isArmActionBusy)
            }

            HStack(spacing: 10) {
                armPresetButton(
                    title: "Arm Stay",
                    subtitle: "\(dash.stayPreview.sensorCount) sensors",
                    symbol: "house.fill",
                    tint: .brand
                ) {
                    Task { await store.armStay() }
                }

                armPresetButton(
                    title: "Arm Away",
                    subtitle: "\(dash.awayPreview.sensorCount) sensors",
                    symbol: "figure.walk.departure",
                    tint: .brandSky
                ) {
                    Task { await store.armAway() }
                }

                armPresetButton(
                    title: "Custom",
                    subtitle: "Pick zones",
                    symbol: "slider.horizontal.3",
                    tint: .indigo
                ) {
                    showCustomArmSheet = true
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func armPresetButton(
        title: String,
        subtitle: String,
        symbol: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity, minHeight: 82)
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(tint.opacity(0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(tint.opacity(0.25), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(store.isArmActionBusy)
    }

    private func armTrackerCard(_ cmd: ArmStatusResponse) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if cmd.isPending {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: cmd.hasErrors ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(cmd.hasErrors ? .red : .brand)
                }
                Text(cmd.isPending ? "Waiting for ESP32-C6 ACKs" : (cmd.hasErrors ? "Completed with Errors" : "Confirmed"))
                    .font(.headline)
                Spacer()
                if let confirmed = cmd.confirmedCount, let total = cmd.totalCount {
                    StatusPill(
                        text: "\(confirmed)/\(total)",
                        tint: cmd.hasErrors ? .red : .brand
                    )
                }
            }

            if let summary = cmd.summaryMessage {
                Text(summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if let remaining = cmd.remainingSeconds {
                Text("Waiting up to \(remaining / 60)m \(remaining % 60)s for sensor confirmations…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            if let targets = cmd.targets, !targets.isEmpty {
                ForEach(targets) { target in
                    HStack(spacing: 8) {
                        Image(systemName: targetSymbol(target.status))
                            .foregroundStyle(targetColor(target.status))
                            .font(.caption.weight(.bold))
                        Text(target.name)
                            .font(.caption.weight(.medium))
                        Spacer()
                        Text(target.error ?? target.status)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if !cmd.isPending {
                Button("Dismiss") {
                    Task { await store.dismissArmBanner() }
                }
                .font(.caption.weight(.semibold))
            }
        }
        .padding(.vertical, 4)
    }

    private func activeEventRow(_ event: SensorEventDTO) -> some View {
        let color: Color = event.severity == .critical ? .red : .orange
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Image(systemName: event.severity == .critical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(color)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(event.sensorName)
                            .font(.body.weight(.semibold))
                        StatusPill(text: event.eventTopic.displayName, tint: color)
                        if event.sirenFired {
                            StatusPill(text: "Siren", tint: .red, symbol: "light.beacon.max.fill")
                        }
                    }
                    Text(event.content)
                        .font(.subheadline)
                    HStack(spacing: 8) {
                        if !event.sensorLocation.isEmpty {
                            Text(event.sensorLocation)
                        }
                        Text(event.createdAt.formatted(date: .omitted, time: .standard))
                            .monospacedDigit()
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
            }
            if store.canOperate {
                Button("Acknowledge") {
                    Task { await store.acknowledgeEvent(id: event.id) }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .tint(color)
            }
        }
        .padding(.vertical, 4)
    }

    private func targetSymbol(_ status: String) -> String {
        switch status {
        case "CONFIRMED": return "checkmark.circle.fill"
        case "FAILED": return "xmark.circle.fill"
        default: return "clock.fill"
        }
    }

    private func targetColor(_ status: String) -> Color {
        switch status {
        case "CONFIRMED": return .brand
        case "FAILED": return .red
        default: return .orange
        }
    }

    private func sensorStatusColor(_ status: SensorStatus) -> Color {
        switch status {
        case .active: return .brand
        case .inactive: return .secondary
        case .triggered, .malfunctioning: return .red
        }
    }
}

private extension Color {
    static let slateHeroTop = Color(red: 51 / 255, green: 65 / 255, blue: 85 / 255)
    static let slateHeroBottom = Color(red: 30 / 255, green: 41 / 255, blue: 59 / 255)
}
