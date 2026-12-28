import SwiftUI
import WanakaSecurityKit

struct ZonesView: View {
    @Environment(AppStore.self) private var store

    @State private var showingNewZone = false
    @State private var editingZone: ZoneDTO?
    @State private var zoneToDelete: ZoneDTO?

    var body: some View {
        Group {
            if store.zones.isEmpty && !store.isRefreshing {
                ContentUnavailableView {
                    Label("No Zones Yet", systemImage: "square.grid.2x2")
                } description: {
                    Text("Group your perimeter and interior sensors into zones for STAY and AWAY presets.")
                } actions: {
                    if store.canOperate {
                        Button("Add Zone") {
                            showingNewZone = true
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.brand)
                    }
                }
            } else {
                List {
                    ForEach(store.zones) { zone in
                        zoneRow(zone)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if store.canOperate {
                                    editingZone = zone
                                }
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                if store.canOperate {
                                    Button(role: .destructive) {
                                        zoneToDelete = zone
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                    Button {
                                        editingZone = zone
                                    } label: {
                                        Label("Edit", systemImage: "pencil")
                                    }
                                    .tint(.brandSky)
                                }
                            }
                    }
                }
                .insetGroupedList()
                .refreshable {
                    await store.refreshDashboardAndDevices()
                }
            }
        }
        .navigationTitle("Zones")
        .toolbar {
            if store.canOperate {
                ToolbarItem(placement: .trailingAction) {
                    Button {
                        showingNewZone = true
                    } label: {
                        Label("Add Zone", systemImage: "plus")
                    }
                    .accessibilityIdentifier("zones.add")
                }
            }
        }
        .sheet(isPresented: $showingNewZone) {
            ZoneEditorSheet(editing: nil)
        }
        .sheet(item: $editingZone) { zone in
            ZoneEditorSheet(editing: zone)
        }
        .confirmationDialog(
            "Delete Zone?",
            isPresented: Binding(
                get: { zoneToDelete != nil },
                set: { if !$0 { zoneToDelete = nil } }
            ),
            presenting: zoneToDelete
        ) { zone in
            Button("Delete \"\(zone.name)\"", role: .destructive) {
                Task { await store.deleteZone(id: zone.id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { zone in
            Text("Sensors assigned to \"\(zone.name)\" will remain registered and become unassigned.")
        }
    }

    private func zoneRow(_ zone: ZoneDTO) -> some View {
        let linkedSensors = store.sensors.filter { zone.sensorIds.contains($0.id) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill((zone.state == .enabled ? Color.brand : Color.secondary).opacity(0.14))
                        .frame(width: 42, height: 42)
                    Image(systemName: "square.grid.2x2.fill")
                        .foregroundStyle(zone.state == .enabled ? Color.brand : Color.secondary)
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(zone.name)
                        .font(.body.weight(.semibold))
                    Text("\(linkedSensors.count) sensor\(linkedSensors.count == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Spacer()

                StatusPill(
                    text: zone.state.displayName,
                    tint: zone.state == .enabled ? .brand : .secondary
                )
            }

            HStack(spacing: 8) {
                if zone.armStay {
                    StatusPill(text: "STAY", tint: .brand, symbol: "house.fill")
                }
                if zone.armAway {
                    StatusPill(text: "AWAY", tint: .brandSky, symbol: "figure.walk.departure")
                }
                if !zone.armStay && !zone.armAway {
                    Text("Not included in STAY/AWAY presets")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if !linkedSensors.isEmpty {
                Text(linkedSensors.map(\.displayName).joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
