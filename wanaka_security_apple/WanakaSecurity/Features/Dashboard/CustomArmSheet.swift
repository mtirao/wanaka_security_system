import SwiftUI
import WanakaSecurityKit

struct CustomArmSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var selectedZones: Set<UUID> = []
    @State private var selectedSensors: Set<UUID> = []
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var saved = false

    private var canSubmit: Bool {
        !selectedZones.isEmpty || !selectedSensors.isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    SheetIntroHeader(
                        symbol: "slider.horizontal.3",
                        tint: .indigo,
                        description: "Select specific zones and/or individual sensors to arm in CUSTOM mode. Active sensors linked to selected zones are included automatically."
                    )

                    if let errorMessage {
                        InlineAlertBanner(tone: .error, message: errorMessage) {
                            self.errorMessage = nil
                        }
                    }

                    // Zones Picker
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Zones")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        if store.zones.isEmpty {
                            Text("No zones configured yet.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(store.zones) { zone in
                                selectionCard(
                                    title: zone.name,
                                    subtitle: "\(zone.sensorIds.count) linked sensor(s) · \(zone.state.displayName)",
                                    symbol: "square.grid.2x2",
                                    selected: selectedZones.contains(zone.id)
                                ) {
                                    if selectedZones.contains(zone.id) {
                                        selectedZones.remove(zone.id)
                                    } else {
                                        selectedZones.insert(zone.id)
                                    }
                                }
                            }
                        }
                    }

                    // Individual Sensors Picker
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Sensors")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        let eligible = store.sensors.filter { $0.status != .inactive }
                        if eligible.isEmpty {
                            Text("No active sensors available.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(eligible) { sensor in
                                selectionCard(
                                    title: sensor.displayName,
                                    subtitle: "\(sensor.type.displayName) · \(sensor.location)",
                                    symbol: sensor.type.sfSymbol,
                                    selected: selectedSensors.contains(sensor.id)
                                ) {
                                    if selectedSensors.contains(sensor.id) {
                                        selectedSensors.remove(sensor.id)
                                    } else {
                                        selectedSensors.insert(sensor.id)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Custom Arm")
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
                        Button("Arm") { submit() }
                            .fontWeight(.semibold)
                            .disabled(!canSubmit)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                SheetBottomActionBar(
                    title: "Arm Custom Selection",
                    savingTitle: "Sending MQTT Command…",
                    isSaving: isSaving,
                    isDisabled: !canSubmit,
                    action: submit
                )
            }
            .interactiveDismissDisabled(isSaving)
            .sensoryFeedback(.success, trigger: saved)
            .macOSSheetFrame()
        }
    }

    private func selectionCard(
        title: String,
        subtitle: String,
        symbol: String,
        selected: Bool,
        onTap: @escaping () -> Void
    ) -> some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(selected ? Color.brand : Color.secondary)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? Color.brand : Color.secondary.opacity(0.45))
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected ? Color.brand.opacity(0.10) : Color.secondarySystemBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(selected ? Color.brand.opacity(0.6) : Color.primary.opacity(0.06), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func submit() {
        isSaving = true
        errorMessage = nil
        let z = Array(selectedZones)
        let s = Array(selectedSensors)
        Task {
            defer { isSaving = false }
            do {
                try await store.armCustom(zoneIds: z, sensorIds: s)
                saved = true
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
