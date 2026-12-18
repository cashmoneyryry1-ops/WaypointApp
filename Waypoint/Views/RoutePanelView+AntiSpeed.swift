import SwiftUI

/// Anti-Speed settings and live arrival-time control.
extension RoutePanelView {
    var usesMyLocationStart: Bool {
        model.routeTab == .antiSpeed && model.driveSettings.antiStartFromLocation
    }

    var antiSpeedOptions: some View {
        DisclosureGroup(isExpanded: $showOptions) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Start from my current location", isOn: $model.driveSettings.antiStartFromLocation)
                    .font(.caption)
                Stepper(value: $model.driveSettings.antiStartSpeed, in: 5...85, step: 5) {
                    Text("Start speed: \(Int(model.driveSettings.antiStartSpeed)) mph")
                        .font(.caption)
                }
                Stepper(value: $model.driveSettings.antiBaseSpeed, in: 5...85, step: 5) {
                    Text("Base speed: \(Int(model.driveSettings.antiBaseSpeed)) mph")
                        .font(.caption)
                }
                Stepper(value: $model.driveSettings.antiBuffer, in: 0...15, step: 1) {
                    Text("Buffer: +\(Int(model.driveSettings.antiBuffer)) mph")
                        .font(.caption)
                }
                Toggle("Random inside the range", isOn: $model.driveSettings.antiRandomRange)
                    .font(.caption)
                Toggle("Set arrival time", isOn: Binding(
                    get: { model.driveSettings.antiArrivalMinutes > 0 },
                    set: { model.driveSettings.antiArrivalMinutes = $0 ? 30 : 0 }
                ))
                .font(.caption)
                if model.driveSettings.antiArrivalMinutes > 0 {
                    Stepper(value: $model.driveSettings.antiArrivalMinutes, in: 1...180, step: 1) {
                        Text("Arrive in: \(Int(model.driveSettings.antiArrivalMinutes)) min")
                            .font(.caption)
                    }
                }
                Picker("Duration", selection: $model.driveSettings.antiDurationMinutes) {
                    Text("Route length").tag(0.0)
                    Text("10 min").tag(10.0)
                    Text("20 min").tag(20.0)
                    Text("30 min").tag(30.0)
                    Text("45 min").tag(45.0)
                    Text("60 min").tag(60.0)
                }
                .font(.caption)
                Toggle("Loop route (back and forth)", isOn: $model.driveSettings.loopRoute)
                    .font(.caption)
                Toggle("GPS realism (lane + drift)", isOn: $model.driveSettings.gpsRealism)
                    .font(.caption)
            }
            .padding(.top, 4)
        } label: {
            Text("Speed: \(antiSpeedSummary)")
                .font(.caption.weight(.semibold))
        }
    }

    var antiSpeedSummary: String {
        let minutes = Int(model.driveSettings.antiArrivalMinutes)
        if minutes > 0 { return "arrive in \(minutes) min" }
        let base = Int(model.driveSettings.antiBaseSpeed)
        let buffer = Int(model.driveSettings.antiBuffer)
        let speed = model.driveSettings.antiRandomRange ? "\(base)–\(base + buffer) mph" : "\(base) mph"
        let duration = Int(model.driveSettings.antiDurationMinutes)
        return duration > 0 ? "\(speed) · \(duration) min" : "\(speed) · full route"
    }

    var antiSpeedArrivalRow: some View {
        Stepper(value: $model.driveSettings.antiArrivalMinutes, in: 1...180, step: 1) {
            Text("Arrive in: \(Int(model.driveSettings.antiArrivalMinutes)) min from start")
                .font(.caption)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
