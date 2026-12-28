import SwiftUI
import WanakaSecurityKit

struct ActivityLogView: View {
    @Environment(AppStore.self) private var store

    enum Tab: String, CaseIterable, Identifiable {
        case notices = "Sensor Notices"
        case messages = "System Log"
        var id: String { rawValue }
    }

    @State private var selectedTab: Tab = .notices
    @State private var messageFilter: MessageType? = nil

    var body: some View {
        List {
            Section {
                Picker("View", selection: $selectedTab) {
                    ForEach(Tab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
            }
            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
            .listRowBackground(Color.clear)

            if selectedTab == .notices {
                noticesContent
            } else {
                messagesContent
            }
        }
        .insetGroupedList()
        .navigationTitle("Activity")
        .toolbar {
            if selectedTab == .notices && store.canOperate && (store.dashboard?.activeEvents.isEmpty == false) {
                ToolbarItem(placement: .trailingAction) {
                    Button("Clear All") {
                        Task { await store.clearAllEvents() }
                    }
                }
            }
        }
        .refreshable {
            await store.refreshActivityLog(messageType: messageFilter)
        }
        .task {
            await store.refreshActivityLog(messageType: messageFilter)
        }
        .onChange(of: messageFilter) { _, newFilter in
            Task { await store.refreshActivityLog(messageType: newFilter) }
        }
    }

    @ViewBuilder
    private var noticesContent: some View {
        if store.sensorEvents.isEmpty {
            Section {
                ContentUnavailableView(
                    "No Sensor Notices",
                    systemImage: "checkmark.shield",
                    description: Text("Alerts, warnings, and sensor faults will appear here in real time.")
                )
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 24)
            }
            .listRowBackground(Color.clear)
        } else {
            Section("Recent Sensor Events (\(store.sensorEvents.count))") {
                ForEach(store.sensorEvents) { ev in
                    let tint: Color = ev.severity == .critical ? .red : .orange
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(ev.sensorName)
                                .font(.body.weight(.semibold))
                            StatusPill(text: ev.eventTopic.displayName, tint: tint)
                            if ev.sirenFired {
                                StatusPill(text: "Siren", tint: .red, symbol: "light.beacon.max.fill")
                            }
                            Spacer()
                            if ev.acknowledged {
                                Text("Ack")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(ev.content)
                            .font(.subheadline)
                            .foregroundStyle(ev.acknowledged ? .secondary : .primary)
                        HStack {
                            if !ev.sensorLocation.isEmpty {
                                Text(ev.sensorLocation)
                            }
                            Spacer()
                            Text(ev.createdAt.formatted(date: .abbreviated, time: .shortened))
                                .monospacedDigit()
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)

                        if !ev.acknowledged && store.canOperate {
                            Button("Acknowledge") {
                                Task { await store.acknowledgeEvent(id: ev.id) }
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.bordered)
                            .tint(tint)
                        }
                    }
                    .padding(.vertical, 4)
                    .opacity(ev.acknowledged ? 0.72 : 1.0)
                }
            }
        }
    }

    @ViewBuilder
    private var messagesContent: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    filterChip("All", selected: messageFilter == nil) { messageFilter = nil }
                    ForEach(MessageType.allCases) { type in
                        filterChip(type.displayName, selected: messageFilter == type) {
                            messageFilter = type
                        }
                    }
                }
            }
        }
        .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
        .listRowBackground(Color.clear)

        if store.auditMessages.isEmpty {
            Section {
                ContentUnavailableView(
                    "No Audit Messages",
                    systemImage: "doc.text",
                    description: Text("System arm/disarm and MQTT audit messages appear here.")
                )
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 24)
            }
            .listRowBackground(Color.clear)
        } else {
            Section("Audit Log (\(store.auditMessages.count))") {
                ForEach(store.auditMessages) { msg in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            StatusPill(text: msg.messageType.displayName, tint: messageColor(msg.messageType))
                            Spacer()
                            Text(msg.resolvedDate.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Text(msg.messageContent)
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    private func filterChip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(selected ? .white : .primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(selected ? Color.brand : Color.secondarySystemBackground))
        }
        .buttonStyle(.plain)
    }

    private func messageColor(_ type: MessageType) -> Color {
        switch type {
        case .alert, .error: return .red
        case .warn: return .orange
        case .info: return .brandSky
        }
    }
}
