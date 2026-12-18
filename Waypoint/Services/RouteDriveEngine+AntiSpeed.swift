import Foundation

/// Anti-Speed pace logic: fixed/random speed, start speed, and arrival time.
extension RouteDriveEngine {
    func remainingRouteDistance() -> Double {
        guard stepIndex < plan.steps.count else { return 0 }
        var remaining = max(0, plan.steps[stepIndex].length - stepPos)
        var i = stepIndex + 1
        while i < plan.steps.count {
            remaining += plan.steps[i].length
            i += 1
        }
        return remaining
    }

    func antiSpeedDesiredMps() -> Double {
        if targetArrivalMinutes > 0 {
            let remaining = remainingRouteDistance()
            let secondsLeft = targetArrivalMinutes * 60 - elapsed
            if secondsLeft <= 0.5 {
                return (remaining > 1 ? 85 : 5) * Self.mphToMps
            }
            let mph = remaining / secondsLeft / Self.mphToMps
            return min(85, max(5, mph)) * Self.mphToMps
        }
        if antiRedrawIn <= 0 {
            antiRedrawIn = rng.range(8, 15)
            let base = max(5, settings.antiBaseSpeed)
            let buffer = max(0, settings.antiBuffer)
            let mph = settings.antiRandomRange ? base + rng.unit() * buffer : base
            antiSpeedMps = mph * Self.mphToMps
        }
        return antiSpeedMps
    }

    func applyAntiSpeedStatus(to status: inout RouteStatus) {
        let step = plan.steps[stepIndex]
        status.limitMph = step.limitMph
        if targetArrivalMinutes > 0 {
            let minutes = Int(targetArrivalMinutes.rounded())
            status.speedRangeText = "Arrive in \(minutes) min"
            status.limitMph = Int((speedMps / Self.mphToMps).rounded())
        } else {
            let base = Int(settings.antiBaseSpeed.rounded())
            let buffer = Int(settings.antiBuffer.rounded())
            status.speedRangeText = settings.antiRandomRange
                ? "\(base)–\(base + buffer) mph"
                : "\(base) mph fixed"
            status.limitMph = base
        }
    }

    func applyAntiSpeedETA(to status: inout RouteStatus) {
        if targetArrivalMinutes > 0 {
            status.etaSeconds = max(0, targetArrivalMinutes * 60 - elapsed)
            return
        }
        let etaSpeed = max(
            4.0,
            min(28.0, speedMps > 2 ? speedMps : desiredMps(for: plan.steps[min(stepIndex, plan.steps.count - 1)]))
        )
        status.etaSeconds = remainingRouteDistance() / etaSpeed
    }
}
