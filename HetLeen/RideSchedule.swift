import Foundation

extension Workout {
    /// Use the same accepted distances and moving seconds as the bike computer.
    /// Read only a short suffix, including after resuming a saved recording.
    func forecastSpeed(planned: Int) -> Double {
        let initial = Double(planned)
        guard moving > 15, distance > 30, moving.isFinite, distance.isFinite else { return initial }
        var seconds = 0.0, metres = 0.0
        for i in samples.indices.dropFirst().suffix(512).reversed() {
            let end = samples[i]
            guard !end.newSegment else { continue }
            let start = samples[i-1]
            let interval = end.time.timeIntervalSince(start.time)
            guard interval > 0, interval <= 25 else { continue }
            let used = min(180 - seconds, interval)
            seconds += used
            metres += start.point.meters(to:end.point) * used / interval
            if seconds >= 180 { break }
        }
        let recent = seconds > 0 ? metres * 3.6 / seconds : average
        // Fade out the saved pace over the first two moving minutes. The
        // longer average takes the edge off short descents and traffic lights.
        let confidence = min(1, (moving - 15) / 105, (distance - 30) / 120)
        let observed = min(50, max(4, 0.75 * recent + 0.25 * average))
        return initial + (observed - initial) * confidence
    }
}

/// All stops in a view share the same clock, route progress and cycling speed.
/// A run never edits the saved plan. Only dates already in Workout are needed
/// to reconstruct its estimates after an interruption.
struct RideSchedule {
    private enum State { case planned, start, arrived, passed, upcoming }
    private struct Row {
        let baseline, eta: Int
        let state: State
    }

    let live: Bool
    let departure, finish: Int
    let speed: Double
    private let learned: Bool
    private let rows: [Row]

    var mapTimes: [Int?] {
        rows.map { $0.state == .upcoming ? $0.eta : nil }
    }

    @MainActor init(_ ride: Ride) {
        let live = ride.active && !ride.previewing
        let record = ride.workout
        let plan = ride.plan
        let trip = ride.trip
        let pace = ride.pace
        let speed = ride.etaSpeed
        let stops = ride.track.stops
        var calendar = Calendar.current
        if trip == nil { calendar.timeZone = TimeZone(identifier:"Europe/Brussels")! }
        let origin = calendar.startOfDay(for:record.started)
        func minute(_ date: Date) -> Int {
            let parts = calendar.dateComponents([.hour,.minute],from:date)
            let days = calendar.isDate(date,inSameDayAs:origin) ? 0 :
                calendar.dateComponents([.day],from:origin,to:calendar.startOfDay(for:date)).day ?? 0
            return days * 1440 + (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
        let departure = live ? minute(record.started) : (trip?.departure ?? plan.departure)
        let progress = live ? ride.progress : 0
        let current = live ? ride.currentStop?.id : nil
        let preserveLunch = live && ride.lunchPendingDuringWalk
        let now = ride.now
        var available = now
        if trip == nil, let access = ride.accessDistance, progress < 50, record.arrived[0] == nil {
            available.addTimeInterval(Double(plan.rideMinutes(access,speed:speed)) * 60)
        }
        var plannedPauses = 0, pendingPauses = 0
        var result = [Row]()
        result.reserveCapacity(stops.count)
        for stop in stops {
            let i = stop.id
            let stay = trip?.stops[i].minutes ?? plan.stop(i)
            let baseline = departure + plan.rideMinutes(stop.meters,speed:Double(pace)) + plannedPauses
            plannedPauses += stay
            if !live {
                result.append(Row(baseline:baseline,eta:baseline,state:.planned))
                continue
            }
            if i == 0 && (trip != nil || (ride.accessDistance == nil && record.arrived[i] == nil)) {
                result.append(Row(baseline:baseline,eta:departure,state:.start))
                if progress <= 45 { available = max(now,record.started.addingTimeInterval(Double(stay)*60)) }
            } else if let actual = record.arrived[i] {
                result.append(Row(baseline:baseline,eta:minute(actual),state:.arrived))
                if current == i {
                    available = max(now,actual.addingTimeInterval(Double(stay)*60))
                    if preserveLunch && i == 12 {
                        available = max(available,now.addingTimeInterval(Double(plan.lunch)*60))
                    }
                }
            } else if stop.meters < progress - 45 {
                result.append(Row(baseline:baseline,eta:baseline,state:.passed))
            } else {
                // Round the combined journey once. Rounding the current clock
                // and the remaining leg separately flips a steady ETA back
                // and forth by a minute twice a minute.
                let elapsed = available.timeIntervalSince(record.started)
                let travel = max(0,stop.meters-progress) * 3.6 / speed
                let offset = ((elapsed + travel) / 60).rounded() + Double(pendingPauses)
                let arrival = max(available,record.started.addingTimeInterval(offset * 60))
                result.append(Row(baseline:baseline,eta:minute(arrival),state:.upcoming))
                pendingPauses += stay
            }
        }
        self.live = live
        self.departure = departure
        self.speed = speed
        learned = live && record.moving > 15 && record.distance > 30
        rows = result
        finish = (result.last?.eta ?? departure) + (trip?.stops.last?.minutes ?? 0)
    }

    var paceLabel: String {
        let value = learned ? String(format:"%.1f",speed) : String(Int(speed))
        return (learned ? t("Based on ","За темпу ") : t("At ","За швидкості ")) + value + t(" km/h"," км/год")
    }

    // A sheet or tab can finish a layout pass as the selected route changes.
    private func row(_ stop: Checkpoint) -> Row {
        guard rows.indices.contains(stop.id) else {
            return Row(baseline:departure,eta:departure,state:.passed)
        }
        return rows[stop.id]
    }
    func baseline(_ stop: Checkpoint) -> Int { row(stop).baseline }
    func eta(_ stop: Checkpoint) -> Int { row(stop).eta }
    func passed(_ stop: Checkpoint) -> Bool { row(stop).state == .passed }
    func time(_ stop: Checkpoint) -> String { passed(stop) ? "—" : clock(eta(stop)) }
    func relative(_ stop: Checkpoint) -> String {
        stop.id == 0 ? t("Start","Старт") : "+" + duration(baseline(stop)-departure)
    }
    func status(_ stop: Checkpoint) -> String {
        switch row(stop).state {
        case .planned: t("Planned","План")
        case .start: t("Start","Старт")
        case .arrived: t("Arrived","Прибули")
        case .passed: t("Passed","Позаду")
        case .upcoming: t("ETA","Прогноз")
        }
    }
}
