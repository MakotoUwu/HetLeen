import Foundation

enum MixedGPXIssue: LocalizedError, Equatable {
    case walkOnly, distant, occupied, ambiguousActivity
    var errorDescription: String? {
        switch self {
        case .walkOnly:
            t("This file only contains walks. Open a cycling route first, then add the walking GPX.",
              "У файлі є лише прогулянки. Спершу відкрийте веломаршрут, тоді додайте пішохідний GPX.")
        case .distant:
            t("The walk starts more than 150 m from the cycling route. Check the files or attach the walk to a stop manually.",
              "Прогулянка починається далі ніж за 150 м від веломаршруту. Перевірте файли або додайте прогулянку до зупинки вручну.")
        case .occupied:
            t("There’s already a walk at this stop. Choose a different stop or edit the existing walk.",
              "На цій зупинці вже є прогулянка. Виберіть іншу зупинку або змініть наявну прогулянку.")
        case .ambiguousActivity:
            t("This GPX mixes walks with an unknown activity. Label each track as cycling or walking, or import separate files.",
              "GPX містить прогулянки та невідомий тип активності. Позначте треки як cycling або walking чи імпортуйте окремі файли.")
        }
    }
}

extension Trip {
    static func fromGPX(_ data: Data, title: String) throws -> Trip {
        do {
            let parts = try GPX.readTrip(data)
            var trip = try Trip(title:title, track:parts.ride)
            for path in parts.walks {
                let draft: TripStop
                // Opposite sides of a GPS gap can be only one floating-point
                // step apart. Match the exact pass before allowing rounding.
                if let anchor = path.anchor,
                   var saved = trip.stops.min(by:{ abs($0.meters-anchor) < abs($1.meters-anchor) }),
                   abs(saved.meters-anchor) < 0.01,
                   let start = path.segments.first?.first,
                   trip.track.at(saved.meters).meters(to:start) <= 150 {
                    // A brief stop can record just a parking fix. Keep that
                    // stop without inventing a trail or losing the day's walks.
                    if path.segments.allSatisfy({ $0.count == 1 }) {
                        guard !saved.isWalk else { throw MixedGPXIssue.occupied }
                        saved.freeWalk = true
                        draft = saved
                    } else {
                        draft = try attaching(Track(segments:path.segments), to:saved)
                    }
                } else {
                    draft = try trip.proposedWalk(Track(segments:path.segments), name:path.name)
                }
                try trip.update(draft)
            }
            return trip
        } catch let error as GPX.Problem {
            switch error {
            case .badTrack: throw TripIssue.route
            case .walkOnly: throw MixedGPXIssue.walkOnly
            case .ambiguousActivity: throw MixedGPXIssue.ambiguousActivity
            case .size: throw TripIssue.size
            case .tooManyStops: throw TripIssue.tooManyStops
            }
        }
    }

    // The user can inspect the proposed stop and change it before committing.
    func proposedWalk(_ walk: Track, name: String) throws -> TripStop {
        let start = walk.points[0]
        let match = track.match(start)
        guard match.offset <= 150 else { throw MixedGPXIssue.distant }
        let meters = track.anchoredDistance(match)
        let closest = stops.filter {
            abs($0.meters - meters) <= 20 && track.at($0.meters).meters(to:match.onLine) <= 20 &&
            track.at($0.meters).meters(to:start) <= 150
        }.min { abs($0.meters - meters) < abs($1.meters - meters) }
        if let closest { return try Self.attaching(walk, to:closest) }
        guard stops.count < 100 else { throw TripIssue.tooManyStops }
        let title = name.trimmingCharacters(in:.whitespacesAndNewlines)
        let stop = TripStop(title:title.isEmpty ? t("Walk","Прогулянка") : String(title.prefix(100)), meters:meters)
        return try Self.attaching(walk, to:stop)
    }

    private static func attaching(_ walk: Track, to original: TripStop) throws -> TripStop {
        guard original.walk == nil else { throw MixedGPXIssue.occupied }
        var stop = original
        stop.walk = walk
        stop.freeWalk = nil
        stop.minutes = max(stop.minutes, min(720, Int(ceil(walk.length / 400)) * 5))
        return stop
    }

    // Other GPX readers can use the standard track type and waypoints.
    // Photos, notes and complete timing belong to the .hetleen document.
    func mixedGPX() -> Data {
        var xml = GPX.header + track.waypointXML(includeDistances:true)
        xml += track.trackXML(title:title, type:"cycling")
        for stop in stops {
            if let walk = stop.walk {
                xml += walk.trackXML(title:stop.title, type:"walking", at:stop.meters)
            }
        }
        return Data((xml + "</gpx>").utf8)
    }
}

// Only used with the two local documents written by Workout.gpx. Preserve
// each trkseg verbatim, including elevation, timestamps and recording gaps.
// External files still go through the normal GPX parser.
enum RecordedGPX {
    private struct Segment {
        let xml: Substring
        let start: Date?
    }

    private static func segments(_ data: Data, count: Int) throws -> [Segment] {
        guard let xml = String(data:data, encoding:.utf8) else { throw TripIssue.document }
        let iso = ISO8601DateFormatter()
        var result = [Segment]()
        var rest = xml[...]
        while let begin = rest.range(of:"<trkseg>") {
            guard let end = rest[begin.upperBound...].range(of:"</trkseg>") else { throw TripIssue.document }
            let body = rest[begin.lowerBound..<end.upperBound]
            var start: Date?
            if let time = body.range(of:"<time>"), let close = body[time.upperBound...].range(of:"</time>") {
                start = iso.date(from:String(body[time.upperBound..<close.lowerBound]))
            }
            result.append(Segment(xml:body, start:start))
            rest = rest[end.upperBound...]
        }
        guard result.count == count else { throw TripIssue.document }
        return result
    }

    static func mixed(bike: Data, walk: Data, title: String) throws -> Data {
        let ride: Track, foot: Track
        do {
            ride = try GPX.read(bike)
            foot = try GPX.readWalking(walk)
        } catch GPX.Problem.size { throw TripIssue.size }
        catch { throw TripIssue.document }
        let cycling = try segments(bike, count:ride.segments.count)
        let walking = try segments(walk, count:foot.segments.count)
        let starts = cycling.compactMap(\.start)
        let timed = starts.count == cycling.count && walking.allSatisfy { $0.start != nil }

        // A resumed ride always starts a new cycling segment. A GPS dropout
        // while on foot only starts another trkseg in the same walking track.
        var groups = [(meters: Double, segments: [Segment])]()
        var nextRide = 0
        for (index, segment) in walking.enumerated() {
            let start = foot.segments[index][0]
            let meters: Double
            if timed, let date = segment.start {
                while nextRide < starts.count, starts[nextRide] <= date { nextRide += 1 }
                let end = nextRide < starts.count ? ride.segmentStarts[nextRide] - 1 : ride.points.count - 1
                let point = max(0,end)
                meters = ride.anchoredDistance(Match(meters:ride.chain[point],offset:0,onLine:ride.points[point]))
            } else {
                meters = groups.last?.meters ?? ride.anchoredDistance(ride.match(start))
            }
            if groups.last?.meters != meters { groups.append((meters,[])) }
            groups[groups.count - 1].segments.append(segment)
        }
        var stops = [Checkpoint]()
        var xml = "<trk><name>\(GPX.escape(title))</name><type>cycling</type>"
        for segment in cycling { xml += segment.xml }
        xml += "</trk>"
        for (i, group) in groups.enumerated() {
            let name = t("Walk","Прогулянка") + (groups.count > 1 ? " \(i+1)" : "")
            stops.append(Checkpoint(id:i,number:i+1,point:ride.at(group.meters),meters:group.meters,customTitle:name))
            xml += "<trk><name>\(name)</name><type>walking</type>" + GPX.distanceExtension(group.meters)
            for segment in group.segments { xml += segment.xml }
            xml += "</trk>"
        }
        let waypoints = ride.replacingStops(stops).waypointXML(includeDistances:true)
        return Data((GPX.header + waypoints + xml + "</gpx>").utf8)
    }
}
