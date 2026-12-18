import SwiftUI

/// Slim live readout shown while a trip or Anti-Speed drive runs.
struct RouteStatusView: View {
    let status: RouteStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(Int(status.speedMph.rounded()))")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text("mph")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text(status.modeTitle)
                        .font(.caption.weight(.semibold))
                    Text(status.speedRangeText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "arrow.right.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(status.nextEvent)
                    .font(.footnote.weight(.medium))
                    .lineLimit(1)
                Spacer()
                Text(formatDistance(status.nextDistanceM))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                Label("\(formatDistance(status.remainingM)) left", systemImage: "flag.checkered")
                Label(etaText, systemImage: "clock")
                if status.paused {
                    Label("Paused", systemImage: "pause.fill")
                        .foregroundStyle(.orange)
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)

            if status.modeTitle == "Simulated Trip" {
                HStack(spacing: 12) {
                    Label("Reds \(status.caughtRed) of \(status.signalsCrossed)", systemImage: "trafficlight")
                    if status.caughtRed > 0 {
                        Text("avg wait \(Int((status.redWaitTotal / Double(status.caughtRed)).rounded()))s")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 0.6)
        )
    }

    private func formatDistance(_ meters: Double) -> String {
        if meters >= 1609.34 {
            return String(format: "%.1f mi", meters / 1609.34)
        }
        if meters >= 100 {
            return "\(Int((meters / 10).rounded()) * 10) m"
        }
        return "\(Int(meters.rounded())) m"
    }

    private var etaText: String {
        if status.finished { return "Done" }
        let seconds = Int(status.etaSeconds.rounded())
        if seconds >= 60 { return "\(seconds / 60)m \(seconds % 60)s" }
        return "\(seconds)s"
    }
}
