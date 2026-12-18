import CoreLocation
import Foundation

/// Reads the phone's real GPS spot once. Use it only when no spoof is active.
@MainActor
final class RealLocationProbe: NSObject, CLLocationManagerDelegate {
    static let shared = RealLocationProbe()

    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<SelectedCoordinate?, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var isWaiting = false

    private override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone
    }

    func currentCoordinate() async -> SelectedCoordinate? {
        let status = manager.authorizationStatus
        if status == .denied || status == .restricted { return nil }
        if isWaiting { return nil }

        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            isWaiting = true
            if status == .notDetermined {
                manager.requestWhenInUseAuthorization()
            } else {
                beginRequest()
            }
        }
    }

    private func beginRequest() {
        manager.requestLocation()
        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            self?.finish(nil)
        }
    }

    private func finish(_ coordinate: SelectedCoordinate?) {
        guard isWaiting else { return }
        isWaiting = false
        timeoutTask?.cancel()
        timeoutTask = nil
        let pending = continuation
        continuation = nil
        pending?.resume(returning: coordinate)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard isWaiting else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            beginRequest()
        case .denied, .restricted:
            finish(nil)
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard isWaiting else { return }
        guard let location = locations.last, location.horizontalAccuracy >= 0 else {
            finish(nil)
            return
        }
        finish(SelectedCoordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(nil)
    }
}
