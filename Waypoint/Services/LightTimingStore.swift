import Combine
import Foundation

/// Saves per-intersection green/red timings on the phone.
final class LightTimingStore: ObservableObject {
    static let shared = LightTimingStore()

    private let storageKey = "customLightTimingsV1"
    @Published private(set) var overrides: [String: LightTimingOverride] = [:]

    private init() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode([String: LightTimingOverride].self, from: data) {
            overrides = saved
        }
    }

    func timing(for record: TrafficSignalRecord) -> LightTimingOverride {
        overrides[record.title] ?? LightTimingOverride(tGreen: record.tGreen, tRed: record.tRed)
    }

    func isCustom(_ title: String) -> Bool {
        overrides[title] != nil
    }

    func set(title: String, tGreen: Double, tRed: Double) {
        overrides[title] = LightTimingOverride(tGreen: max(5, tGreen), tRed: max(5, tRed))
        persist()
    }

    func reset(title: String) {
        overrides.removeValue(forKey: title)
        persist()
    }

    func resetAll() {
        overrides = [:]
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(overrides) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }
}
