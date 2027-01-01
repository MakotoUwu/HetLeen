import Foundation

/// Read only segment start times. The existing GPX parser validates all coordinates,
/// sizes and gaps. A walk always breaks a cycling segment in the recorder.
private final class MemoryTimes: NSObject, XMLParserDelegate {
    private var starts: [Date?] = []
    private var time: String?
    private var inSegment = false
    private let format = ISO8601DateFormatter()

    static func dates(_ data: Data, count: Int) -> [Date]? {
        let reader = MemoryTimes()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = true
        guard parser.parse(), reader.starts.count == count else { return nil }
        let dates = reader.starts.compactMap { $0 }
        guard dates.count == count, dates == dates.sorted() else { return nil }
        return dates
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String:String] = [:]) {
        if name == "trkseg" { starts.append(nil); inSegment = true }
        if name == "time", inSegment, starts[starts.count - 1] == nil { time = "" }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if time != nil { time?.append(string) }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "time", let time, inSegment {
            starts[starts.count - 1] = format.date(from: time.trimmingCharacters(in: .whitespacesAndNewlines))
            self.time = nil
        }
        if name == "trkseg" { inSegment = false; time = nil }
    }
}

struct MemoryReplay: Sendable {
    struct Frame: Sendable {
        var point: Geo
        var bikeMeters: Double
        var walkMeters: Double
        var walking: Bool
    }

    private struct Leg: Sendable {
        var walking: Bool
        var start: Double
        var bikeBefore: Double
        var walkBefore: Double
    }

    let bike: Track
    let walk: Track?
    let stops: [Checkpoint]
    private let legs: [Leg]
    var length: Double { bike.length + (walk?.length ?? 0) }

    init(ride: Data, walking: Data?) throws {
        let bike = try GPX.read(ride)
        let walk = walking.flatMap { try? GPX.readWalking($0) }
        self.bike = bike
        self.walk = walk

        // A recorded fix near a landmark is evidence of passing it. Never
        // interpolate a visit over a gap or claim every planned stop was reached.
        stops = Track.loop.stops.compactMap { stop -> Checkpoint? in
            guard stop.highlight, let i = bike.points.firstIndex(where: { $0.meters(to: stop.point) < 35 }) else {
                return nil
            }
            var reached = stop
            reached.meters = bike.chain[i]
            return reached
        }.sorted { $0.meters < $1.meters }

        var events = [(date: Date, walking: Bool, index: Int)]()
        if let walking, let walk, let bikeDates = MemoryTimes.dates(ride, count: bike.segments.count),
           let walkDates = MemoryTimes.dates(walking, count: walk.segments.count) {
            for (i, date) in bikeDates.enumerated() { events.append((date, false, i)) }
            for (i, date) in walkDates.enumerated() { events.append((date, true, i)) }
            events.sort { $0.date < $1.date }
        } else {
            // Untimed tracks have no reliable interleaving. Replay each activity in order.
            events = [(.distantPast, false, bike.segments.count - 1)]
            if let walk { events.append((.distantFuture, true, walk.segments.count - 1)) }
        }
        var b = 0.0, w = 0.0, timeline = [Leg]()
        for event in events {
            guard let track = event.walking ? walk : bike else { continue }
            let end: Double
            if event.index + 1 < track.segments.count {
                end = track.chain[track.segmentStarts[event.index + 1]]
            } else {
                end = track.length
            }
            guard end > (event.walking ? w : b) else { continue }
            timeline.append(Leg(walking:event.walking, start:b + w, bikeBefore:b, walkBefore:w))
            if event.walking { w = end } else { b = end }
        }
        legs = timeline
    }

    func frame(_ fraction: Double) -> Frame {
        let meter = min(1, max(0, fraction)) * length
        var low = 0, high = legs.count
        while high - low > 1 {
            let middle = (low + high) / 2
            if legs[middle].start <= meter { low = middle } else { high = middle }
        }
        let leg = legs[low]
        let delta = meter - leg.start
        let b = min(bike.length, leg.bikeBefore + (leg.walking ? 0 : delta))
        let w = min(walk?.length ?? 0, leg.walkBefore + (leg.walking ? delta : 0))
        let point = leg.walking ? (walk?.at(w) ?? bike.at(b)) : bike.at(b)
        return Frame(point:point, bikeMeters:b, walkMeters:w, walking:leg.walking)
    }

    func fraction(at stop: Checkpoint) -> Double {
        let before = legs.last { !$0.walking && $0.bikeBefore <= stop.meters }
        return min(1, max(0, (stop.meters + (before?.walkBefore ?? 0)) / length))
    }
}
