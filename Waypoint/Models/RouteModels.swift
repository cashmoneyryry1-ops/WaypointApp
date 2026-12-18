import CoreLocation
import Foundation

enum RouteTab: String, CaseIterable, Identifiable {
    case point
    case trip
    case antiSpeed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .point: return "Point"
        case .trip: return "Trip"
        case .antiSpeed: return "Anti-Speed"
        }
    }

    var icon: String {
        switch self {
        case .point: return "mappin.and.ellipse"
        case .trip: return "car.fill"
        case .antiSpeed: return "speedometer"
        }
    }
}

struct RoutePoint: Codable, Hashable, Identifiable {
    var id = UUID()
    var latitude: Double
    var longitude: Double
    var label: String = ""

    init(latitude: Double, longitude: Double, label: String = "") {
        self.latitude = latitude
        self.longitude = longitude
        self.label = label
    }

    init(selected: SelectedCoordinate, label: String = "") {
        self.init(latitude: selected.latitude, longitude: selected.longitude, label: label)
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var selectedCoordinate: SelectedCoordinate {
        SelectedCoordinate(latitude: latitude, longitude: longitude)
    }
}

struct SavedRoute: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var points: [RoutePoint]
}

enum DriverProfile: String, CaseIterable, Codable, Identifiable {
    case conservative
    case normal
    case aggressive

    var id: String { rawValue }

    var title: String {
        switch self {
        case .conservative: return "Relaxed"
        case .normal: return "Normal"
        case .aggressive: return "Brisk"
        }
    }

    var overMin: Double {
        switch self {
        case .conservative: return 0
        case .normal: return 3
        case .aggressive: return 5
        }
    }

    var overMax: Double {
        switch self {
        case .conservative: return 2
        case .normal: return 5
        case .aggressive: return 8
        }
    }

    var accel: Double {
        switch self {
        case .conservative: return 1.2
        case .normal: return 1.6
        case .aggressive: return 2.0
        }
    }

    var brake: Double {
        switch self {
        case .conservative: return 2.0
        case .normal: return 2.5
        case .aggressive: return 2.9
        }
    }

    var holdMin: Double {
        switch self {
        case .conservative: return 2.0
        case .normal: return 1.6
        case .aggressive: return 1.2
        }
    }

    var holdMax: Double {
        switch self {
        case .conservative: return 3.0
        case .normal: return 2.6
        case .aggressive: return 2.0
        }
    }

    var reaction: Double {
        switch self {
        case .conservative: return 0.8
        case .normal: return 0.6
        case .aggressive: return 0.4
        }
    }
}

struct DriveSettings: Codable, Equatable {
    var profile: DriverProfile = .normal
    var overLimitMax: Double = 5
    var antiBaseSpeed: Double = 50
    var antiBuffer: Double = 5
    var antiRandomRange: Bool = true
    var antiDurationMinutes: Double = 0
    var loopRoute: Bool = false
    var gpsRealism: Bool = true
    var schoolZonesActive: Bool = true
    var antiStartSpeed: Double = 50
    var antiArrivalMinutes: Double = 0
    var antiStartFromLocation: Bool = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        profile = try c.decodeIfPresent(DriverProfile.self, forKey: .profile) ?? .normal
        overLimitMax = try c.decodeIfPresent(Double.self, forKey: .overLimitMax) ?? 5
        antiBaseSpeed = try c.decodeIfPresent(Double.self, forKey: .antiBaseSpeed) ?? 50
        antiBuffer = try c.decodeIfPresent(Double.self, forKey: .antiBuffer) ?? 5
        antiRandomRange = try c.decodeIfPresent(Bool.self, forKey: .antiRandomRange) ?? true
        antiDurationMinutes = try c.decodeIfPresent(Double.self, forKey: .antiDurationMinutes) ?? 0
        loopRoute = try c.decodeIfPresent(Bool.self, forKey: .loopRoute) ?? false
        gpsRealism = try c.decodeIfPresent(Bool.self, forKey: .gpsRealism) ?? true
        schoolZonesActive = try c.decodeIfPresent(Bool.self, forKey: .schoolZonesActive) ?? true
        antiStartSpeed = try c.decodeIfPresent(Double.self, forKey: .antiStartSpeed) ?? antiBaseSpeed
        antiArrivalMinutes = try c.decodeIfPresent(Double.self, forKey: .antiArrivalMinutes) ?? 0
        antiStartFromLocation = try c.decodeIfPresent(Bool.self, forKey: .antiStartFromLocation) ?? true
    }

    private enum CodingKeys: String, CodingKey {
        case profile, overLimitMax, antiBaseSpeed, antiBuffer, antiRandomRange
        case antiDurationMinutes, loopRoute, gpsRealism, schoolZonesActive
        case antiStartSpeed, antiArrivalMinutes, antiStartFromLocation
    }

    static let storageKey = "customDriveSettingsV1"

    static func load() -> DriveSettings {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let value = try? JSONDecoder().decode(DriveSettings.self, from: data) else {
            return DriveSettings()
        }
        return value
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}

enum SavedRouteStore {
    static let storageKey = "customSavedRoutesV1"

    static func load() -> [SavedRoute] {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let routes = try? JSONDecoder().decode([SavedRoute].self, from: data) else {
            return []
        }
        return routes
    }

    static func save(_ routes: [SavedRoute]) {
        if let data = try? JSONEncoder().encode(routes) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }
}

struct RouteStep {
    let edgeIndex: Int
    let dirBit: Int
    let fromNode: Int
    let toNode: Int
    let startLat: Double
    let startLon: Double
    let endLat: Double
    let endLon: Double
    let length: Double
    let limitMph: Int
    let name: String
    let roadClass: Int
    let flags: Int
    let turnDegrees: Double
    let stopLabel: String?
    let signalIndex: Int?

    var isRoundabout: Bool { flags & TrafficData.flagRoundabout != 0 }
    var isSchoolZone: Bool { flags & TrafficData.flagSchool != 0 }
    var hasHump: Bool { flags & TrafficData.flagHump != 0 }
}

struct PlannedEvent: Identifiable, Hashable {
    let id = UUID()
    let kind: String
    let title: String
    let latitude: Double
    let longitude: Double
    let distance: Double

    var symbol: String { kind == "signal" ? "circle.fill" : "octagon.fill" }
}

struct RoutePlan {
    let steps: [RouteStep]
    let totalLength: Double
    let polyline: [CLLocationCoordinate2D]
    let events: [PlannedEvent]

    var stopCount: Int { events.filter { $0.kind == "stop" }.count }
    var signalCount: Int { events.filter { $0.kind == "signal" }.count }
}

struct RouteStatus {
    var speedMph: Double = 0
    var limitMph: Int = 0
    var nextEvent: String = ""
    var nextDistanceM: Double = 0
    var remainingM: Double = 0
    var etaSeconds: Double = 0
    var caughtRed: Int = 0
    var signalsCrossed: Int = 0
    var redWaitTotal: Double = 0
    var finished: Bool = false
    var paused: Bool = false
    var modeTitle: String = "Trip"
    var speedRangeText: String = ""
}

enum DriveModeKind {
    case trip
    case antiSpeed
}

struct LightTimingOverride: Codable, Equatable {
    var tGreen: Double
    var tRed: Double
}

struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    mutating func unit() -> Double {
        Double(next() >> 11) / Double(1 << 53)
    }

    mutating func range(_ lo: Double, _ hi: Double) -> Double {
        lo + (hi - lo) * unit()
    }
}
