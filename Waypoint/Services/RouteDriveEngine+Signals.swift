import Foundation

/// Traffic light Markov chain with green-wave phase offsets.
extension RouteDriveEngine {
    func greenTime(_ index: Int) -> Double {
        guard index >= 0, index < data.signals.count else { return 30 }
        let record = data.signals[index]
        if let custom = timings[record.title] { return max(5, custom.tGreen) }
        return max(8, record.tGreen)
    }

    func redTime(_ index: Int) -> Double {
        guard index >= 0, index < data.signals.count else { return 28 }
        let record = data.signals[index]
        if let custom = timings[record.title] { return max(5, custom.tRed) }
        return max(8, record.tRed)
    }

    func offsetTime(_ index: Int) -> Double {
        guard index >= 0, index < data.signals.count else { return 0 }
        return data.signals[index].offset
    }

    func ensureSignal(_ index: Int) {
        if signalRuntime[index] != nil { return }
        let green = greenTime(index)
        let red = redTime(index)
        let cycle = green + red
        let phase = (elapsed + offsetTime(index)).truncatingRemainder(dividingBy: cycle)
        if phase < green {
            signalRuntime[index] = SigRuntime(isGreen: true, remaining: max(0.2, green - phase))
        } else {
            signalRuntime[index] = SigRuntime(isGreen: false, remaining: max(0.2, cycle - phase))
        }
    }

    func updateLights(dt: Double) {
        if mode == .antiSpeed { return }
        for index in Array(signalRuntime.keys) {
            guard var runtime = signalRuntime[index] else { continue }
            if runtime.remaining > 0.0001 {
                // Time-inhomogeneous two-state chain: chance to switch this tick
                // is dt / remaining time in the current phase.
                let leaveProbability = dt / runtime.remaining
                if rng.unit() < leaveProbability {
                    runtime.isGreen.toggle()
                    let base = runtime.isGreen ? greenTime(index) : redTime(index)
                    runtime.remaining = base * rng.range(0.85, 1.15)
                } else {
                    runtime.remaining -= dt
                }
            }
            var guardCount = 0
            while runtime.remaining <= 0, guardCount < 4 {
                guardCount += 1
                runtime.isGreen.toggle()
                let base = runtime.isGreen ? greenTime(index) : redTime(index)
                runtime.remaining += max(1, base * rng.range(0.85, 1.15))
            }
            signalRuntime[index] = runtime
        }
        if let pending = greenOverride.first, pending.value <= 0 {
            greenOverride.removeValue(forKey: pending.key)
        } else {
            for key in Array(greenOverride.keys) {
                greenOverride[key] = max(0, (greenOverride[key] ?? 0) - dt)
            }
        }
    }

    /// Test/diagnostic helper: chance of arriving on red at a signal.
    func redProbability(_ index: Int) -> Double {
        let g = greenTime(index), r = redTime(index)
        return r / max(1, g + r)
    }
}
