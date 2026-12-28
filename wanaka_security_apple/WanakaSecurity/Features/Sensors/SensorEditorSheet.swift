import SwiftUI
import WanakaSecurityKit

struct SensorEditorSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let editing: SensorDTO?

    @State private var name: String = ""
    @State private var location: String = ""
    @State private var hardwareUUIDText: String = ""
    @State private var sensorType: SensorType = .door
    @State private var sensorStatus: SensorStatus = .active
    @State private var armStay: Bool = true
    @State private var armAway: Bool = true
    @State private var selectedZones: Set<UUID> = []
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var saved = false

    private let typeColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let editing {
                        SheetIdentityCard(
                            symbol: editing.type.sfSymbol,
                            tint: .brand,
                            title: editing.displayName,
                            subtitle: "HW ID: \(editing.sensorId.uuidString.lowercased())"
                        ) {
                            StatusPill(text: editing.status.displayName, tint: .brand)
                        }
                    } else {
                        SheetIntroHeader(
                            symbol: "sensor.tag.radiowaves.forward.fill",
                            tint: .brand,
                            description: "Register an ESP32-C6 or Zigbee sensor manually. Leave Hardware UUID blank to generate one automatically."
                        )
                    }

                    if let errorMessage {
                        InlineAlertBanner(tone: .error, message: errorMessage) {
                            self.errorMessage = nil
                        }
                    }

                    // Visual Tappable Sensor Type Grid (Wanaka Design System)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Sensor Type")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        LazyVGrid(columns: typeColumns, spacing: 10) {
                            ForEach(SensorType.allCases) { kind in
                                let selected = sensorType == kind
                                Button {
                                    sensorType = kind
                                    if editing == nil {
                                        armStay = kind.defaultArmStay
                                    }
                                } label: {
                                    VStack(spacing: 6) {
                                        Image(systemName: kind.sfSymbol)
                                            .font(.system(size: 20, weight: .semibold))
                                            .foregroundStyle(selected ? Color.brand : Color.secondary)
                                        Text(kind.displayName)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(selected ? Color.brand : Color.primary)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 68)
                                    .background(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(selected ? Color.brand.opacity(0.12) : Color.secondarySystemBackground)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(selected ? Color.brand : Color.primary.opacity(0.06), lineWidth: selected ? 1.5 : 1)
                                    )
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                                .accessibilityIdentifier("sensorType.\(kind.rawValue)")
                            }
                        }
                    }

                    SheetSectionCard {
                        SheetField(label: "Name", trailing: "Optional") {
                            TextField("e.g. Front Door Contact", text: $name)
                                .textFieldStyle(.plain)
                        }

                        SheetField(label: "Location") {
                            TextField("e.g. Front Entrance", text: $location)
                                .textFieldStyle(.plain)
                        }

                        if editing == nil {
                            SheetField(label: "Physical Hardware UUID", trailing: "Optional") {
                                TextField("Auto-generated if empty", text: $hardwareUUIDText)
                                    .textFieldStyle(.plain)
                                    .noAutocapitalization()
                            }
                        }

                        SheetField(label: "Status") {
                            Picker("Status", selection: $sensorStatus) {
                                ForEach(SensorStatus.allCases) { st in
                                    Text(st.displayName).tag(st)
                                }
                            }
                            .pickerStyle(.menu)
                        }
                    }

                    VStack(spacing: 10) {
                        SheetToggleCard(
                            title: "Arm in STAY Mode",
                            subtitle: "Perimeter doors, windows, smoke & sirens typically arm in STAY.",
                            isOn: $armStay
                        )
                        SheetToggleCard(
                            title: "Arm in AWAY Mode",
                            subtitle: "Monitor this sensor when nobody is home.",
                            isOn: $armAway
                        )
                    }

                    if editing == nil && !store.zones.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Assign to Zones (Optional)")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.secondary)
                            ForEach(store.zones) { zone in
                                let selected = selectedZones.contains(zone.id)
                                Button {
                                    if selected {
                                        selectedZones.remove(zone.id)
                                    } else {
                                        selectedZones.insert(zone.id)
                                    }
                                } label: {
                                    HStack {
                                        Image(systemName: "square.grid.2x2")
                                            .foregroundStyle(selected ? Color.brand : Color.secondary)
                                        Text(zone.name)
                                            .foregroundStyle(.primary)
                                        Spacer()
                                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(selected ? Color.brand : Color.secondary.opacity(0.45))
                                    }
                                    .padding(12)
                                    .background(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(selected ? Color.brand.opacity(0.10) : Color.secondarySystemBackground)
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
            .navigationTitle(editing == nil ? "New Sensor" : "Edit Sensor")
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
                    title: editing == nil ? "Register Sensor" : "Save Changes",
                    isSaving: isSaving,
                    isDisabled: location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    accessibilityId: "editor.save",
                    action: save
                )
            }
            .interactiveDismissDisabled(isSaving)
            .sensoryFeedback(.success, trigger: saved)
            .macOSSheetFrame()
            .onAppear {
                if let editing {
                    name = editing.name ?? ""
                    location = editing.location
                    sensorType = editing.type
                    sensorStatus = editing.status
                    armStay = editing.armStay
                    armAway = editing.armAway
                }
            }
        }
    }

    private func save() {
        let trimmedLoc = location.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedLoc.isEmpty else {
            errorMessage = "Sensor location is required."
            return
        }

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var parsedHwUUID: UUID? = nil
        if editing == nil {
            let trimmedHW = hardwareUUIDText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedHW.isEmpty {
                guard let u = UUID(uuidString: trimmedHW) else {
                    errorMessage = "Hardware UUID must be a valid RFC 4122 UUID."
                    return
                }
                parsedHwUUID = u
            }
        }

        isSaving = true
        errorMessage = nil
        let finalName = trimmedName.isEmpty ? nil : trimmedName
        let kind = sensorType
        let st = sensorStatus
        let stay = armStay
        let away = armAway
        let zIds = Array(selectedZones)

        Task {
            defer { isSaving = false }
            do {
                if let editing {
                    try await store.updateSensor(
                        id: editing.id,
                        UpdateSensorRequest(
                            name: trimmedName,
                            location: trimmedLoc,
                            type: kind,
                            status: st,
                            armStay: stay,
                            armAway: away
                        )
                    )
                } else {
                    try await store.createSensor(
                        CreateSensorRequest(
                            sensorId: parsedHwUUID,
                            name: finalName,
                            type: kind,
                            location: trimmedLoc,
                            status: st,
                            armStay: stay,
                            armAway: away,
                            zoneIds: zIds
                        )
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
