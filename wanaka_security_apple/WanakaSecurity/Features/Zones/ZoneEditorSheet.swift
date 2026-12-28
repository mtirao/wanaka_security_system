import SwiftUI
import WanakaSecurityKit

struct ZoneEditorSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let editing: ZoneDTO?

    @State private var name: String = ""
    @State private var isEnabled: Bool = true
    @State private var armStay: Bool = false
    @State private var armAway: Bool = true
    @State private var assignedSensorIds: Set<UUID> = []
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var saved = false

    private var nameError: String? {
        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && errorMessage != nil
            ? "Zone name is required"
            : nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let editing {
                        SheetIdentityCard(
                            symbol: "square.grid.2x2.fill",
                            tint: .brand,
                            title: editing.name,
                            subtitle: "\(editing.sensorIds.count) assigned sensor(s)"
                        ) {
                            StatusPill(
                                text: editing.state.displayName,
                                tint: editing.state == .enabled ? .brand : .secondary
                            )
                        }
                    } else {
                        SheetIntroHeader(
                            symbol: "square.grid.2x2.fill",
                            tint: .brand,
                            description: "Create a physical area (e.g. Perimeter, Ground Floor, Garage) and choose whether it arms in STAY and AWAY presets."
                        )
                    }

                    if let errorMessage {
                        InlineAlertBanner(tone: .error, message: errorMessage) {
                            self.errorMessage = nil
                        }
                    }

                    SheetField(label: "Zone Name", error: nameError) {
                        TextField("e.g. Perimeter", text: $name)
                            .textFieldStyle(.plain)
                            .accessibilityIdentifier("zoneEditor.name")
                    }

                    VStack(spacing: 10) {
                        SheetToggleCard(
                            title: "Zone Enabled",
                            subtitle: "Disabled zones are excluded from STAY and AWAY arming.",
                            isOn: $isEnabled
                        )
                        SheetToggleCard(
                            title: "Include in Arm STAY",
                            subtitle: "Arm this zone when people are home (e.g. doors & windows).",
                            isOn: $armStay
                        )
                        SheetToggleCard(
                            title: "Include in Arm AWAY",
                            subtitle: "Arm this zone when everyone leaves the property.",
                            isOn: $armAway
                        )
                    }

                    if editing != nil && !store.sensors.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Assigned Sensors")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.secondary)
                            ForEach(store.sensors) { sensor in
                                let selected = assignedSensorIds.contains(sensor.id)
                                Button {
                                    if selected {
                                        assignedSensorIds.remove(sensor.id)
                                    } else {
                                        assignedSensorIds.insert(sensor.id)
                                    }
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: sensor.type.sfSymbol)
                                            .foregroundStyle(selected ? Color.brand : Color.secondary)
                                            .frame(width: 24)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(sensor.displayName)
                                                .font(.body.weight(.medium))
                                                .foregroundStyle(.primary)
                                            Text("\(sensor.type.displayName) · \(sensor.location)")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                            .font(.title3)
                                            .foregroundStyle(selected ? Color.brand : Color.secondary.opacity(0.45))
                                    }
                                    .padding(12)
                                    .background(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(selected ? Color.brand.opacity(0.10) : Color.secondarySystemBackground)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(selected ? Color.brand.opacity(0.55) : Color.primary.opacity(0.06), lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(editing == nil ? "New Zone" : "Edit Zone")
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
                        Button(editing == nil ? "Add" : "Save") { save() }
                            .fontWeight(.semibold)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                SheetBottomActionBar(
                    title: editing == nil ? "Create Zone" : "Save Changes",
                    isSaving: isSaving,
                    isDisabled: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    accessibilityId: "editor.save",
                    action: save
                )
            }
            .interactiveDismissDisabled(isSaving)
            .sensoryFeedback(.success, trigger: saved)
            .macOSSheetFrame()
            .onAppear {
                if let editing {
                    name = editing.name
                    isEnabled = editing.state == .enabled
                    armStay = editing.armStay
                    armAway = editing.armAway
                    assignedSensorIds = Set(editing.sensorIds)
                }
            }
        }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Please enter a zone name."
            return
        }
        isSaving = true
        errorMessage = nil
        let targetState: ZoneState = isEnabled ? .enabled : .disabled
        let stay = armStay
        let away = armAway
        let desiredSensors = assignedSensorIds

        Task {
            defer { isSaving = false }
            do {
                if let editing {
                    try await store.updateZone(
                        id: editing.id,
                        UpdateZoneRequest(name: trimmed, state: targetState, armStay: stay, armAway: away)
                    )
                    try await store.setZoneSensors(zone: editing, desiredSensorIds: desiredSensors)
                } else {
                    try await store.createZone(
                        CreateZoneRequest(name: trimmed, state: targetState, armStay: stay, armAway: away)
                    )
                }
                saved = true
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
