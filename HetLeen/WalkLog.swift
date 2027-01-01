import Foundation

// A workout can contain many walks. Only the active walk appears on the live
// map, while the walking GPX keeps every leg and timestamp in its own segment.
struct WalkLog: Codable, Equatable, Sendable {
    private(set) var start: Int?
    private(set) var turnaround: Int?
    private(set) var total = 0.0
    private(set) var distance = 0.0
    private var needsAnchor = true
    var samples: [Sample] = []

    mutating func begin(at point: Geo?, time: Date?) {
        end()
        start = samples.count
        if let point, let time {
            _ = record(point, at: time, accuracy: 0, speed: -1)
        }
    }

    mutating func end() {
        start = nil
        turnaround = nil
        distance = 0
        gap()
    }

    mutating func gap() { needsAnchor = true }

    mutating func record(_ point: Geo, at date: Date, accuracy: Double, speed: Double) -> Bool {
        guard start != nil, (0...25).contains(accuracy), date > (samples.last?.time ?? .distantPast) else {
            return false
        }
        var separate = true
        if !needsAnchor, let last = samples.last {
            let seconds = date.timeIntervalSince(last.time)
            let meters = last.point.meters(to: point)
            // Ignore stationary jitter and implausible leaps. A long interval
            // without a reliable position must not produce a fictitious path.
            guard meters > max(3, accuracy * 0.8) else { return false }
            if seconds <= 35 {
                guard meters <= max(9, seconds * 4.5), speed < 0 || speed >= 0.25 else { return false }
                distance += meters
                total += meters
                separate = false
            }
        }
        samples.append(Sample(point: point, time: date, elevation: nil, newSegment: separate))
        needsAnchor = false
        return true
    }

    // Freeze the outbound geometry. A detour on the return leg is still
    // recorded, but it won't keep moving the route back to the bike.
    mutating func setReturning(_ enabled: Bool) {
        turnaround = enabled ? (turnaround ?? samples.count) : nil
    }

    func segments(returning: Bool) -> [[Geo]] {
        guard let start, samples.indices.contains(start) else { return [] }
        let limit = returning ? (turnaround ?? 0) : samples.count
        guard limit > start, limit <= samples.count else { return [] }
        var lines = [[Geo]]()
        for fix in samples[start..<limit] {
            if fix.newSegment || lines.isEmpty { lines.append([]) }
            lines[lines.count-1].append(fix.point)
        }
        return returning ? lines.reversed().map { Array($0.reversed()) } : lines
    }
}

extension Ride {
    var walkDistance: Double { workout.walks?.distance ?? 0 }
    var retracing: Bool { workout.walks?.turnaround != nil }
    var walkSegments: [[Geo]] { workout.walks?.segments(returning: false) ?? [] }
    var returnSegments: [[Geo]] { workout.walks?.segments(returning: true) ?? [] }
    var trailVersion: Int {
        let count = workout.walks?.samples.count ?? 0
        return retracing ? -count - 1 : count
    }
    var bikeDistance: Double? {
        guard let bike, let position, !stale else { return nil }
        return position.meters(to: bike)
    }
    var nearBike: Bool { (bikeDistance ?? .infinity) <= 20 }

    func retrace() {
        guard mode == .walking else { return }
        guard bike != nil else { panel = .parking; return }
        workout.walks?.setReturning(true)
        panel = nil
        tab = 0
        overview()
        persist()
    }

    func stopRetracing() {
        guard mode == .walking, retracing else { return }
        workout.walks?.setReturning(false)
        overview()
        persist()
    }
}
