import CoreLocation
import Foundation

/// Plans legal road routes through the bundled Charleston traffic graph.
/// One-way edges, no U-turns, turn costs, a road-name change cost (stay on the
/// same road instead of zigzagging), and high cost for alleys/service lanes.
enum RoutePlanner {
    private static let classWeight: [Double] = [0.80, 0.95, 1.35, 2.40]

    static func nearestNode(latitude: Double, longitude: Double, data: TrafficData) -> Int {
        var best = 0
        var bestD = Double.greatestFiniteMagnitude
        let kx = cos(latitude * .pi / 180)
        for i in 0..<data.nodeLat.count {
            let dLat = data.nodeLat[i] - latitude
            let dLon = (data.nodeLon[i] - longitude) * kx
            let d = dLat * dLat + dLon * dLon
            if d < bestD {
                bestD = d
                best = i
            }
        }
        return best
    }

    static func plan(points: [RoutePoint], data: TrafficData) -> RoutePlan? {
        guard points.count >= 2, data.isLoaded else { return nil }
        let snapped = points.map { nearestNode(latitude: $0.latitude, longitude: $0.longitude, data: data) }
        var raw: [(edge: Int, dirBit: Int, from: Int, to: Int)] = []
        for i in 0..<(snapped.count - 1) {
            if snapped[i] == snapped[i + 1] { continue }
            guard let leg = route(from: snapped[i], to: snapped[i + 1], data: data) else { return nil }
            raw.append(contentsOf: leg)
        }
        guard !raw.isEmpty else { return nil }

        var steps: [RouteStep] = []
        steps.reserveCapacity(raw.count)
        var cum = 0.0
        var prevBearing: Double?
        var lastSignal: Int?
        var lastSignalAt = -999.0

        for item in raw {
            let edge = data.edges[item.edge]
            let a = data.coordinate(item.from)
            let b = data.coordinate(item.to)
            let heading = GeoMath.bearing(a.latitude, a.longitude, b.latitude, b.longitude)
            var turn = 0.0
            if let prev = prevBearing {
                turn = GeoMath.angleDifference(prev, heading)
            }
            prevBearing = heading

            var stopLabel = data.stopLabel(edgeIndex: item.edge, dirBit: item.dirBit)
            var signal = data.signalByNode[item.to]
            if let s = signal, let last = lastSignal, s == last, cum - lastSignalAt < 200 {
                signal = nil
            }
            if signal != nil { stopLabel = nil }

            let step = RouteStep(
                edgeIndex: item.edge,
                dirBit: item.dirBit,
                fromNode: item.from,
                toNode: item.to,
                startLat: a.latitude,
                startLon: a.longitude,
                endLat: b.latitude,
                endLon: b.longitude,
                length: edge.length,
                limitMph: edge.limit,
                name: edge.name,
                roadClass: edge.roadClass,
                flags: edge.flags,
                turnDegrees: turn,
                stopLabel: stopLabel,
                signalIndex: signal
            )
            steps.append(step)
            cum += edge.length
            if let s = signal {
                lastSignal = s
                lastSignalAt = cum
            }
        }

        var polyline: [CLLocationCoordinate2D] = []
        polyline.reserveCapacity(steps.count + 1)
        if let first = steps.first {
            polyline.append(CLLocationCoordinate2D(latitude: first.startLat, longitude: first.startLon))
        }
        for step in steps {
            polyline.append(CLLocationCoordinate2D(latitude: step.endLat, longitude: step.endLon))
        }

        var events: [PlannedEvent] = []
        var distance = 0.0
        var seenSignals = Set<Int>()
        for step in steps {
            distance += step.length
            if let label = step.stopLabel {
                events.append(PlannedEvent(kind: "stop", title: label, latitude: step.endLat, longitude: step.endLon, distance: distance))
            }
            if let s = step.signalIndex, !seenSignals.contains(s) {
                seenSignals.insert(s)
                let record = data.signals[s]
                events.append(PlannedEvent(kind: "signal", title: record.title, latitude: record.lat, longitude: record.lon, distance: distance))
            }
        }
        return RoutePlan(steps: steps, totalLength: cum, polyline: polyline, events: events)
    }

    // MARK: - Dijkstra with turn, name-change and U-turn rules

    private struct HeapItem {
        let cost: Double
        let key: Int64
    }

    private struct MinHeap {
        private var items: [HeapItem] = []

        var isEmpty: Bool { items.isEmpty }

        mutating func push(_ item: HeapItem) {
            items.append(item)
            var i = items.count - 1
            while i > 0 {
                let p = (i - 1) / 2
                if items[p].cost <= items[i].cost { break }
                items.swapAt(p, i)
                i = p
            }
        }

        mutating func pop() -> HeapItem? {
            guard !items.isEmpty else { return nil }
            let top = items[0]
            let last = items.removeLast()
            if !items.isEmpty {
                items[0] = last
                var i = 0
                let n = items.count
                while true {
                    let l = 2 * i + 1
                    let r = l + 1
                    var smallest = i
                    if l < n, items[l].cost < items[smallest].cost { smallest = l }
                    if r < n, items[r].cost < items[smallest].cost { smallest = r }
                    if smallest == i { break }
                    items.swapAt(i, smallest)
                    i = smallest
                }
            }
            return top
        }
    }

    private static func route(from start: Int, to goal: Int, data: TrafficData) -> [(edge: Int, dirBit: Int, from: Int, to: Int)]? {
        if start == goal { return [] }
        let edgeCount = Int64(data.edges.count)
        var dist: [Int64: Double] = [:]
        var parent: [Int64: Int64] = [:]
        var heap = MinHeap()

        func makeKey(node: Int, edge: Int, dirBit: Int) -> Int64 {
            ((Int64(node) * edgeCount + Int64(edge)) * 2) + Int64(dirBit - 1)
        }

        for first in data.adjacency[start] {
            let edge = data.edges[first.edge]
            let w = classWeight[min(edge.roadClass, 3)] * edge.length
            let key = makeKey(node: first.to, edge: first.edge, dirBit: first.dirBit)
            if w < dist[key, default: .greatestFiniteMagnitude] {
                dist[key] = w
                parent[key] = -1
                heap.push(HeapItem(cost: w, key: key))
            }
        }

        var bestKey: Int64?
        while let item = heap.pop() {
            if item.cost > dist[item.key, default: .greatestFiniteMagnitude] + 1e-9 { continue }
            let dirBit = Int(item.key % 2) + 1
            let rest = item.key / 2
            let edgeIndex = Int(rest % edgeCount)
            let node = Int(rest / edgeCount)
            if node == goal {
                bestKey = item.key
                break
            }
            let prevEdge = data.edges[edgeIndex]
            for next in data.adjacency[node] {
                if next.edge == edgeIndex { continue } // no U-turn back down the same edge
                let edge = data.edges[next.edge]
                var cost = item.cost + classWeight[min(edge.roadClass, 3)] * edge.length

                let prevFrom: Int = (dirBit == 1) ? prevEdge.u : prevEdge.v
                let a = data.coordinate(prevFrom)
                let b = data.coordinate(node)
                let c = data.coordinate(next.to)
                let h1 = GeoMath.bearing(a.latitude, a.longitude, b.latitude, b.longitude)
                let h2 = GeoMath.bearing(b.latitude, b.longitude, c.latitude, c.longitude)
                let turn = GeoMath.angleDifference(h1, h2)
                if turn > 150 { continue } // U-turn at an intersection
                if turn > 100 { cost += 32 }
                else if turn > 45 { cost += 14 }
                else if turn > 20 { cost += 4 }
                if !edge.name.isEmpty, !prevEdge.name.isEmpty, edge.name != prevEdge.name {
                    cost += 18 // stay on the same named road when reasonable
                }
                let key = makeKey(node: next.to, edge: next.edge, dirBit: next.dirBit)
                if cost < dist[key, default: .greatestFiniteMagnitude] - 1e-9 {
                    dist[key] = cost
                    parent[key] = item.key
                    heap.push(HeapItem(cost: cost, key: key))
                }
            }
        }

        guard var key = bestKey else { return nil }
        var result: [(edge: Int, dirBit: Int, from: Int, to: Int)] = []
        while key >= 0 {
            let dirBit = Int(key % 2) + 1
            let rest = key / 2
            let edgeIndex = Int(rest % edgeCount)
            let edge = data.edges[edgeIndex]
            let from = dirBit == 1 ? edge.u : edge.v
            let to = dirBit == 1 ? edge.v : edge.u
            result.append((edgeIndex, dirBit, from, to))
            key = parent[key] ?? -1
        }
        result.reverse()
        return result
    }
}
