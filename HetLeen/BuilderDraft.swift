import Foundation

struct BuilderPin: Hashable, Sendable {
    let stop: Int
    var via: Int? = nil
}

/// An active walk is attached to a bike waypoint, not just its coordinate.
/// Two visits to a crossing can therefore have independent walks.
struct BuilderDraft: Equatable, Sendable {
    struct Stop: Equatable, Sendable {
        var bike: Int
        var walk = [Int]()
    }
    var stops = [Stop]()
    var activeWalk: Int?
    var preference = BuilderPreference.quiet

    mutating func place(_ point: Geo, graph: BuilderGraph, replacing pin: BuilderPin? = nil) throws {
        if let pin {
            guard stops.indices.contains(pin.stop) else { throw BuilderIssue.outside }
            if let index = pin.via {
                guard stops[pin.stop].walk.indices.contains(index) else { throw BuilderIssue.outside }
                stops[pin.stop].walk[index] = try graph.snap(point,mode:.walk)
            } else {
                let node = try graph.snap(point,mode:.bike)
                if !stops[pin.stop].walk.isEmpty && !graph.walkable(node) { throw BuilderIssue.noWalk }
                stops[pin.stop].bike = node
            }
        } else if let activeWalk {
            guard stops[activeWalk].walk.count < 98 else { throw TripIssue.tooManyStops }
            stops[activeWalk].walk.append(try graph.snap(point,mode:.walk))
        } else {
            guard stops.count < 100 else { throw TripIssue.tooManyStops }
            stops.append(Stop(bike:try graph.snap(point,mode:.bike)))
        }
    }

    mutating func remove(_ pin: BuilderPin) {
        guard stops.indices.contains(pin.stop) else { return }
        if let i = pin.via {
            guard stops[pin.stop].walk.indices.contains(i) else { return }
            stops[pin.stop].walk.remove(at:i)
        } else {
            stops.remove(at:pin.stop)
            activeWalk = nil
        }
    }

    func title(at i: Int, graph: BuilderGraph) -> String {
        let location = graph.point(stops[i].bike)
        if location.meters(to:Geo(51.1670832,3.573504)) < 85 { return "Het Leen" }
        let street = graph.name(stops[i].bike)
        if !street.isEmpty { return String(street.prefix(100)) }
        if !stops[i].walk.isEmpty { return t("Walk break","Прогулянка") + " \(i+1)" }
        if i == 0 { return t("Start","Старт") }
        if i == stops.count-1 { return t("Finish","Фініш") }
        return t("Stop","Зупинка") + " \(i+1)"
    }
}

/// Keep just the last draft's legs. Moving a marker recalculates only the
/// adjacent paths. Commit only after all paths form a valid trip.
struct BuilderResult: Sendable {
    private struct Leg: Hashable {
        let from, to: Int
        let mode: BuilderGraph.Mode
        let preference: BuilderPreference
    }
    private var legs = [Leg:[Geo]]()
    private(set) var trip: Trip?
    private(set) var walks = [Int:Track]()
    var walkDistance: Double { walks.values.reduce(0) { $0 + $1.length } }

    init() {}

    init(_ draft: BuilderDraft, graph: BuilderGraph, title: String, previous: BuilderResult) throws {
        func route(_ ids: [Int], mode: BuilderGraph.Mode) throws -> (Track, [Double]) {
            var path = [graph.point(ids[0])]
            var stops = [0]
            for (a,b) in zip(ids,ids.dropFirst()) {
                let leg = Leg(from:a,to:b,mode:mode,preference:draft.preference)
                let segment = try previous.legs[leg] ?? graph.route(from:a,to:b,mode:mode,preference:draft.preference)
                legs[leg] = segment
                guard path.count + segment.count - 1 <= 60_000 else { throw TripIssue.size }
                path.append(contentsOf:segment.dropFirst())
                stops.append(path.count-1)
            }
            let track = try Track(points:path)
            return (track, stops.map { track.chain[$0] })
        }
        for stop in draft.stops {
            guard graph.contains(node:stop.bike), stop.walk.allSatisfy(graph.contains(node:)) else {
                throw BuilderIssue.outside
            }
        }
        for (i,stop) in draft.stops.enumerated() where !stop.walk.isEmpty {
            guard graph.walkable(stop.bike) else { throw BuilderIssue.noWalk }
            walks[i] = try route([stop.bike] + stop.walk + [stop.bike],mode:.walk).0
        }
        guard draft.stops.count > 1 else { return }
        let (bike, meters) = try route(draft.stops.map(\.bike),mode:.bike)
        var stops = [TripStop]()
        for i in draft.stops.indices {
            let minutes = walks[i].map { Int(ceil($0.length / 75)) } ?? 0
            guard minutes <= 720 else { throw TripIssue.size }
            stops.append(TripStop(title:draft.title(at:i,graph:graph),meters:meters[i],minutes:minutes,walk:walks[i]))
        }
        trip = try Trip(title:title,track:bike,stops:stops)
    }
}
