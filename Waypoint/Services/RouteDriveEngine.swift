import CoreLocation
import Foundation

/// Pure driving model: speed curves, braking to stop lines, stop-sign holds,
/// traffic lights (two-state Markov chain with uniform red wait), GPS realism.
/// The app calls tick(dt: 0.2) five times a second and sends the point to the
/// phone once a second.
final class RouteDriveEngine {
    let plan: RoutePlan
    let mode: DriveModeKind
    let profile: DriverProfile
    let settings: DriveSettings
    let data: TrafficData

    private(set) var stepIndex = 0
    private(set) var stepPos = 0.0
    private(set) var speedMps = 0.0
    private(set) var elapsed = 0.0
    private(set) var finished = false
    private(set) var caughtRed = 0
    private(set) var signalsCrossed = 0
    private(set) var redWaitTotal = 0.0
    private(set) var lastCoordinate: SelectedCoordinate

    private var servedStops = Set<Int>()
    private enum HoldKind { case none, stopSign, redLight }
    private var holdKind: HoldKind = .none
    private var holdRemaining = 0.0
    private var redHoldSignal: Int?
    var greenOverride: [Int: Double] = [:]

    struct SigRuntime {
        var isGreen: Bool
        var remaining: Double
    }
    var signalRuntime: [Int: SigRuntime] = [:]
    var timings: [String: LightTimingOverride] = [:]

    private var overForStep = -1
    private var overForValue = 0.0
    private var antiRedrawIn = 0.0
    private var antiSpeedMps = 0.0

    private var jitterEast = 0.0
    private var jitterNorth = 0.0
    private var jitterTimer = 0.0
    var rng: SplitMix64

    static let mphToMps = 0.44704

    init(
        plan: RoutePlan,
        mode: DriveModeKind,
        settings: DriveSettings,
        timings: [String: LightTimingOverride],
        data: TrafficData,
        seed: UInt64 = UInt64(Date().timeIntervalSince1970 * 1000) ^ 0xA5A5
    ) {
        self.plan = plan
        self.mode = mode
        self.settings = settings
        self.profile = settings.profile
        self.timings = timings
        self.data = data
        self.rng = SplitMix64(seed: seed)
        let first = plan.steps.first
        lastCoordinate = SelectedCoordinate(latitude: first?.startLat ?? 0, longitude: first?.startLon ?? 0)
    }

    // MARK: - Public loop

    func tick(dt: Double) -> SelectedCoordinate {
        guard !finished else { return lastCoordinate }
        elapsed += dt
        updateLights(dt: dt)

        if holdKind != .none {
            holdRemaining -= dt
            speedMps = 0
            if holdRemaining <= 0 {
                releaseHold()
            }
            return publish()
        }
        guard stepIndex < plan.steps.count else {
            finish()
            return lastCoordinate
        }

        let step = plan.steps[stepIndex]
        let dEnd = max(0, step.length - stepPos)
        let desired = desiredMps(for: step)
        let aBrake = max(1.2, profile.brake)
        var target = desired

        if stepIndex == plan.steps.count - 1 {
            target = min(target, sqrt(max(0, 2 * aBrake * max(0, dEnd - 0.25))))
        }
        if stepIndex + 1 < plan.steps.count {
            let next = plan.steps[stepIndex + 1]
            if next.turnDegrees > 20 {
                let corner = cornerMps(turn: next.turnDegrees)
                let d = dEnd + 5
                target = min(target, sqrt(corner * corner + 2 * aBrake * max(0, d)))
            }
        }
        if mode == .trip {
            let stop = requiredStop(step: step, index: stepIndex, dEnd: dEnd, aBrake: aBrake)
            if stop.any {
                target = min(target, sqrt(max(0, 2 * aBrake * max(0, dEnd))))
            }
        }

        if speedMps < target {
            speedMps = min(target, speedMps + profile.accel * dt)
        } else {
            speedMps = max(target, speedMps - profile.brake * dt)
        }
        speedMps = max(0, speedMps)

        // Advance along the route, crossing short graph edges inside one tick.
        var budget = speedMps * dt
        var hops = 0
        while budget > 0.0001, !finished, holdKind == .none, hops < 16, stepIndex < plan.steps.count {
            hops += 1
            let current = plan.steps[stepIndex]
            let remain = max(0, current.length - stepPos)
            let stop = mode == .trip
                ? requiredStop(step: current, index: stepIndex, dEnd: remain, aBrake: aBrake)
                : (any: false, red: false, signal: nil)
            let isLast = stepIndex == plan.steps.count - 1
            if stop.any {
                if budget >= remain - 0.05 || isLast {
                    stepPos = current.length
                    budget = 0
                    speedMps = 0
                    beginHold(red: stop.red, signal: stop.signal)
                    break
                }
                stepPos += budget
                budget = 0
                break
            }
            if budget >= remain {
                budget -= remain
                completeStep()
                continue
            }
            stepPos += budget
            budget = 0
        }
        if mode == .antiSpeed, stepIndex >= plan.steps.count { finish() }
        return publish()
    }

    // MARK: - Speeds

    private func desiredMps(for step: RouteStep) -> Double {
        if mode == .antiSpeed {
            if antiRedrawIn <= 0 {
                antiRedrawIn = rng.range(8, 15)
                let base = max(5, settings.antiBaseSpeed)
                let buffer = max(0, settings.antiBuffer)
                let mph = settings.antiRandomRange ? base + rng.unit() * buffer : base
                antiSpeedMps = mph * Self.mphToMps
            }
            return antiSpeedMps
        }
        if overForStep != stepIndex {
            overForStep = stepIndex
            let maxOver = max(0, min(profile.overMax, settings.overLimitMax))
            let minOver = min(profile.overMin, maxOver)
            overForValue = minOver + rng.unit() * max(0, maxOver - minOver)
        }
        let limit = Double(step.limitMph)
        if settings.schoolZonesActive, step.isSchoolZone || step.hasHump || step.isRoundabout {
            let cap = step.isRoundabout ? 18.0 : 15.0
            return min(limit, cap) * Self.mphToMps
        }
        return (limit + overForValue) * Self.mphToMps
    }

    private func cornerMps(turn: Double) -> Double {
        let mph: Double = turn > 75 ? 11 : (turn > 40 ? 16 : 22)
        return mph * Self.mphToMps
    }

    // MARK: - Stops and lights

    private func requiredStop(step: RouteStep, index: Int, dEnd: Double, aBrake: Double) -> (any: Bool, red: Bool, signal: Int?) {
        if let _ = step.stopLabel, !servedStops.contains(index) {
            return (true, false, nil)
        }
        if let sig = step.signalIndex {
            ensureSignal(sig)
            let green = signalRuntime[sig]?.isGreen ?? true
            if !green {
                let v = max(speedMps, 0.1)
                let stopDistance = v * v / (2 * aBrake * 0.9)
                if dEnd > stopDistance - 1.0 {
                    return (true, true, sig)
                }
                return (false, false, nil) // too close to stop safely: proceed
            }
        }
        return (false, false, nil)
    }

    private func beginHold(red: Bool, signal: Int?) {
        if red, let sig = signal {
            let tRed = redTime(sig)
            let wait = max(0.5, rng.unit() * tRed)
            holdKind = .redLight
            holdRemaining = wait
            redHoldSignal = sig
            caughtRed += 1
            redWaitTotal += wait
        } else {
            holdKind = .stopSign
            holdRemaining = rng.range(profile.holdMin, profile.holdMax)
            servedStops.insert(stepIndex)
        }
    }

    private func releaseHold() {
        let wasRed = holdKind == .redLight
        let sig = redHoldSignal
        holdKind = .none
        redHoldSignal = nil
        holdRemaining = 0
        speedMps = wasRed ? 1.0 : 0.6 // small launch creep, then the ramp takes over
        if wasRed, let sig = sig {
            greenOverride[sig] = redTime(sig)
            signalRuntime[sig] = SigRuntime(isGreen: true, remaining: redTime(sig))
        }
        if stepIndex < plan.steps.count {
            let step = plan.steps[stepIndex]
            if stepPos >= step.length - 0.05 {
                completeStep()
            }
        }
    }

    private func completeStep() {
        guard stepIndex < plan.steps.count else { return }
        let step = plan.steps[stepIndex]
        if step.signalIndex != nil { signalsCrossed += 1 }
        stepIndex += 1
        stepPos = 0
        overForStep = -1
        if stepIndex >= plan.steps.count { finish() }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        speedMps = 0
        if let last = plan.steps.last {
            lastCoordinate = SelectedCoordinate(latitude: last.endLat, longitude: last.endLon)
        }
    }

    // MARK: - Status and coordinate

    func status(paused: Bool) -> RouteStatus {
        var status = RouteStatus()
        status.caughtRed = caughtRed
        status.signalsCrossed = signalsCrossed
        status.redWaitTotal = redWaitTotal
        status.finished = finished
        status.paused = paused
        status.speedMph = speedMps / Self.mphToMps

        if stepIndex < plan.steps.count {
            let step = plan.steps[stepIndex]
            status.limitMph = step.limitMph
            if mode == .antiSpeed {
                let base = Int(settings.antiBaseSpeed.rounded())
                let buffer = Int(settings.antiBuffer.rounded())
                status.speedRangeText = settings.antiRandomRange ? "\(base)–\(base + buffer) mph" : "\(base) mph fixed"
                status.limitMph = base
            } else {
                let maxOver = max(0, min(profile.overMax, settings.overLimitMax))
                let minOver = min(profile.overMin, maxOver)
                status.speedRangeText = "limit +\(Int(minOver))–\(Int(maxOver)) mph"
            }
        }
        status.modeTitle = mode == .antiSpeed ? "Anti-Speed" : "Simulated Trip"

        var remaining = 0.0
        if stepIndex < plan.steps.count {
            remaining += max(0, plan.steps[stepIndex].length - stepPos)
            for i in (stepIndex + 1)..<plan.steps.count { remaining += plan.steps[i].length }
        }
        status.remainingM = remaining

        // Next event
        if holdKind == .stopSign {
            status.nextEvent = "Stopped at sign"
            status.nextDistanceM = 0
        } else if holdKind == .redLight {
            status.nextEvent = "Waiting at red light"
            status.nextDistanceM = 0
        } else if mode == .trip {
            var cumulative = 0.0
            var found = false
            var i = stepIndex
            while i < plan.steps.count {
                let step = plan.steps[i]
                let offset = (i == stepIndex) ? max(0, step.length - stepPos) : step.length
                cumulative += offset
                if let label = step.stopLabel, !servedStops.contains(i) {
                    status.nextEvent = label
                    status.nextDistanceM = cumulative
                    found = true
                    break
                }
                if let sig = step.signalIndex {
                    ensureSignal(sig)
                    let green = signalRuntime[sig]?.isGreen ?? true
                    status.nextEvent = (green ? "Green light · " : "Red light · ") + data.signals[sig].title
                    status.nextDistanceM = cumulative
                    found = true
                    break
                }
                if i > stepIndex, step.turnDegrees > 55 {
                    status.nextEvent = "Turn onto \(step.name.isEmpty ? "road" : step.name)"
                    status.nextDistanceM = cumulative
                    found = true
                    break
                }
                if cumulative > 1200 { break }
                i += 1
            }
            if !found {
                status.nextEvent = "Destination"
                status.nextDistanceM = remaining
            }
        } else {
            status.nextEvent = "Anti-Speed pace"
            status.nextDistanceM = remaining
        }

        let etaSpeed = max(4.0, min(28.0, speedMps > 2 ? speedMps : desiredMps(for: plan.steps[min(stepIndex, plan.steps.count - 1)])))
        status.etaSeconds = remaining / etaSpeed
        return status
    }

    func currentCoordinate() -> SelectedCoordinate {
        lastCoordinate
    }

    private func publish() -> SelectedCoordinate {
        var lat: Double
        var lon: Double
        if finished, let last = plan.steps.last {
            lat = last.endLat
            lon = last.endLon
        } else if stepIndex < plan.steps.count {
            let step = plan.steps[stepIndex]
            let frac = step.length > 0 ? min(1, max(0, stepPos / step.length)) : 1
            lat = step.startLat + (step.endLat - step.startLat) * frac
            lon = step.startLon + (step.endLon - step.startLon) * frac
        } else {
            lat = lastCoordinate.latitude
            lon = lastCoordinate.longitude
        }

        var east = 0.0
        var north = 0.0
        if settings.gpsRealism, stepIndex < plan.steps.count {
            let step = plan.steps[stepIndex]
            // Right-lane offset (~1.6 m right of the road centerline).
            let heading = GeoMath.bearing(step.startLat, step.startLon, step.endLat, step.endLon) * .pi / 180
            let lane = settings.gpsRealism ? 1.6 : 0
            east += cos(heading) * lane
            north += -sin(heading) * lane
            // Stationary drift or moving noise, redrawn every few seconds.
            jitterTimer -= 0.2
            if jitterTimer <= 0 {
                jitterTimer = rng.range(1.5, 3.0)
                let amp = speedMps < 0.2 ? 1.5 : 0.7
                jitterEast = rng.range(-amp, amp)
                jitterNorth = rng.range(-amp, amp)
            }
            east += jitterEast
            north += jitterNorth
        }
        let coord = GeoMath.offsetCoordinate(lat: lat, lon: lon, eastMeters: east, northMeters: north)
        lastCoordinate = SelectedCoordinate(latitude: coord.latitude, longitude: coord.longitude)
        return lastCoordinate
    }
}
