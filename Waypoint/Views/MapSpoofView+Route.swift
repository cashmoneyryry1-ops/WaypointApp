import MapKit
import SwiftUI

/// Bottom panel for the Trip and Anti-Speed tabs.
struct RoutePanelView: View {
    @EnvironmentObject var model: AppModel
    @State private var showLibrary = false
    @State private var showLights = false
    @State var showOptions = false
    @State private var showSaveAlert = false
    @State private var saveName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let status = model.routeStatus, model.simulationSessionID != nil {
                RouteStatusView(status: status)
            }
            if model.driveMode != nil {
                drivingButtons
            } else if model.simulationSessionID != nil {
                holdingButtons
            } else {
                planSection
                if model.routeTab == .trip {
                    tripOptions
                } else {
                    antiSpeedOptions
                }
                startButton
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .background(.ultraThinMaterial)
        .onChange(of: model.driveSettings) { _, newValue in
            newValue.save()
        }
        .onChange(of: model.driveSettings.antiArrivalMinutes) { _, value in
            model.applyAntiArrivalMinutes(value)
        }
        .sheet(isPresented: $showLibrary) {
            RouteLibrarySheet().environmentObject(model)
        }
        .sheet(isPresented: $showLights) {
            LightTuningSheet().environmentObject(model)
        }
        .alert("Save route", isPresented: $showSaveAlert) {
            TextField("Route name", text: $saveName)
            Button("Save") {
                model.saveCurrentRoute(named: saveName)
                saveName = ""
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saved routes stay on this iPhone.")
        }
    }

    // MARK: - Plan

    private var planSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label("Route", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    showLibrary = true
                } label: {
                    Label("Routes", systemImage: "list.bullet")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button {
                    showLights = true
                } label: {
                    Label("Lights", systemImage: "trafficlight")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                if model.routePoints.count >= 2 {
                    Button {
                        showSaveAlert = true
                    } label: {
                        Image(systemName: "bookmark")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            if model.isPlanningRoute {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Planning route…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if let plan = model.plannedRoute {
                Text("\(formatDistance(plan.totalLength)) · est \(etaText(plan)) · \(plan.stopCount) stops · \(plan.signalCount) lights")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if model.routePoints.isEmpty {
                Text(model.routeTab == .trip
                     ? "Tap the map or search to add a start and a destination."
                     : (model.driveSettings.antiStartFromLocation
                        ? "Search or tap the map to set your destination."
                        : "Tap the map or search to add at least two points, then set your speed."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if model.routePoints.count == 1 {
                Text(model.routeTab == .antiSpeed && model.driveSettings.antiStartFromLocation
                     ? "Destination set. Start uses your current location as the start."
                     : "Add one more point to plan the route.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !model.routePoints.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(model.routePoints.enumerated()), id: \.element.id) { index, point in
                            HStack(spacing: 5) {
                                Text("\(index + 1)")
                                    .font(.caption2.bold())
                                    .frame(width: 17, height: 17)
                                    .background(Circle().fill(Color.accentColor.opacity(0.18)))
                                Text(point.label.isEmpty
                                     ? String(format: "%.5f, %.5f", point.latitude, point.longitude)
                                     : point.label)
                                    .font(.caption2)
                                    .lineLimit(1)
                                    .frame(maxWidth: 110)
                                Button {
                                    model.removeRoutePoint(at: index)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                        }
                    }
                }
                .frame(height: 32)
            }
        }
    }

    // MARK: - Options

    private var tripOptions: some View {
        DisclosureGroup(isExpanded: $showOptions) {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Driver", selection: $model.driveSettings.profile) {
                    ForEach(DriverProfile.allCases) { profile in
                        Text(profile.title).tag(profile)
                    }
                }
                .pickerStyle(.segmented)

                HStack {
                    Text("Max over limit")
                        .font(.caption)
                    Spacer()
                    Text("+\(Int(model.driveSettings.overLimitMax.rounded())) mph")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(value: $model.driveSettings.overLimitMax, in: 0...8, step: 1)

                Toggle("Loop route (back and forth)", isOn: $model.driveSettings.loopRoute)
                    .font(.caption)
                Toggle("GPS realism (lane + drift)", isOn: $model.driveSettings.gpsRealism)
                    .font(.caption)
                Toggle("Slow in school zones & humps", isOn: $model.driveSettings.schoolZonesActive)
                    .font(.caption)
            }
            .padding(.top, 4)
        } label: {
            Text("Driver: \(model.driveSettings.profile.title) · +\(Int(model.driveSettings.profile.overMin))–\(Int(min(model.driveSettings.profile.overMax, model.driveSettings.overLimitMax))) mph")
                .font(.caption.weight(.semibold))
        }
    }

    // MARK: - Buttons

    private var startButton: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                if usesMyLocationStart {
                    Task { await model.startAntiSpeedFromMyLocation() }
                } else {
                    Task { await model.startRouteDrive(mode: model.routeTab == .trip ? .trip : .antiSpeed) }
                }
            } label: {
                Label(model.routeTab == .trip ? "Start trip" : "Start Anti-Speed", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(
                (usesMyLocationStart ? model.routePoints.isEmpty : model.plannedRoute == nil) ||
                model.isPlanningRoute ||
                model.isChangingSimulation ||
                model.isPreparing ||
                model.simulatedCoordinate != nil
            )
            if model.simulatedCoordinate != nil {
                Text("A spoof is active. Press Stop to end it before starting a route.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var drivingButtons: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    model.toggleRoutePause()
                } label: {
                    Label(model.isRoutePaused ? "Resume" : "Pause",
                          systemImage: model.isRoutePaused ? "play.fill" : "pause.fill")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                Button {
                    model.endRouteHold()
                } label: {
                    Label("End & Hold", systemImage: "pause.circle")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                Button(role: .destructive) {
                    Task { await model.stopRouteDrive() }
                } label: {
                    Label("Stop", systemImage: "location.slash.fill")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            if model.driveMode == .antiSpeed, model.driveSettings.antiArrivalMinutes > 0 {
                antiSpeedArrivalRow
            }
            Text("Stop restores the real GPS. End & Hold keeps spoofing at the current point.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var holdingButtons: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Spoof held at the last point")
                    .font(.footnote.weight(.semibold))
                Text(String(format: "%.5f, %.5f", model.simulatedCoordinate?.latitude ?? 0, model.simulatedCoordinate?.longitude ?? 0))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(role: .destructive) {
                Task { await model.stopRouteDrive() }
            } label: {
                Label("Stop", systemImage: "location.slash.fill")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
    }

    // MARK: - Formatting

    private func formatDistance(_ meters: Double) -> String {
        if meters >= 1609.34 {
            return String(format: "%.1f mi", meters / 1609.34)
        }
        return "\(Int(meters.rounded())) m"
    }

    private func etaText(_ plan: RoutePlan) -> String {
        let speed: Double
        if model.routeTab == .antiSpeed {
            if model.driveSettings.antiArrivalMinutes > 0 {
                return "~\(Int(model.driveSettings.antiArrivalMinutes))m"
            }
            speed = max(5, model.driveSettings.antiBaseSpeed) * 0.44704
        } else {
            speed = 10.0
        }
        let seconds = Int((plan.totalLength / speed).rounded())
        if seconds >= 60 { return "~\(seconds / 60)m \(seconds % 60)s" }
        return "~\(seconds)s"
    }
}

/// Route map helpers used by MapSpoofView.
extension MapSpoofView {
    func fitCameraToRoute() {
        guard let plan = model.plannedRoute, !plan.polyline.isEmpty else { return }
        let lats = plan.polyline.map(\.latitude)
        let lons = plan.polyline.map(\.longitude)
        guard let minLat = lats.min(), let maxLat = lats.max(),
              let minLon = lons.min(), let maxLon = lons.max() else { return }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2)
        let span = MKCoordinateSpan(
            latitudeDelta: max((maxLat - minLat) * 1.6, 0.004),
            longitudeDelta: max((maxLon - minLon) * 1.6, 0.004)
        )
        withAnimation(.easeInOut(duration: 0.45)) {
            cameraPosition = .region(MKCoordinateRegion(center: center, span: span))
        }
    }
}
