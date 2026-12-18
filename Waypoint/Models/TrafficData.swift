import CoreLocation
import Foundation

struct TrafficDataset: Decodable {
    let generated: String
    let version: Int
    let sources: [String]
    let names: [String]
    let nodes: [[Double]]
    let edges: [[Double]]
    let stopRules: [[Int]]
    let stopLabels: [String]
    let signals: [TrafficSignalRecord]
    let presets: [TripPreset]
}

struct TrafficSignalRecord: Decodable {
    let title: String
    let lat: Double
    let lon: Double
    let nodes: [Int]
    let tGreen: Double
    let tRed: Double
    let offset: Double
}

struct TripPreset: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let desc: String
    let points: [[Double]]

    var routePoints: [RoutePoint] {
        points.compactMap { pair in
            guard pair.count >= 2 else { return nil }
            return RoutePoint(latitude: pair[0], longitude: pair[1], label: "")
        }
    }
}

struct GraphEdge {
    let u: Int
    let v: Int
    let length: Double
    let limit: Int
    let source: String
    let name: String
    let roadClass: Int
    let dirMask: Int
    let flags: Int
}

struct AdjacentEdge {
    let to: Int
    let edge: Int
    let dirBit: Int
}

/// Compact traffic graph loaded from the bundled traffic_data.json resource.
/// Daniel Island comes from the audited city extract; the rest of Charleston
/// comes from city inventory records matched to OpenStreetMap road approaches.
final class TrafficData: @unchecked Sendable {
    static let shared = TrafficData.load()

    let generated: String
    let sources: [String]
    let names: [String]
    let nodeLat: [Double]
    let nodeLon: [Double]
    let edges: [GraphEdge]
    let adjacency: [[AdjacentEdge]]
    let stopByEdge: [Int64: String]
    let signals: [TrafficSignalRecord]
    let signalByNode: [Int: Int]
    let presets: [TripPreset]

    static let flagRoundabout = 1
    static let flagSchool = 2
    static let flagHump = 4

    var isLoaded: Bool { !edges.isEmpty }

    static func load() -> TrafficData {
        guard let url = Bundle.main.url(forResource: "traffic_data", withExtension: "json"),
              let raw = try? Data(contentsOf: url),
              let dataset = try? JSONDecoder().decode(TrafficDataset.self, from: raw) else {
            return TrafficData(empty: ())
        }
        return TrafficData(dataset: dataset)
    }

    private init(empty: ()) {
        generated = ""
        sources = []
        names = []
        nodeLat = []
        nodeLon = []
        edges = []
        adjacency = []
        stopByEdge = [:]
        signals = []
        signalByNode = [:]
        presets = []
    }

    private init(dataset: TrafficDataset) {
        generated = dataset.generated
        sources = dataset.sources
        names = dataset.names
        nodeLat = dataset.nodes.map { $0.count > 0 ? $0[0] : 0 }
        nodeLon = dataset.nodes.map { $0.count > 1 ? $0[1] : 0 }

        var parsedEdges: [GraphEdge] = []
        parsedEdges.reserveCapacity(dataset.edges.count)
        var adj = Array(repeating: [AdjacentEdge](), count: dataset.nodes.count)
        for row in dataset.edges where row.count >= 9 {
            let u = Int(row[0])
            let v = Int(row[1])
            let sourceIndex = Int(row[4])
            let nameIndex = Int(row[5])
            let edge = GraphEdge(
                u: u,
                v: v,
                length: row[2],
                limit: max(5, Int(row[3])),
                source: sourceIndex < dataset.sources.count ? dataset.sources[sourceIndex] : "default",
                name: nameIndex >= 0 && nameIndex < dataset.names.count ? dataset.names[nameIndex] : "",
                roadClass: Int(row[6]),
                dirMask: Int(row[7]),
                flags: Int(row[8])
            )
            let idx = parsedEdges.count
            parsedEdges.append(edge)
            guard u >= 0, u < adj.count, v >= 0, v < adj.count else { continue }
            if edge.dirMask & 1 != 0 { adj[u].append(AdjacentEdge(to: v, edge: idx, dirBit: 1)) }
            if edge.dirMask & 2 != 0 { adj[v].append(AdjacentEdge(to: u, edge: idx, dirBit: 2)) }
        }
        edges = parsedEdges
        adjacency = adj

        var stops: [Int64: String] = [:]
        for rule in dataset.stopRules where rule.count >= 4 {
            let edgeIndex = rule[0]
            let dirBit = rule[1]
            let labelIndex = rule[3]
            let key = Int64(edgeIndex) * 2 + Int64(dirBit == 2 ? 1 : 0)
            let label = labelIndex >= 0 && labelIndex < dataset.stopLabels.count ? dataset.stopLabels[labelIndex] : "Stop sign"
            if stops[key] == nil { stops[key] = label }
        }
        stopByEdge = stops
        signals = dataset.signals

        var sigByNode: [Int: Int] = [:]
        for (index, signal) in dataset.signals.enumerated() {
            for node in signal.nodes { sigByNode[node] = index }
        }
        signalByNode = sigByNode
        presets = dataset.presets
    }

    func coordinate(_ nodeIndex: Int) -> CLLocationCoordinate2D {
        guard nodeIndex >= 0, nodeIndex < nodeLat.count else {
            return CLLocationCoordinate2D(latitude: 0, longitude: 0)
        }
        return CLLocationCoordinate2D(latitude: nodeLat[nodeIndex], longitude: nodeLon[nodeIndex])
    }

    func stopLabel(edgeIndex: Int, dirBit: Int) -> String? {
        stopByEdge[Int64(edgeIndex) * 2 + Int64(dirBit == 2 ? 1 : 0)]
    }
}

enum GeoMath {
    static let metersPerDegreeLat = 111_320.0

    static func metersBetween(_ aLat: Double, _ aLon: Double, _ bLat: Double, _ bLon: Double) -> Double {
        let dLat = (bLat - aLat) * metersPerDegreeLat
        let dLon = (bLon - aLon) * metersPerDegreeLat * cos((aLat + bLat) * 0.5 * .pi / 180)
        return (dLat * dLat + dLon * dLon).squareRoot()
    }

    static func bearing(_ aLat: Double, _ aLon: Double, _ bLat: Double, _ bLon: Double) -> Double {
        let k = cos(aLat * .pi / 180)
        let dx = (bLon - aLon) * k
        let dy = bLat - aLat
        let deg = atan2(dx, dy) * 180 / .pi
        return (deg + 360).truncatingRemainder(dividingBy: 360)
    }

    static func angleDifference(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return d > 180 ? 360 - d : d
    }

    static func offsetCoordinate(lat: Double, lon: Double, eastMeters: Double, northMeters: Double) -> CLLocationCoordinate2D {
        let dLat = northMeters / metersPerDegreeLat
        let dLon = eastMeters / (metersPerDegreeLat * max(0.1, cos(lat * .pi / 180)))
        return CLLocationCoordinate2D(latitude: lat + dLat, longitude: lon + dLon)
    }
}
