import SwiftUI
import WanakaSecurityKit

struct SensorsView: View {
    @Environment(AppStore.self) private var store

    @State private var selectedTypeFilter: SensorType? = nil
    @State private var showingNewSensor = false
    @State private var editingSensor: SensorDTO?
    @State private var sensorToDelete: SensorDTO?
    @State private var isStartingDiscovery = false
    @State private var copiedRequestId = false

    private var filteredSensors: [SensorDTO] {
        guard let filter = selectedTypeFilter else { return store.sensors }
        return store.sensors.filter { $0.type == filter }
    }

    var body: some View {
        List {
            // Auto Configuration (3-hour MQTT discovery) Section
            if store.canOperate || (store.dashboard?.discovery.active == true) {
                Section("ESP32-C6 Auto Configuration") {
                    discoveryCard
                }
            }

            // Sensor Type Filter Chips
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterChip(label: "All (\(store.sensors.count))", selected: selectedTypeFilter == nil) {
                            selectedTypeFilter = nil
                        }
                        ForEach(SensorType.allCases) { type in
                            let count = store.sensors.filter { $0.type == type }.count
                            filterChip(
                                label: "\(type.displayName) (\(count))",
                                symbol: type.sfSymbol,
                                selected: selectedTypeFilter == type
                            ) {
                                selectedTypeFilter = type
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
            .listRowBackground(Color.clear)

            // Sensor Rows
            if filteredSensors.isEmpty {
                Section {
                    ContentUnavailableView {
                        Label("No Sensors", systemImage: "sensor.tag.radiowaves.forward")
                    } description: {
                        Text("Tap Auto Configuration to discover ESP32-C6 / Zigbee sensors over MQTT, or add one manually.")
                    } actions: {
                        if store.canOperate {
                            Button("Add Sensor") {
                                showingNewSensor = true
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.brand)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 24)
                }
                .listRowBackground(Color.clear)
            } else {
                Section("Registered Sensors (\(filteredSensors.count))") {
                    ForEach(filteredSensors) { sensor in
                        sensorRow(sensor)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if store.canOperate {
                                    editingSensor = sensor
                                }
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                if store.canOperate {
                                    Button(role: .destructive) {
                                        sensorToDelete = sensor
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                    Button {
                                        editingSensor = sensor
                                    } label: {
                                        Label("Edit", systemImage: "pencil")
                                    }
                                    .tint(.brandSky)
                                }
                            }
                    }
                }
            }
        }
        .insetGroupedList()
        .refreshable {
            await store.refreshDashboardAndDevices()
        }
        .navigationTitle("Sensors")
        .toolbar {
            if store.canOperate {
                ToolbarItem(placement: .trailingAction) {
                    Button {
                        showingNewSensor = true
                    } label: {
                        Label("Add Sensor", systemImage: "plus")
                    }
                    .accessibilityIdentifier("sensors.add")
                }
            }
        }
        .sheet(isPresented: $showingNewSensor) {
            SensorEditorSheet(editing: nil)
        }
        .sheet(item: $editingSensor) { sensor in
            SensorEditorSheet(editing: sensor)
        }
        .confirmationDialog(
            "Delete Sensor?",
            isPresented: Binding(
                get: { sensorToDelete != nil },
                set: { if !$0 { sensorToDelete = nil } }
            ),
            presenting: sensorToDelete
        ) { sensor in
            Button("Delete \"\(sensor.displayName)\"", role: .destructive) {
                Task { await store.deleteSensor(id: sensor.id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { sensor in
            Text("This removes \(sensor.displayName) and its zone links from the hub.")
        }
    }

    @ViewBuilder
    private var discoveryCard: some View {
        let disc = store.dashboard?.discovery
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.brandSky.opacity(0.14))
                        .frame(width: 42, height: 42)
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(Color.brandSky)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(disc?.active == true ? "Discovery Window Open (3h)" : "Auto Configuration")
                        .font(.subheadline.weight(.semibold))
                    if let expires = disc?.expiresAt, disc?.active == true {
                        Text("Active until \(expires.formatted(date: .omitted, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    } else {
                        Text("Broadcast MQTT discover so ESP32-C6 & Zigbee sensors self-register.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }

            if let reqId = disc?.requestId, disc?.active == true {
                HStack {
                    Text("ID: \(reqId.uuidString.lowercased())")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button {
                        PlatformClipboard.copy(reqId.uuidString.lowercased())
                        copiedRequestId = true
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            copiedRequestId = false
                        }
                    } label: {
                        Label(copiedRequestId ? "Copied" : "Copy", systemImage: copiedRequestId ? "checkmark" : "doc.on.doc")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            if store.canOperate {
                Button {
                    isStartingDiscovery = true
                    Task {
                        defer { isStartingDiscovery = false }
                        await store.startAutoConfigure()
                    }
                } label: {
                    HStack(spacing: 8) {
                        if isStartingDiscovery {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                        }
                        Text(disc?.active == true ? "Re-Broadcast Discovery" : "Start Auto Configuration")
                    }
                }
                .buttonStyle(BrandButtonStyle(tint: .brandSky))
                .disabled(isStartingDiscovery)
            }
        }
        .padding(.vertical, 4)
    }

    private func filterChip(label: String, symbol: String? = nil, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.caption2.weight(.semibold))
                }
                Text(label)
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
            }
            .foregroundStyle(selected ? .white : .primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                Capsule().fill(selected ? Color.brand : Color.secondarySystemBackground)
            )
            .overlay(
                Capsule().strokeBorder(selected ? Color.clear : Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func sensorRow(_ sensor: SensorDTO) -> some View {
        let tint = statusColor(sensor.status)
        let zoneNames = store.zones.filter { sensor.zoneIds.contains($0.id) }.map(\.name)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(tint.opacity(0.14))
                        .frame(width: 42, height: 42)
                    Image(systemName: sensor.type.sfSymbol)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(tint)
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(sensor.displayName)
                        .font(.body.weight(.semibold))
                    Text("\(sensor.type.displayName) · \(sensor.location)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                StatusPill(text: sensor.status.displayName, tint: tint)
            }

            HStack(spacing: 6) {
                if sensor.armStay {
                    StatusPill(text: "STAY", tint: .brand)
                }
                if sensor.armAway {
                    StatusPill(text: "AWAY", tint: .brandSky)
                }
                if !zoneNames.isEmpty {
                    Text(zoneNames.joined(separator: ", "))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text(sensor.sensorId.uuidString.prefix(8).lowercased())
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func statusColor(_ status: SensorStatus) -> Color {
        switch status {
        case .active: return .brand
        case .inactive: return .secondary
        case .triggered, .malfunctioning: return .red
        }
    }
}
