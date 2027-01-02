import Foundation

/// The journal only refers to one saved workout. Reordering or deleting its
/// original route must never move a photo onto a different stop.
struct RideMoment: Identifiable, Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case stop, walk, place, ride }
    let id: Int
    let point: Geo
    let date: Date
    let title: String
    let kind: Kind
    let duration: TimeInterval
    var fraction: Double = 0
}

struct RideSummary: Codable, Equatable, Sendable {
    let moments: [RideMoment]
    let walking: TimeInterval
    var stops: [RideMoment] { moments.filter { $0.kind == .stop } }
    var stopped: TimeInterval { stops.reduce(0) { $0 + $1.duration } }

    init(_ ride: Workout, checkpoints: [Checkpoint]) {
        let breaks = ride.breakLog?.breaks(near:checkpoints) ?? []
        var items = breaks.map { value in
            RideMoment(id:value.id,point:value.point,date:value.start,
                title:value.name ?? t("Stop ","Зупинка ") + String(value.id+1),
                kind:.stop,duration:value.duration)
        }
        let walk = ride.walks?.samples ?? []
        var onFoot = 0.0
        let starts = (ride.walks?.outings ?? [0]).filter { walk.indices.contains($0) }
        for (i,start) in starts.enumerated() {
            let end = i+1 < starts.count ? starts[i+1] : walk.count
            guard start + 1 < end else { continue }
            var seconds = 0.0
            for index in (start+1)..<end where !walk[index].newSegment {
                seconds += max(0,walk[index].time.timeIntervalSince(walk[index-1].time))
            }
            guard seconds > 0 else { continue }
            onFoot += seconds
            let first = walk[start]
            let nearest = checkpoints.min { first.point.meters(to:$0.point) < first.point.meters(to:$1.point) }
            let name = nearest.flatMap { $0.point.meters(to:first.point) < 90 ? $0.title : nil }
            items.append(RideMoment(id:items.count,point:first.point,date:first.time,
                                    title:name ?? t("Walk","Прогулянка"),kind:.walk,duration:seconds))
        }
        walking = onFoot
        // A passed landmark is a useful photo anchor, never a counted rest.
        for point in checkpoints.dropFirst().dropLast() where point.highlight || point.customTitle != nil {
            guard let date = ride.arrived[point.id],
                  !items.contains(where: { $0.point.meters(to:point.point) < 85 &&
                      abs($0.date.timeIntervalSince(date)) < 3600 }) else { continue }
            items.append(RideMoment(id:items.count,point:point.point,date:date,title:point.title,kind:.place,duration:0))
        }
        items.sort { $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date }
        // Advance both traces only once. Seeking by timestamp disambiguates
        // multiple visits to one café and a loop that returns to its start.
        var bikeIndex = 0, walkIndex = 0, travelled = 0.0
        let total = ride.distance + (ride.walks?.total ?? 0)
        func advance(_ samples: [Sample], _ index: inout Int, before date: Date) {
            while index < samples.count && samples[index].time <= date {
                if index > 0 && !samples[index].newSegment {
                    travelled += samples[index-1].point.meters(to:samples[index].point)
                }
                index += 1
            }
        }
        for i in items.indices {
            advance(ride.samples,&bikeIndex,before:items[i].date)
            advance(walk,&walkIndex,before:items[i].date)
            items[i].fraction = min(1,travelled/max(1,total))
        }
        moments = items
    }
}

extension SavedRide {
    // The recorder can save an outing with just a parked GPS anchor and a
    // walking track. That single bike fix is not an exportable cycling route.
    var walkingOnly: Bool { distance <= 1 && (walkingDistance ?? 0) > 1 }

    var rideSummary: RideSummary? {
        recap.flatMap { try? JSONDecoder().decode(RideSummary.self,from:$0) }
    }
}

func recapTime(_ seconds: TimeInterval) -> String {
    let value = max(0,Int(seconds.rounded()))
    if value < 60 { return "\(value)" + t("s"," с") }
    if value < 3600 && value % 60 != 0 { return duration(value/60) + " " + String(value%60) + t("s"," с") }
    return duration(value/60)
}
