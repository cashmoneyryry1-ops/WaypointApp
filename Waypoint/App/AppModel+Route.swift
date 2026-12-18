import Foundation
import SwiftUI
import UIKit

extension AppModel {
    // MARK: - Tabs and route editing

    func setRouteTab(_ tab: RouteTab) {
        guard driveMode == nil, simulationSessionID == nil else { return }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
            routeTab = tab
        }
    }

    func addRoutePoint(_ coordinate: SelectedCoordinate, label: String = "") {
        guard driveMode == nil, simulatedCoordinate == nil else { return }
        guard coordinate.isValid, routePoints.count < 12 else { return }
        routePoints.append(RoutePoint(selected: coordinate, label: label))
        replanRoute()
    }

    func removeRoutePoint(at index: Int) {
        guard driveMode == nil, simulatedCoordinate == nil, routePoints.indices.contains(index) else { return }
        routePoints.remove(at: index)
        replanRoute()
    }

    func clearRoutePoints() {
        guard driveMode == nil, simulatedCoordinate == nil else { return }
        routePoints.removeAll()
        plannedRoute = nil
        routeStatus = nil
        routePlanVersion += 1
    }

    func applyPreset(_ preset: TripPreset) {
        guard driveMode == nil, simulatedCoordinate == nil else { return }
        routePoints = preset.routePoints
        replanRoute()
    }

    func applySavedRoute(_ saved: SavedRoute) {
        guard driveMode == nil, simulatedCoordinate == nil else { return }
        routePoints = saved.points
        replanRoute()
    }

    func saveCurrentRoute(named rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, routePoints.count >= 2 else { return }
        savedRoutes.append(SavedRoute(name: name, points: routePoints))
        SavedRouteStore.save(savedRoutes)
    }

    func deleteSavedRoute(_ id: UUID) {
        savedRoutes.removeAll { $0.id == id }
        SavedRouteStore.save(savedRoutes)
    }

    func persistDriveSettings() {
        driveSettings.save()
    }

    func replanRoute() {
        guard driveMode == nil else { return }
        let points = routePoints
        guard points.count >= 2 else {
            plannedRoute = nil
            isPlanningRoute = false
            routeStatus = nil
            routePlanVersion += 1
            return
        }
        isPlanningRoute = true
        Task { @MainActor [weak self] in
            let plan = await Task.detached(priority: .userInitiated) {
                RoutePlanner.plan(points: points, data: TrafficData.shared)
            }.value
            guard let self else { return }
            guard self.routePoints == points else { return }
            self.isPlanningRoute = false
            self.plannedRoute = plan
            self.routePlanVersion += 1
            if plan == nil {
                self.presentError(title: "No Route Found", message: "Could not connect these points by road. Move a point closer to a street and try again.")
            }
        }
    }

    // MARK: - Starting and stopping a drive

    func startRouteDrive(mode: DriveModeKind) async {
        guard driveTask == nil, driveMode == nil else { return }
        guard let plan = plannedRoute, !plan.steps.isEmpty else {
            presentError(title: "No Route", message: "Add a start and an end point on the map first.")
            return
        }
        guard cellularLaunchOperationID == nil else { return }
        guard simulatedCoordinate == nil else {
            presentError(title: "Spoof Is Active", message: "Press Stop to end the current spoof before starting a trip.")
            return
        }
        guard let first = plan.steps.first else { return }
        if case .offline = CellularPathMonitor.shared.activeConnection {
            presentError(title: "No Internet Connection", message: "Connect to Wi-Fi or mobile data, then tap Start again.")
            return
        }

        // Use the same guided start as the Point tab. It checks LocalDevVPN,
        // turns it on when needed, prepares the device, then starts the route.
        pendingRouteDriveMode = mode
        refreshLocalDevVPNAvailability()
        beginAdaptiveLaunch(at: SelectedCoordinate(latitude: first.startLat, longitude: first.startLon))
    }

    /// Called by the guided start as soon as the spoof session is live.
    func beginPendingRouteDriveIfNeeded(sessionID: UUID) {
        guard let mode = pendingRouteDriveMode else { return }
        guard let plan = plannedRoute, !plan.steps.isEmpty else {
            pendingRouteDriveMode = nil
            return
        }
        guard simulationSessionID == sessionID, simulatedCoordinate != nil else { return }
        pendingRouteDriveMode = nil
        let engine = RouteDriveEngine(
            plan: plan,
            mode: mode,
            settings: driveSettings,
            timings: LightTimingStore.shared.overrides,
            data: TrafficData.shared
        )
        driveEngine = engine
        driveMode = mode
        driveElapsed = 0
        isRoutePaused = false
        simulatedCoordinate = engine.currentCoordinate()
        routeStatus = engine.status(paused: false)
        beginGuardLoop(for: sessionID)
        startDriveTickLoop(sessionID: sessionID)
        finishCellularLaunch()
    }

    func toggleRoutePause() {
        guard driveTask != nil, let engine = driveEngine else { return }
        isRoutePaused.toggle()
        routeStatus = engine.status(paused: isRoutePaused)
    }

    /// Ends driving but keeps spoofing at the current point. Stop restores real GPS.
    func endRouteHold() {
        driveTask?.cancel()
        driveTask = nil
        driveEngine = nil
        driveMode = nil
        isRoutePaused = false
        routeStatus?.finished = true
        routeStatus?.speedMph = 0
        routeStatus?.nextEvent = "Holding last point"
        routeStatus?.nextDistanceM = 0
    }

    func stopRouteDrive() async {
        stopDriveTasks()
        routeStatus = nil
        if simulatedCoordinate != nil {
            await stopSimulation()
        }
    }

    func stopDriveTasks() {
        driveTask?.cancel()
        driveTask = nil
        driveEngine = nil
        driveMode = nil
        isRoutePaused = false
        isPlanningRoute = false
    }

    // MARK: - 5 Hz drive loop

    private func startDriveTickLoop(sessionID: UUID) {
        driveTask?.cancel()
        driveTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard let self, let engine = self.driveEngine, self.simulationSessionID == sessionID else { return }
                if self.isRoutePaused { continue }
                self.driveElapsed += 0.2
                let coordinate = engine.tick(dt: 0.2)
                self.simulatedCoordinate = coordinate

                if self.driveMode == .antiSpeed,
                   self.driveSettings.antiDurationMinutes > 0,
                   self.driveElapsed >= self.driveSettings.antiDurationMinutes * 60 {
                    self.routeStatus = engine.status(paused: false)
                    self.rememberLastSpoof(coordinate)
                    self.endRouteHold()
                    return
                }
                self.routeStatus = engine.status(paused: false)
                if engine.finished {
                    self.rememberLastSpoof(coordinate)
                    self.handleRouteFinished(sessionID: sessionID)
                    return
                }
            }
        }
    }

    private func handleRouteFinished(sessionID: UUID) {
        guard simulationSessionID == sessionID else { return }
        let wantsLoop: Bool
        if driveMode == .antiSpeed {
            wantsLoop = driveSettings.loopRoute || driveSettings.antiDurationMinutes > 0
        } else {
            wantsLoop = driveSettings.loopRoute
        }
        if wantsLoop, routePoints.count >= 2 {
            continueRouteLoop(sessionID: sessionID)
        } else {
            driveEngine = nil
            driveTask = nil
            routeStatus?.finished = true
            routeStatus?.speedMph = 0
            routeStatus?.nextEvent = "Arrived — holding last point"
            routeStatus?.nextDistanceM = 0
            isRoutePaused = false
        }
    }

    /// Loop route: drive the points in reverse (back and forth) with no jump.
    private func continueRouteLoop(sessionID: UUID) {
        let reversed = Array(routePoints.reversed())
        isRoutePaused = true
        Task { @MainActor [weak self] in
            let plan = await Task.detached(priority: .userInitiated) {
                RoutePlanner.plan(points: reversed, data: TrafficData.shared)
            }.value
            guard let self, self.simulationSessionID == sessionID else { return }
            guard let plan, self.driveMode != nil else {
                self.isRoutePaused = false
                self.endRouteHold()
                return
            }
            self.routePoints = reversed
            self.plannedRoute = plan
            self.routePlanVersion += 1
            self.driveEngine = RouteDriveEngine(
                plan: plan,
                mode: self.driveMode ?? .trip,
                settings: self.driveSettings,
                timings: LightTimingStore.shared.overrides,
                data: TrafficData.shared
            )
            self.isRoutePaused = false
            self.startDriveTickLoop(sessionID: sessionID)
        }
    }
}
