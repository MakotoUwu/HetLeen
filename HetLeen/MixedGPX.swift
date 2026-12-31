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
                let walk = try Track(segments:path.segments)
                let draft: TripStop
                if let anchor = path.anchor,
                   let saved = trip.stops.first(where:{ abs($0.meters - anchor) < 0.01 }),
                   trip.track.at(saved.meters).meters(to:walk.points[0]) <= 150 {
                    // An explicit stop selected in the editor takes precedence
                    // over the nearest pass on an out-and-back or closed loop.
                    draft = try attaching(walk, to:saved)
                } else {
                    draft = try trip.proposedWalk(walk, name:path.name)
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
