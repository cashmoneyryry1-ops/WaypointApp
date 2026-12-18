import Foundation
import UIKit

extension AppModel {
    /// Last spoof coordinate, kept so the app can re-apply it after a crash or relaunch.
    func rememberLastSpoof(_ coordinate: SelectedCoordinate) {
        if let data = try? JSONEncoder().encode(coordinate) {
            UserDefaults.standard.set(data, forKey: Self.lastSpoofKey)
        }
    }

    func rememberedSpoof() -> SelectedCoordinate? {
        guard let data = UserDefaults.standard.data(forKey: Self.lastSpoofKey),
              let coordinate = try? JSONDecoder().decode(SelectedCoordinate.self, from: data),
              coordinate.isValid else {
            return nil
        }
        return coordinate
    }

    func clearRememberedSpoof() {
        UserDefaults.standard.removeObject(forKey: Self.lastSpoofKey)
    }

    static let lastSpoofKey = "customLastSpoofCoordinateV1"

    /// One-second guard: re-sends the current point, retries hard on failure,
    /// never sends clear-location, warns at once, and repeats every 15 s.
    func beginGuardLoop(for sessionID: UUID) {
        guardTask?.cancel()
        guardTask = Task { @MainActor [weak self] in
            var retrying = false
            var lastNotify = Date.distantPast
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, self.simulationSessionID == sessionID,
                      let coordinate = self.simulatedCoordinate else { return }
                if self.cellularHandoffState.pausesLocationWrites { continue }
                do {
                    try await self.bridge.setLocation(coordinate)
                    guard self.simulationSessionID == sessionID else { return }
                    SimulationNotificationMonitor.shared.recordHeartbeat(for: sessionID)
                    if retrying {
                        retrying = false
                        self.guardAlert = nil
                        self.guardRetrying = false
                        self.tunnelState = .ready
                        self.developerImageState = .ready
                        SimulationNotificationMonitor.shared.clearGuardAlert()
                    }
                } catch {
                    guard self.simulationSessionID == sessionID else { return }
                    let text = String(format: "%.5f, %.5f", coordinate.latitude, coordinate.longitude)
                    if !retrying {
                        retrying = true
                        self.guardAlert = "Disconnection error — spoof may have stopped. Retrying…"
                        self.guardRetrying = true
                        SimulationNotificationMonitor.shared.reportGuardDisconnect(pointText: text)
                        lastNotify = Date()
                    } else if Date().timeIntervalSince(lastNotify) > 15 {
                        SimulationNotificationMonitor.shared.reportGuardDisconnect(pointText: text)
                        lastNotify = Date()
                    }
                    if PairingFileStore.exists {
                        do {
                            await self.bridge.disconnect()
                            try await self.bridge.connect(pairingFile: PairingFileStore.fileURL)
                            try await self.bridge.setLocation(coordinate)
                            guard self.simulationSessionID == sessionID else { return }
                            retrying = false
                            self.guardAlert = nil
                            self.guardRetrying = false
                            self.tunnelState = .ready
                            self.developerImageState = .ready
                            SimulationNotificationMonitor.shared.clearGuardAlert()
                        } catch {
                            // LocalDevVPN may be off. Next second tries again.
                        }
                    }
                }
            }
        }
    }

    func beginResendLoop(for sessionID: UUID) {
        beginGuardLoop(for: sessionID)
    }

    func stopGuardLoop() {
        guardTask?.cancel()
        guardTask = nil
        guardAlert = nil
        guardRetrying = false
        SimulationNotificationMonitor.shared.clearGuardAlert()
    }

    /// Called on app launch / foreground. If a spoof was active before the app
    /// was closed and the developer tunnel is already ready, re-apply the last
    /// point at once and start the guard again.
    func resumeSavedSpoofIfNeeded() {
        guard simulatedCoordinate == nil, guardTask == nil, cellularLaunchOperationID == nil else { return }
        guard let saved = rememberedSpoof(), tunnelState.isReady, pairingState.isReady else { return }
        let sessionID = UUID()
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.bridge.setLocation(saved)
                guard self.simulatedCoordinate == nil else { return }
                self.simulatedCoordinate = saved
                self.simulationSessionID = sessionID
                UIApplication.shared.isIdleTimerDisabled = true
                SimulationNotificationMonitor.shared.beginSession(sessionID)
                if self.backgroundKeepAliveEnabled {
                    try? BackgroundKeepAlive.shared.start()
                }
                self.beginGuardLoop(for: sessionID)
                self.publishSimulationEvent(.started, coordinate: saved)
                self.guardAlert = nil
            } catch {
                // Device not ready yet. The user can start again from the panel.
            }
        }
    }

    func sendTestDisconnectAlert() {
        Task { [weak self] in
            guard let self else { return }
            let state = await SimulationNotificationMonitor.shared.requestAuthorization()
            if state == .authorized {
                SimulationNotificationMonitor.shared.sendTestAlert()
            } else {
                self.presentError(title: "Notifications Are Off", message: "Allow notifications for Waypoint in iOS Settings to get disconnect warnings.")
            }
        }
    }
}
