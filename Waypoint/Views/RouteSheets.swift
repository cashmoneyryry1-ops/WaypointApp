import SwiftUI

/// Sheet with Daniel Island presets, saved routes, and save-current.
struct RouteLibrarySheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var saveName = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Daniel Island presets") {
                    let presets = TrafficData.shared.presets
                    if presets.isEmpty {
                        Text("Traffic data is not loaded in this build.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(presets) { preset in
                        Button {
                            model.applyPreset(preset)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(preset.name)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(.primary)
                                Text(preset.desc)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section("Saved routes") {
                    if model.savedRoutes.isEmpty {
                        Text("No saved routes yet.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.savedRoutes) { saved in
                        HStack {
                            Button {
                                model.applySavedRoute(saved)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(saved.name)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text("\(saved.points.count) points")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button(role: .destructive) {
                                model.deleteSavedRoute(saved.id)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }

                Section("Save current route") {
                    HStack {
                        TextField("Route name", text: $saveName)
                        Button("Save") {
                            model.saveCurrentRoute(named: saveName)
                            saveName = ""
                        }
                        .disabled(saveName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.routePoints.count < 2)
                    }
                    if model.routePoints.count < 2 {
                        Text("Add two or more points on the map first.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Disconnect alerts") {
                    Button("Send test disconnect alert") {
                        model.sendTestDisconnectAlert()
                    }
                    Text("Waypoint 1.1.0 (build 16) · traffic data \(TrafficData.shared.generated.isEmpty ? "missing" : TrafficData.shared.generated)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Routes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Per-intersection green/red timing editor for signals on the planned route.
struct LightTuningSheet: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var store = LightTimingStore.shared
    @Environment(\.dismiss) private var dismiss

    private var routeSignals: [TrafficSignalRecord] {
        let data = TrafficData.shared
        guard let plan = model.plannedRoute else { return [] }
        var seen = Set<Int>()
        var out: [TrafficSignalRecord] = []
        for step in plan.steps {
            if let idx = step.signalIndex, !seen.contains(idx), idx >= 0, idx < data.signals.count {
                seen.insert(idx)
                out.append(data.signals[idx])
            }
        }
        return out
    }

    var body: some View {
        NavigationStack {
            List {
                if routeSignals.isEmpty {
                    Text("Plan a route with a traffic light first, then come back to tune it.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(routeSignals, id: \.title) { record in
                    signalRow(record)
                }
                if !store.overrides.isEmpty {
                    Section {
                        Button("Reset all saved timings", role: .destructive) {
                            store.resetAll()
                        }
                    }
                }
            }
            .navigationTitle("Light tuning")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private func signalRow(_ record: TrafficSignalRecord) -> some View {
        let timing = store.timing(for: record)
        let chance = Int((timing.tRed / max(1, timing.tGreen + timing.tRed) * 100).rounded())
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(record.title)
                    .font(.footnote.weight(.semibold))
                Spacer()
                Text("Red \(chance)% chance")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Stepper(value: Binding(
                get: { store.timing(for: record).tGreen },
                set: { store.set(title: record.title, tGreen: $0, tRed: store.timing(for: record).tRed) }
            ), in: 8...90, step: 2) {
                Text("Green \(Int(timing.tGreen.rounded())) s")
                    .font(.caption)
            }
            Stepper(value: Binding(
                get: { store.timing(for: record).tRed },
                set: { store.set(title: record.title, tGreen: store.timing(for: record).tGreen, tRed: $0) }
            ), in: 8...90, step: 2) {
                Text("Red \(Int(timing.tRed.rounded())) s")
                    .font(.caption)
            }
            if store.isCustom(record.title) {
                Button("Reset to default") {
                    store.reset(title: record.title)
                }
                .font(.caption)
            }
        }
        .padding(.vertical, 2)
    }
}
