import Foundation

extension AppModel {
    /// Anti-Speed start: read the real GPS spot once, use it as the route start,
    /// plan to the chosen destination, then run the normal guided start.
    func startAntiSpeedFromMyLocation() async {
        guard driveMode == nil, driveTask == nil, simulatedCoordinate == nil else { return }
        guard !isChangingSimulation, !isPreparing, cellularLaunchOperationID == nil else { return }
        guard !routePoints.isEmpty else {
            presentError(title: "No Destination", message: "Search or tap the map to set a destination first.")
            return
        }

        guard let real = await RealLocationProbe.shared.currentCoordinate() else {
            presentError(
                title: "No GPS Location",
                message: "Waypoint could not read your current location. Check that Location Services is on for Waypoint, then try again."
            )
            return
        }

        var points = routePoints
        let start = RoutePoint(latitude: real.latitude, longitude: real.longitude, label: "My location")
        if points.count == 1 {
            points.insert(start, at: 0)
        } else {
            points[0] = start
        }
        routePoints = points
        isPlanningRoute = true
        let plan = await Task.detached(priority: .userInitiated) {
            RoutePlanner.plan(points: points, data: TrafficData.shared)
        }.value
        isPlanningRoute = false
        guard routePoints == points else { return }
        plannedRoute = plan
        routePlanVersion += 1
        guard let plan, !plan.steps.isEmpty else {
            presentError(
                title: "No Route Found",
                message: "Could not connect your location to the destination by road. Move the destination closer to a street and try again."
            )
            return
        }
        await startRouteDrive(mode: .antiSpeed)
    }

    /// Called when the arrival-time setting changes, including during a drive.
    func applyAntiArrivalMinutes(_ value: Double) {
        guard let engine = driveEngine else { return }
        engine.targetArrivalMinutes = max(0, value)
        routeStatus = engine.status(paused: isRoutePaused)
    }
}
