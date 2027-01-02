import Foundation

struct RideBreak: Identifiable, Codable, Equatable, Sendable {
    let id: Int
    let start: Date
    let end: Date
    let point: Geo
    var name: String?
    var duration: TimeInterval { end.timeIntervalSince(start) }
}

/// Observes cycling fixes, including those suppressed by the moving-distance
/// filter. Recording and elapsed time continue throughout a break.
struct BreakLog: Codable, Equatable, Sendable {
    static let minimumDuration: TimeInterval = 90
    private static let maximumGap: TimeInterval = 45

    private struct Cluster: Codable, Equatable, Sendable {
        let start: Date
        let anchor: Geo
        let accuracy: Double
        var last: Date
        var center: Geo
        var count = 1

        func accepts(_ point: Geo, at date: Date, accuracy: Double) -> Bool {
            // Keep a fixed anchor so that even a very slow walk cannot move
            // the window along the route indefinitely when speed is unknown.
            let radius = min(18, max(10, (self.accuracy + accuracy) * 0.75))
            return date.timeIntervalSince(last) <= BreakLog.maximumGap &&
                   point.meters(to:anchor) <= radius
        }
    }

    private var completed: [RideBreak] = []
    private var candidate: Cluster?
    private var latest: Date?

    mutating func observe(_ point: Geo, at date: Date, accuracy: Double, speed: Double) {
        guard date.timeIntervalSinceReferenceDate.isFinite, date > (latest ?? .distantPast),
              (-90...90).contains(point.lat), (-180...180).contains(point.lon),
              (0...25).contains(accuracy), speed.isFinite else { return }
        latest = date
        // Core Location uses negative speed when no speed is available.
        // In that case the fixed-radius test still has to pass.
        guard speed < 0.7 else { end(); return }
        if var cluster = candidate, cluster.accepts(point, at:date, accuracy:accuracy) {
            cluster.count += 1
            cluster.last = date
            cluster.center = cluster.center.interpolate(point, 1 / Double(cluster.count))
            candidate = cluster
        } else {
            end()
            candidate = Cluster(start:date, anchor:point, accuracy:accuracy, last:date, center:point)
        }
    }

    private var confirmed: RideBreak? {
        guard let cluster = candidate,
              cluster.last.timeIntervalSince(cluster.start) >= Self.minimumDuration else { return nil }
        return RideBreak(id:completed.count, start:cluster.start, end:cluster.last,
                         point:cluster.center, name:nil)
    }

    /// Close at the last observed stationary fix. Never stretch a break to
    /// the time of a later unlock, pause, walking leg or GPS reacquisition.
    mutating func end() {
        if let current = confirmed { completed.append(current) }
        candidate = nil
    }

    func breaks(near stops: [Checkpoint]) -> [RideBreak] {
        var result = completed
        if let current = confirmed { result.append(current) }
        for i in result.indices {
            let point = result[i].point
            var limit = 60.0
            for stop in stops {
                let distance = point.meters(to:stop.point)
                if distance < limit {
                    result[i].name = stop.title
                    limit = distance
                }
            }
        }
        return result
    }
}
