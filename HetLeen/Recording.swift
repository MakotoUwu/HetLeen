import Foundation
import CoreLocation
import SwiftData
import SwiftUI
import Synchronization
import UserNotifications

struct Sample: Codable, Sendable, Equatable {
    var point: Geo
    var time: Date
    var elevation: Double?
    var newSegment: Bool
}

struct Workout: Codable, Sendable, Equatable {
    var started = Date()
    var samples: [Sample] = []
    var distance = 0.0, moving = 0.0, gain = 0.0, progress = 0.0
    var arrived: [Int:Date] = [:]
    var parking: Geo?
    var parkingAccuracy: Double?
    var walks: WalkLog?
    var breakLog: BreakLog?
    // Also survives a brief rollback if Resume ride is undone.
    var lastMilestoneKM: Int?
    // Optional for drafts written before saved-walk reminders were introduced.
    var startedWalks: Set<Int>?
    var canSave: Bool { distance > 1 || (walks?.total ?? 0) > 1 }
    var referenceAltitude: Double?
    var previous: Sample?
    var average: Double { moving > 0 ? distance * 3.6 / moving : 0 }
    mutating func gap() { previous = nil; referenceAltitude = nil }

    // Keep an anchor until movement is large enough to distinguish it from GPS drift.
    mutating func record(_ point: Geo, at date: Date, accuracy: Double, speed: Double,
                         elevation: Double?) {
        guard (0...35).contains(accuracy), CLLocationCoordinate2DIsValid(point.cl),
              speed.isFinite, elevation?.isFinite != false,
              date > (samples.last?.time ?? .distantPast) else { return }
        var segment = true
        if let prev = previous {
            let delta = date.timeIntervalSince(prev.time), d = point.meters(to: prev.point)
            guard delta > 0 else { return }
            if delta <= 25 {
                guard d <= max(12, delta * 19), d > max(4, min(16, accuracy*0.9)),
                      speed < 0 ? d/delta >= 0.7 : speed >= 0.7 else { return }
                moving += delta
                distance += d
                segment = false
            }
        }
        if segment { referenceAltitude = nil }
        if let elevation {
            if let ref = referenceAltitude {
                if abs(elevation - ref) >= 4 {
                    gain += max(0, elevation-ref)
                    referenceAltitude = elevation
                }
            } else { referenceAltitude = elevation }
        }
        let sample = Sample(point: point, time: date, elevation: elevation, newSegment: segment)
        previous = sample
        samples.append(sample)
    }
    func gpx(title: String = "Het Leen") -> Data {
        Self.gpx(samples, title: title)
    }
    static func gpx(_ samples: [Sample], title: String, walking: Bool = false) -> Data {
        var xml = GPX.header + "<trk><name>\(GPX.escape(title))</name>"
        if walking { xml += "<type>walking</type>" }
        xml += "<trkseg>"
        let iso = ISO8601DateFormatter()
        for (i,s) in samples.enumerated() {
            if i > 0 && s.newSegment { xml += "</trkseg><trkseg>" }
            xml += "<trkpt lat=\"\(s.point.lat)\" lon=\"\(s.point.lon)\">"
            if let ele = s.elevation { xml += "<ele>\(ele)</ele>" }
            xml += "<time>\(iso.string(from: s.time))</time></trkpt>"
        }
        return Data((xml + "</trkseg></trk></gpx>").utf8)
    }
}

@Model final class SavedRide {
    var date: Date
    var end: Date
    var distance: Double
    var moving: Double
    var gain: Double
    @Attribute(.externalStorage) var recording: Data
    @Attribute(.externalStorage) var walkGPX: Data?
    @Attribute(.externalStorage) var journal: Data?
    var recap: Data?
    var walkingDistance: Double?
    var title: String?
    init(_ ride: Workout, end: Date, title: String? = nil, checkpoints: [Checkpoint] = []) {
        self.title = title
        date = ride.started
        self.end = end
        distance = ride.distance
        moving = ride.moving
        gain = ride.gain
        recording = ride.gpx(title: title ?? "Het Leen")
        recap = try? JSONEncoder().encode(RideSummary(ride,checkpoints:checkpoints))
        if let walks = ride.walks, walks.total > 0 {
            walkingDistance = walks.total
            walkGPX = Workout.gpx(walks.samples, title: (title ?? "Het Leen") + t(" · Walks"," · Прогулянки"), walking: true)
        }
    }
    func export() throws -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Ride-\(Int(date.timeIntervalSince1970)).gpx")
        try recording.write(to: file, options: .atomic)
        return file
    }
}

enum Panel: Identifiable, Equatable {
    case sights, sight(RouteSight)
    case checkpoint(Int), settings, park, plan, lunch, rental, detail, sources, gps
    case landmark(ParkLandmark), tripStop(Int), parking, maps, meetup, guidanceOptions, nearby
    var id: String {
        if case .sight(let sight) = self { return "sight-\(sight.id)" }
        return String(describing:self)
    }
}

// Save route geometry and photos once at selection time. Recovery writes
// carry only the selected ID and ride state, even on a long custom route.
private struct RideDraft: Codable, Sendable, Equatable {
    var workout: Workout
    var tripID: UUID?
    var walking: Bool
    var walkStopID: Int?
    var visited: Set<Int>

    // Samples are append-only and time-ordered. Comparing the final sample
    // and metadata avoids retaining or rescanning the full ride on every fix.
    var signature: RideDraft {
        var value = self
        value.workout.samples = Array(workout.samples.suffix(1))
        if let walks = workout.walks { value.workout.walks?.samples = Array(walks.samples.suffix(1)) }
        return value
    }

    func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

// The full draft is the checkpoint. Between checkpoints append just the
// accepted walking fix, even if the preceding ride is several hours long.
private struct WalkAppend: Codable, Sendable {
    let rideStart: Date
    let index: Int
    let sample: Sample

    static func recover(_ workout: inout Workout, from file: URL) {
        guard var log = workout.walks, log.start != nil,
              let bytes = try? Data(contentsOf: file,options:.mappedIfSafe) else { return }
        let decoder = JSONDecoder()
        for line in bytes.split(separator:10) {
            guard let next = try? decoder.decode(Self.self,from:line),
                  next.rideStart == workout.started, next.index == log.samples.count,
                  CLLocationCoordinate2DIsValid(next.sample.point.cl) else { break }
            if next.sample.newSegment { log.gap() }
            guard log.record(next.sample.point,at:next.sample.time,accuracy:0,speed:-1) else { break }
        }
        workout.walks = log
    }
}

private final class DraftWriter: Sendable {
    let queue = DispatchQueue(label: "HetLeen.ride-backups", qos: .utility)
    private let previous = Mutex<RideDraft?>(nil)

    func writeIfNeeded(_ state: RideDraft, to url: URL) throws {
        dispatchPrecondition(condition: .onQueue(queue))
        let signature = state.signature
        guard previous.withLock({ $0 != signature }) else { return }
        try state.save(to: url)
        // Replace the base before deleting the log. If interrupted here, the
        // index check during recovery prevents double-counting the walk.
        let journal = url.appendingPathExtension("walk")
        if FileManager.default.fileExists(atPath:journal.path) {
            try FileManager.default.removeItem(at:journal)
        }
        previous.withLock { $0 = signature }
    }

    func appendWalk(_ state: RideDraft, to url: URL) throws {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let samples = state.workout.walks?.samples, let last = samples.last,
              previous.withLock({ $0?.walking == true && $0?.workout.started == state.workout.started })
        else { return try writeIfNeeded(state,to:url) }
        let fix = WalkAppend(rideStart:state.workout.started,index:samples.count-1,sample:last)
        let file = url.appendingPathExtension("walk")
        do {
            var data = try JSONEncoder().encode(fix)
            data.append(10)
            if FileManager.default.fileExists(atPath:file.path) {
                let handle = try FileHandle(forWritingTo:file)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf:data)
            } else {
                try data.write(to:file,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
            }
        } catch {
            // A failed append must not strand later samples behind a gap.
            previous.withLock { $0 = nil }
            try writeIfNeeded(state,to:url)
        }
    }
}

@Observable @MainActor final class Ride: NSObject, @preconcurrency CLLocationManagerDelegate {
    enum Mode { case idle, preview, live, paused, walking }
    let navigator = Navigator()
    let strategy = RideStrategy()
    var mode = Mode.idle
    var active: Bool { mode != .idle }
    var previewing: Bool { mode == .preview }
    // The saved trip is also used for draft recovery. Opening or closing its
    // map overlay must never change that snapshot or start the GPS recorder.
    private var routeVisible = false
    var browsing: Bool { !active && !walkMap && !routeVisible }
    private(set) var walkMap = false
    var tab = 0
    var panel: Panel?
    var finishedRide: SavedRide?
    var nearbyDestination: WalkNearby.Destination?
    private enum ReversibleAction {
        case skipped(Int)
        case resumed(Workout, Int?, Set<Int>)
    }
    private final class UndoOffer {
        let action: ReversibleAction
        let id = UUID()
        let expires = ContinuousClock.now.advanced(by:.seconds(10))
        // Keep only the brief undo window. The walking filter needs the
        // original uncertainty and speed, even if cycling ignored a fix.
        var fixes: [CLLocation] = []
        init(action: ReversibleAction) { self.action = action }
    }
    private var undoOffer: UndoOffer?
    var undoID: UUID? { undoOffer?.id }
    var undoLabel: String? {
        switch undoOffer?.action {
        case .resumed: t("Ride resumed","Поїздку продовжено")
        case .skipped: t("Stop skipped","Зупинку пропущено")
        case nil: nil
        }
    }

    private func offerUndo(_ action: ReversibleAction) {
        let offer = UndoOffer(action:action)
        undoOffer = offer
        let id = offer.id, expires = offer.expires
        Task { [weak self] in
            try? await ContinuousClock().sleep(until:expires)
            if self?.undoOffer?.id == id { self?.undoOffer = nil }
        }
    }

    func skipDiscovery(_ id:Int) {
        guard walkAhead?.walk.stop.id == id || upcomingDiscovery?.id == id,
              navigator.dismissed.insert(id).inserted else { return }
        if inspectedWalkID == id { recenterRide() }
        offerUndo(.skipped(id))
    }

    func undoLastAction() {
        guard let offer = undoOffer else { return }
        undoOffer = nil
        guard ContinuousClock.now < offer.expires else { return }
        switch offer.action {
        case .skipped(let id):
            navigator.dismissed.remove(id)
        case .resumed(let prior,let stop,let visits):
            guard mode == .live, prior.started == workout.started else { return }
            // Keep valid fixes from the brief accidental bike segment as
            // walking points. Restore the original cycling totals and pin.
            var restored = prior
            restored.lastMilestoneKM = workout.lastMilestoneKM
            for fix in offer.fixes {
                let point = Geo(fix.coordinate.latitude, fix.coordinate.longitude)
                _ = restored.walks?.record(point,at:fix.timestamp,accuracy:fix.horizontalAccuracy,speed:fix.speed)
            }
            workout = restored
            visited = visits
            deviation = 0
            accessDistance = nil
            navigator.clearRejoin()
            restoredWalking = true
            openWalk(at:stop)
        }
    }
    var message: String?
    var plan = Plan() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(plan), forKey: "plan") }
    }
    private(set) var trip: Trip?
    // Editing a route may change its geometry or stops while preserving its ID.
    private(set) var routeRevision = 0
    private(set) var walkStopID: Int?
    private(set) var restoredWalking = false
    private var visitsKey: String { trip.map { "visits." + $0.id.uuidString } ?? "visits" }
    private var parkingKey: String { trip.map { "standaloneBike." + $0.id.uuidString } ?? "standaloneBike" }
    var visited = Set<Int>() {
        didSet {
            if !simulated {
                if let trip {
                    UserDefaults.standard.set(Self.stopIDs(visited, in: trip), forKey: visitsKey)
                } else {
                    UserDefaults.standard.set(Array(visited), forKey: visitsKey)
                }
            }
        }
    }
    var track: Track { trip?.track ?? .loop }
    var walkTrack: Track? {
        guard let trip else { return walkStopID == 12 ? ParkData.walk : nil }
        guard let id = walkStopID, trip.stops.indices.contains(id) else { return nil }
        return trip.stops[id].walk
    }
    var walkPoint: Geo? {
        guard let id = walkStopID, track.stops.indices.contains(id) else { return nil }
        return track.stops[id].point
    }
    var pace: Int { trip?.pace ?? plan.pace }
    func planned(_ stop: Checkpoint) -> Int { trip?.planned(stop) ?? plan.planned(stop) }
    func stopMinutes(_ index: Int) -> Int {
        guard let trip else { return plan.stop(index) }
        return trip.stops.indices.contains(index) ? trip.stops[index].minutes : 0
    }
    var workout = Workout()
    var position: Geo?
    var heading = 0.0
    var movingCourse: Bool {
        mode == .live && !autoStopped && !stale && speed > 3.6 && hasCourse
    }
    private var hasCourse = false
    var speed = 0.0
    var accuracy = -1.0
    var deviation = 0.0
    var now = Date()
    var lastFix: Date?
    private var rejectedAt: Date?
    var latestFixReliable: Bool { (rejectedAt ?? .distantPast) <= (lastFix ?? .distantPast) }
    var autoStopped = false
    var playing = true
    var previewMeters = 0.0
    // Transient signal only. A restored workout never replays a celebration.
    private(set) var milestoneKM: Int?
    var follow = false
    var northUp = false
    var showTabs = true
    var focusPoint: Geo?
    var inspectedWalkID: Int?
    var resetMap = UUID()
    var denied = false
    var restoring = false
    var imported: Track?
    var importing = false
    var isLocating = false
    var outsideMap = false
    var accessDistance: Double?
    var sharing: URL?
    var progress: Double { previewing ? previewMeters : workout.progress }
    var remaining: Double { max(0,track.length-progress) }
    var offRoute: Bool { deviation > 65 && mode == .live && !walkMap && !stale }
    var stale: Bool {
        guard !previewing else { return false }
        // A one-shot location can outlive the ride timer while the app is idle.
        guard let lastFix else { return true }
        return max(now, Date()).timeIntervalSince(lastFix) > 20
    }
    var next: Checkpoint {
        if mode != .preview && progress < 25 && workout.arrived[0] == nil { return track.stops[0] }
        return nextArrival ?? track.stops.last!
    }
    var nextArrival: Checkpoint? {
        let meters = progress
        let reached = workout.arrived
        let simulated = previewing
        return track.stops.dropFirst().first { $0.meters > meters && (simulated || reached[$0.id] == nil) }
    }
    var actualPosition: Geo? { previewing ? track.at(previewMeters) : position }
    var direction: Double { previewing ? track.bearing(previewMeters) : heading }
    var currentSpeed: Double { previewing ? (playing ? Double(pace) : 0) : speed }
    // Reading these inputs on every access keeps Observation subscribed even
    // on cache hits. Reuse the forecast across the pins, plan and dashboard.
    private struct ScheduleInputs: Equatable {
        let route: Int
        let plan: Plan
        let zone: TimeZone
        let minute: Double
        let started: Date
        let lastSample: Sample?
        let progress, moving, distance: Double
        let arrived: [Int:Date]
        let access: Double?
        let live, lunchPending: Bool
    }
    @ObservationIgnored private var lastSchedule: (ScheduleInputs,RideSchedule)?
    var schedule: RideSchedule {
        let live = active && !previewing
        let key = ScheduleInputs(route:routeRevision,plan:plan,zone:TimeZone.current,
            minute:live ? (now.timeIntervalSince1970 / 60).rounded(.down) : 0,
            started:workout.started,lastSample:workout.samples.last,progress:workout.progress,
            moving:workout.moving,distance:workout.distance,arrived:workout.arrived,
            access:accessDistance,live:live,lunchPending:lunchPendingDuringWalk)
        if let (input,value) = lastSchedule, input == key { return value }
        let value = RideSchedule(self)
        lastSchedule = (key,value)
        return value
    }
    var previewClockID: UUID?
    var etaSpeed: Double {
        active && !previewing ? workout.forecastSpeed(planned:pace) : Double(pace)
    }
    var currentStop: (id: Int, elapsed: TimeInterval)? {
        let arrived = workout.arrived
        guard !arrived.isEmpty else { return nil }
        let meters = progress
        let route = track
        let nearest = route.stops.lazy
            .filter { abs($0.meters - meters) <= 60 && arrived[$0.id] != nil && route.sameLeg(meters,$0.meters) }
            .min { abs($0.meters - meters) < abs($1.meters - meters) }
        guard let nearest, let date = arrived[nearest.id] else { return nil }
        return (nearest.id, max(0, now.timeIntervalSince(date)))
    }
    var stopTime: Double { currentStop?.elapsed ?? 0 }
    func eta(_ stop: Checkpoint) -> Int { schedule.eta(stop) }
    var elapsed: Double { max(0,now.timeIntervalSince(workout.started)) }
    var movingTime: Double { previewing ? progress * 3.6 / Double(pace) : workout.moving }
    var ridden: Double { previewing ? progress : workout.distance }
    var paused: Bool { mode == .paused || (previewing && !playing) }
    var canSaveBike: Bool { position != nil && accuracy > 0 && accuracy <= 35 && !stale && !previewing && latestFixReliable }
    var bike: Geo? { workout.parking }
    var insideArea: Bool { !outsideMap || previewing }
    @ObservationIgnored private let gps = CLLocationManager()
    @ObservationIgnored private var stillSince: Date?
    @ObservationIgnored var recordingSince: Date?
    private static let backupInterval: TimeInterval = 8
    @ObservationIgnored private var lastSaved = Date.distantPast
    @ObservationIgnored private var lastWarned = Date.distantPast
    @ObservationIgnored private var offCount = 0
    @ObservationIgnored private let draft: URL
    @ObservationIgnored private let simulated: Bool
    @ObservationIgnored private let backups = DraftWriter()
    private var selection: URL { draft.appendingPathExtension("trip") }

    init(testFile: URL? = nil) {
        var location = URL.applicationSupportDirectory.appendingPathComponent("InProgress.json")
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-isolatedTrips") {
            location = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        }
        #endif
        draft = testFile ?? location
        simulated = testFile != nil
        super.init()
        if !simulated {
            if let data = UserDefaults.standard.data(forKey: "plan"), let p = try? JSONDecoder().decode(Plan.self, from: data) { plan = p }
            gps.delegate = self
        }
        gps.desiredAccuracy = kCLLocationAccuracyBest
        gps.activityType = .fitness
        gps.distanceFilter = kCLDistanceFilterNone
        gps.pausesLocationUpdatesAutomatically = false
        let decoder = JSONDecoder()
        if FileManager.default.fileExists(atPath: selection.path) {
            do { trip = try decoder.decode(Trip.self, from: Data(contentsOf: selection)) }
            catch { message = t("Could not load the selected trip.", "Не вдалося відкрити вибрану поїздку.") }
        }
        loadParking()
        loadVisits()
        guard FileManager.default.fileExists(atPath: draft.path) else { return }
        do {
            let data = try Data(contentsOf: draft)
            if let saved = try? decoder.decode(RideDraft.self, from: data) {
                guard saved.tripID == trip?.id else { throw GPX.Problem.badTrack }
                workout = saved.workout
                if saved.walking {
                    WalkAppend.recover(&workout,from:draft.appendingPathExtension("walk"))
                }
                walkStopID = saved.walkStopID.flatMap { track.stops.indices.contains($0) ? $0 : nil }
                restoredWalking = saved.walking
                visited = saved.visited
            } else {
                // Early versions stored the workout directly and only offered Het Leen.
                workout = try decoder.decode(Workout.self, from: data)
                trip = nil
                loadVisits()
                visited.formUnion(workout.arrived.keys)
            }
            workout.gap()
            workout.walks?.gap()
            workout.breakLog?.end()
            mode = .paused
            restoring = true
        } catch {
            message = t("Could not restore this ride. Its route or recording is unavailable.",
                        "Не вдалося відновити поїздку. Її маршрут або запис недоступний.")
        }
    }

    // Positions can change when stops are inserted, deleted or moved. Convert
    // legacy positions using the saved plan before an editor changes its order.
    private static func stopIDs(_ positions: Set<Int>, in trip: Trip) -> [String] {
        trip.stops.indices.filter(positions.contains).map { trip.stops[$0].id.uuidString }
    }

    static func migrateVisits(for trip: Trip, defaults: UserDefaults = .standard) {
        let key = "visits." + trip.id.uuidString
        guard let old = defaults.array(forKey:key) as? [Int], !old.isEmpty else { return }
        defaults.set(stopIDs(Set(old), in:trip), forKey:key)
    }

    private func loadVisits() {
        if simulated { visited = []; return }
        if let trip {
            Self.migrateVisits(for:trip)
            let ids = Set(UserDefaults.standard.stringArray(forKey:visitsKey) ?? [])
            visited = Set(trip.stops.indices.filter { ids.contains(trip.stops[$0].id.uuidString) })
        } else {
            visited = Set(UserDefaults.standard.array(forKey: visitsKey) as? [Int] ?? [])
        }
    }

    private func loadParking() {
        workout.parking = nil
        workout.parkingAccuracy = nil
        guard !simulated else { return }
        let defaults = UserDefaults.standard
        if defaults.object(forKey:"parkingByTrip") == nil {
            // The original single pin belonged to the plan selected at upgrade.
            if trip != nil, let old = defaults.array(forKey:"standaloneBike") {
                defaults.set(old, forKey:parkingKey)
                defaults.removeObject(forKey:"standaloneBike")
            }
            defaults.set(true,forKey:"parkingByTrip")
        }
        if let coords = defaults.array(forKey:parkingKey) as? [Double] {
            workout.restoreParking(coords)
        }
    }

    func selectTrip(_ value: Trip?, savedInLibrary: Bool = false) {
        guard !active else { return }
        do {
            if let value {
                try FileManager.default.createDirectory(at: selection.deletingLastPathComponent(), withIntermediateDirectories: true)
                // The library writes immutable files by atomic replacement.
                // Reuse those exact bytes for the recovery snapshot. This saves
                // a second large photo/geometry encode on the UI thread.
                let data: Data
                if savedInLibrary {
                    data = try Data(contentsOf:TripLibrary.url(value.id), options:.mappedIfSafe)
                } else {
                    data = try value.data()
                }
                try data.write(to:selection,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
            } else if FileManager.default.fileExists(atPath: selection.path) {
                try FileManager.default.removeItem(at: selection)
            }
        } catch {
            message = t("Could not save the selected trip.", "Не вдалося зберегти вибрану поїздку.")
            return
        }
        strategy.clear()
        navigator.reset()
        let switching = trip?.id != value?.id
        if let old = trip, let value, old.id == value.id {
            // Editor operations can move a stop to a different position.
            let ids = Set(old.stops.indices.filter { visited.contains($0) }.map { old.stops[$0].id })
            trip = value
            visited = Set(value.stops.indices.filter { ids.contains(value.stops[$0].id) })
        } else {
            trip = value
            loadVisits()
        }
        if switching { previewClockID = nil; loadParking() }
        routeRevision += 1
        restoredWalking = false
        accessDistance = nil
        deviation = 0
        outsideMap = false
        previewMeters = 0
        showRoute()
    }

    func showRoute() {
        guard !active else { return }
        routeVisible = true
        walkMap = false
        walkStopID = nil
        tab = 0
        overview()
    }

    func browseMap() {
        guard !active else { return }
        routeVisible = false
        walkMap = false
        walkStopID = nil
        frame()
    }

    func frame(_ point: Geo? = nil) {
        nearbyDestination = nil
        inspectedWalkID = nil
        focusPoint = point
        follow = false
        resetMap = UUID()
    }
    func showOnMap(_ point: Geo, walk walking: Bool = false) {
        routeVisible = true
        if walking && walkMap {
            panel = nil
            tab = 0
            frame(point)
            return
        }
        // Inspecting a lunch spot must never interrupt a live recording.
        // Only an explicit Walk action switches a recording to walking.
        if walking && (!active || previewing) {
            walk()
            frame(point)
            return
        }
        panel = nil
        tab = 0
        // Looking up a junction while on foot must not restart the bike computer.
        walkMap = mode == .walking
        frame(point)
    }
    func returnToRide() {
        nearbyDestination = nil
        inspectedWalkID = nil
        if previewing { undoOffer = nil }
        if mode == .walking || restoredWalking {
            resumeCycling()
        } else if previewing {
            walkMap = false
            walkStopID = nil
            follow = true
            resetMap = UUID()
        } else {
            walkMap = false
            walkStopID = nil
            overview()
        }
    }
    func overview() { frame() }
    func preview() {
        guard mode == .idle else { return }
        navigator.reset()
        routeVisible = true
        gps.stopUpdatingLocation()
        isLocating = false
        previewMeters = 0
        milestoneKM = nil
        mode = .preview
        walkMap = false
        walkStopID = nil
        tab = 0
        showTabs = false
        playing = true
        follow = true
        resetMap = UUID()
    }
    func advance(_ secs: Double) {
        if previewing && playing && !walkMap {
            let before = previewMeters
            previewMeters = min(track.length,previewMeters+secs*90)
            // Only playback, never directly dragging the preview slider.
            if let km = RideMilestone.crossing(from:before,to:previewMeters,after:milestoneKM) {
                milestoneKM = km
            }
            if remaining < 1 { playing = false }
        }
    }
    func tick() {
        now = Date()
        if mode == .live && stale { speed = 0 }
    }
    func start() {
        guard mode == .idle else { return }
        finishedRide = nil
        milestoneKM = nil
        navigator.reset()
        previewClockID = nil
        let pin = workout.parking
        let pinAccuracy = workout.parkingAccuracy
        workout = Workout()
        workout.parking = pin
        workout.parkingAccuracy = pinAccuracy
        walkStopID = nil
        restoredWalking = false
        offCount = 0
        lastWarned = .distantPast
        deviation = 0
        accessDistance = nil
        visited = []
        walkMap = false
        tab = 0
        showTabs = false
        resume()
    }
    func locate() {
        if simulated { return }
        isLocating = true
        switch gps.authorizationStatus {
        case .notDetermined: gps.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            denied = false
            gps.allowsBackgroundLocationUpdates = mode == .live || mode == .walking
            gps.showsBackgroundLocationIndicator = true
            if mode == .live || mode == .walking { gps.startUpdatingLocation() }
            else { gps.requestLocation() }
        default:
            denied = true
            lastFix = nil
            speed = 0
            accuracy = -1
            isLocating = false
            if mode == .live || mode == .walking { pause() }
            panel = .gps
        }
    }
    func saveParking() {
        guard let pos = position, canSaveBike else { locate(); return }
        setParking(pos,uncertainty:accuracy)
    }

    func setParking(_ point: Geo, uncertainty: Double? = nil) {
        guard CLLocationCoordinate2DIsValid(point.cl), !previewing else { return }
        undoOffer = nil
        workout.parking = point
        workout.parkingAccuracy = uncertainty
        if active { persist() }
        else if !simulated { UserDefaults.standard.set(workout.parkingValues, forKey: parkingKey) }
    }

    // Looking for the bike only changes the map. The rider must explicitly
    // resume cycling before new points count as bike distance again.
    func findBike() {
        guard let bike else { panel = .parking; return }
        routeVisible = true
        panel = nil
        tab = 0
        frame(bike)
    }

    func nearestPlannedWalk(within radius: Double) -> Checkpoint? {
        guard let trip else { return nil }
        let distance = progress
        return trip.track.stops.lazy.filter {
            trip.stops[$0.id].isWalk && abs($0.meters - distance) <= radius &&
            (radius.isInfinite || trip.track.sameLeg(distance,$0.meters))
        }
            .min { abs($0.meters - distance) < abs($1.meters - distance) }
    }

    func walk() {
        if restoredWalking || walkMap {
            openWalk(at: walkStopID)
        } else if trip != nil {
            openWalk(at: nearestPlannedWalk(within:active ? 240 : .infinity)?.id)
        } else {
            openWalk(at: 12)
        }
    }

    // Explicitly parking here is independent of any walks attached to the plan.
    func parkAndExplore() {
        guard mode == .live || mode == .paused else { return }
        if restoredWalking { resume(); return }
        let hasFix = canSaveBike
        if hasFix { workout.parking = position; workout.parkingAccuracy = accuracy }
        openWalk(at: nil)
        if !hasFix && panel == nil { panel = .parking }
    }

    // Showing a path is a camera action. It never parks a bike, resumes
    // a paused workout or starts a second walking log.
    func showWalkRoute(at id:Int) {
        guard let walk = plannedWalk(at:id, includingSkipped:true), walk.path != nil else { return }
        panel = nil
        routeVisible = true
        tab = 0
        if mode == .idle || previewing {
            if previewing { playing = false }
            walkMap = true
            walkStopID = id
        } else if mode == .walking, walkStopID != id {
            walkStopID = id
            persist()
        }
        frame()
        inspectedWalkID = id
    }

    func walk(stopID: Int) {
        guard track.stops.indices.contains(stopID) else { return }
        openWalk(at: stopID)
    }

    private func markWalkStarted(_ stopID:Int) {
        if workout.startedWalks == nil { workout.startedWalks = [] }
        workout.startedWalks?.insert(stopID)
        if workout.arrived[stopID] == nil { workout.arrived[stopID] = now }
        visited.insert(stopID)
    }

    private func openWalk(at stopID: Int?) {
        inspectedWalkID = nil
        undoOffer = nil
        nearbyDestination = nil
        routeVisible = true
        tab = 0
        panel = nil
        walkMap = true
        walkStopID = stopID
        if mode == .live || mode == .paused {
            navigator.suspendGuidance()
            workout.breakLog?.end()
            recordingSince = Date()
            // The walk action is offered up to 60 m from the trailhead. A
            // rider can park just outside the automatic arrival radius.
            if !restoredWalking, let stopID, let stop = plannedWalk(at:stopID)?.stop,
               abs(stop.meters - progress) <= 60, track.sameLeg(progress,stop.meters) {
                markWalkStarted(stopID)
            }
            if !restoredWalking && bike == nil && canSaveBike {
                workout.parking = position
                workout.parkingAccuracy = accuracy
            }
            if workout.walks == nil { workout.walks = WalkLog() }
            if !restoredWalking || workout.walks?.start == nil {
                workout.walks?.begin(at: canSaveBike ? position : nil, time: lastFix)
            }
            mode = .walking
            restoring = false
            restoredWalking = false
            workout.gap()
            speed = 0
            autoStopped = false
            stillSince = nil
            offCount = 0
            persist()
            locate()
        }
        if previewing { playing = false }
        if retracing {
            overview()
        } else if mode == .walking && walkTrack == nil && canSaveBike {
            focusPoint = nil
            follow = true
            resetMap = UUID()
        } else if walkTrack == nil {
            let here = canSaveBike ? position : nil
            let center = mode == .walking ? (bike ?? here ?? walkPoint) : walkPoint
            frame(center ?? track.at(progress))
        } else {
            overview()
        }
        applyPower()
    }

    func pause() {
        if previewing { playing = false; return }
        guard active else { return }
        undoOffer = nil
        nearbyDestination = nil
        restoredWalking = mode == .walking || restoredWalking
        navigator.suspendGuidance()
        mode = .paused
        recordingSince = nil
        workout.breakLog?.end()
        walkMap = false
        speed = 0
        workout.gap()
        workout.walks?.gap()
        gps.stopUpdatingLocation()
        gps.allowsBackgroundLocationUpdates = false
        isLocating = false
        persist()
        applyPower()
    }

    func resume() {
        if restoredWalking { walk() }
        else { resumeCycling() }
    }

    func resumeCycling() {
        inspectedWalkID = nil
        nearbyDestination = nil
        if previewing {
            walkMap = false
            walkStopID = nil
            if remaining < 1 { previewMeters = 0 }
            playing = true
            return
        }
        // The pin has served its purpose. A later walking leg gets its own.
        if mode == .walking || restoredWalking {
            offerUndo(.resumed(workout,walkStopID,visited))
            // A free walk can become a planned one via Show walk. Only
            // consume its reminder after a recorded walk at this stop.
            if walkDistance > 0, let bike, let id = walkStopID,
               let stop = plannedWalk(at:id)?.stop, bike.meters(to:stop.point) <= 35,
               abs(progress - stop.meters) <= 35, track.sameLeg(progress,stop.meters) {
                markWalkStarted(id)
            }
            workout.parking = nil
            workout.parkingAccuracy = nil
            workout.walks?.end()
            if !simulated { UserDefaults.standard.removeObject(forKey: parkingKey) }
        }
        mode = .live
        recordingSince = Date()
        walkMap = false
        walkStopID = nil
        restoring = false
        restoredWalking = false
        autoStopped = false
        stillSince = nil
        offCount = 0
        deviation = 0
        now = Date()
        workout.gap()
        follow = true
        resetMap = UUID()
        locate()
        applyPower()
        persist()
    }
    func finish(context: ModelContext, save: Bool) {
        if !previewing {
            pause()
            if save {
                guard workout.canSave else {
                    message = t("Waiting for a connected GPS track. Resume to keep recording.",
                                "Очікуємо на безперервний трек GPS. Відновіть запис, щоб продовжити.")
                    return
                }
                let end = max(simulated ? now : Date(),workout.started,
                              workout.samples.last?.time ?? .distantPast,workout.walks?.samples.last?.time ?? .distantPast)
                let record = SavedRide(workout, end:end, title:trip?.title, checkpoints:track.stops)
                context.insert(record)
                do { try context.save() } catch {
                    context.rollback()
                    message = t("Could not save your ride. Keep it paused and try again.", "Не вдалося зберегти поїздку. Залиште її на паузі та повторіть.")
                    return
                }
                finishedRide = record
            }
            // pause() already flushed any outstanding periodic writes.
            try? FileManager.default.removeItem(at: draft)
            try? FileManager.default.removeItem(at:draft.appendingPathExtension("walk"))
            if !simulated { UserDefaults.standard.removeObject(forKey: parkingKey) }
            position = nil
            lastFix = nil
            workout = Workout()
            routeVisible = false
            if save { tab = 3 }
        }
        mode = .idle
        milestoneKM = nil
        nearbyDestination = nil
        undoOffer = nil
        strategy.clear()
        navigator.reset()
        restoring = false
        restoredWalking = false
        walkStopID = nil
        accessDistance = nil
        deviation = 0
        autoStopped = false
        walkMap = false
        previewMeters = 0
        showTabs = true
        overview()
        applyPower()
    }
    func applyPower() {
        navigator.applyPower(gps, self)
    }
    private var snapshot: RideDraft {
        RideDraft(workout: workout, tripID: trip?.id, walking: mode == .walking || restoredWalking,
                  walkStopID: walkStopID, visited: visited)
    }
    private func backupFailed() {
        message = t("Could not back up ride progress.", "Не вдалося зберегти поточний запис.")
    }

    // Transitions, backgrounding and finishing flush the serial queue first.
    // During normal riding the location callback only hands off a snapshot.
    func persist() {
        guard active && !previewing else { return }
        let state = snapshot, url = draft
        do {
            try backups.queue.sync { try backups.writeIfNeeded(state, to: url) }
            lastSaved = Date()
        } catch { backupFailed() }
    }

    private func persistInBackground(walkingFix: Bool = false) {
        let state = snapshot, url = draft
        lastSaved = Date()
        backups.queue.async { [weak self, backups] in
            do {
                if walkingFix { try backups.appendWalk(state,to:url) }
                else { try backups.writeIfNeeded(state,to:url) }
            }
            catch { Task { @MainActor [weak self] in self?.backupFailed() } }
        }
    }

    #if DEBUG
    // Test an interrupted process after disk writes without forcing a checkpoint.
    func waitForPendingBackups() { backups.queue.sync {} }
    #endif

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager.authorizationStatus == .notDetermined { return }
        if isLocating || mode == .live || mode == .walking { locate() }
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if (error as? CLError)?.code == .denied {
            lastFix = nil
            speed = 0
            denied = true
            isLocating = false
            if mode == .live || mode == .walking { pause() }
            panel = .gps
        } else if !active || mode == .paused {
            isLocating = false
            message = t("No GPS fix yet. Try outdoors.", "Немає сигналу GPS. Спробуйте надворі.")
        }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard !previewing else { return }
        let received = Date()
        // Background delivery may coalesce a whole section into one batch.
        // Retain the current leg only. One-shot map requests still need a fresh fix.
        let earliest = (mode == .live || mode == .walking) ?
            max(recordingSince ?? workout.started,workout.started) : received.addingTimeInterval(-20)
        for fix in locations.sorted(by:{ $0.timestamp < $1.timestamp })
            where fix.timestamp >= earliest && fix.timestamp <= received.addingTimeInterval(2) {
            receive(fix)
        }
        if mode == .idle || mode == .paused {
            isLocating = false
            guard let position, !stale else {
                message = t("Waiting for accurate GPS. Try again outside.", "Спробуйте визначити місце надворі.")
                return
            }
            if browsing && !MapPack.all().contains(where:{ $0.contains(position) }) {
                message = t("Your location is outside the saved maps. Choose a region in Map & layers.",
                            "Ви за межами збережених карт. Виберіть регіон у розділі «Карта та шари».")
            } else if !browsing && outsideMap {
                message = t("You are outside the Eeklo offline map. Use Preview to explore the loop.","Ви за межами карти Екло. Скористайтеся переглядом.")
            } else { frame(position) }
        }
    }
    func receive(_ fix: CLLocation) {
        defer { if !simulated { RideStatus.shared.sync(self) } }
        let point = Geo(fix.coordinate.latitude,fix.coordinate.longitude)
        let date = fix.timestamp
        guard !previewing, date > (lastFix ?? .distantPast) else { return }
        guard CLLocationCoordinate2DIsValid(fix.coordinate),
              fix.speed.isFinite, (0...35).contains(fix.horizontalAccuracy) else {
            rejectedAt = max(rejectedAt ?? .distantPast, date)
            return
        }
        if let old = position, let lastFix, date.timeIntervalSince(lastFix) < 12,
           old.meters(to: point) > max(40, date.timeIntervalSince(lastFix)*20) {
            // Keep the last good dot but do not confirm parking or a bike
            // return using a fix that the newer measurement contradicted.
            rejectedAt = max(rejectedAt ?? .distantPast, date)
            return
        }
        now = .now
        lastFix = date
        position = point
        outsideMap = trip == nil && (!(51.099...51.217).contains(point.lat) || !(3.515...3.68).contains(point.lon))
        accuracy = fix.horizontalAccuracy
        hasCourse = (0..<360).contains(fix.course) && fix.speed > 1
        if hasCourse {
            let delta = (fix.course-heading+540).truncatingRemainder(dividingBy:360)-180
            heading = (heading + delta * (workout.samples.isEmpty ? 1 : 0.52) + 360).truncatingRemainder(dividingBy:360)
        }
        if mode == .walking {
            if workout.walks?.record(point, at: date, accuracy: accuracy, speed: fix.speed) == true {
                persistInBackground(walkingFix:true)
            }
            return
        }
        guard mode == .live else { return }
        if let offer = undoOffer, case .resumed = offer.action, ContinuousClock.now < offer.expires {
            offer.fixes.append(fix)
        }
        let wasStopped = autoStopped
        defer {
            if wasStopped != autoStopped { navigator.applyPower(gps, self) }
            navigator.update(self)
        }
        speed = max(0,fix.speed*3.6)
        if workout.breakLog == nil { workout.breakLog = BreakLog() }
        workout.breakLog?.observe(point,at:date,accuracy:accuracy,speed:fix.speed)
        if fix.speed >= 0 && fix.speed < 0.7 {
            stillSince = stillSince ?? date
            if date.timeIntervalSince(stillSince!) > 8 {
                autoStopped = true
                speed = 0
                workout.gap()
            }
        } else { autoStopped = false; stillSince = nil }

        guard !autoStopped else {
            if wasStopped != autoStopped || Date().timeIntervalSince(lastSaved) >= 30 { persistInBackground() }
            return
        }
        let before = workout.distance
        workout.record(point, at: date, accuracy: accuracy, speed: fix.speed,
                       elevation: (0...6).contains(fix.verticalAccuracy) ? fix.altitude : nil)
        let milestone = RideMilestone.crossing(from:before,to:workout.distance,after:workout.lastMilestoneKM)
        if let milestone {
            workout.lastMilestoneKM = milestone
            // Delayed fixes count towards the trip, but old celebrations should
            // not queue up when the rider unlocks the phone.
            if tab == 0, panel == nil, now.timeIntervalSince(date) < 10 {
                milestoneKM = milestone
            }
        }
        let arrived = updateProgress(point, date: date)
        if milestone != nil || arrived || Date().timeIntervalSince(lastSaved) >= Self.backupInterval {
            persistInBackground()
        }
    }

    private func updateProgress(_ point: Geo, date: Date) -> Bool {
        let route = track
        let match = route.match(point, near: workout.progress)
        accessDistance = nil
        if trip == nil, workout.progress < 50 || workout.progress > route.length - 45 {
            let approach = ParkData.approach.match(point)
            if approach.offset < 65 && match.offset > 38 {
                accessDistance = ParkData.approach.length - approach.meters
                offCount = 0
                deviation = approach.offset
                return false
            }
        }
        // Keep recording the return leg, but don't start a second lap when
        // the rider turns around after crossing the finish.
        if workout.progress >= route.length {
            deviation = 0
            return false
        }
        deviation = match.offset
        if deviation > 65 {
            guard !stale else { return false }
            offCount += 1
            if offCount >= 3 && date.timeIntervalSince(lastWarned) > 120 {
                lastWarned = date
                if !simulated { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
                notify(title: t("Off route", "Поза маршрутом"),
                       body: distanceText(deviation)+t(" from the route. Check the map when stopped.",
                                                       " від маршруту. Зупиніться й перевірте карту."))
            }
            return false
        }
        offCount = 0
        let seam = min(150, route.length / 10)
        if route.isLoop && workout.progress < seam && match.meters > route.length - seam { return false }
        let threshold = min(8, route.length / 15)
        let reachedEnd = route.length - match.meters < threshold && point.meters(to: route.points.last!) < threshold
        // A perpendicular or overshooting fix can project exactly onto the
        // last vertex while the rider is still well outside the finish.
        guard reachedEnd || match.meters < route.length else { return false }
        let finishedNow = reachedEnd && workout.progress < route.length
        workout.progress = reachedEnd ? route.length : route.anchoredDistance(match)
        guard let stop = route.nearby(point, progress: workout.progress), workout.arrived[stop.id] == nil else {
            return finishedNow
        }
        visited.insert(stop.id)
        workout.arrived[stop.id] = date
        if !simulated && !stale { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        let hasWalk = plannedWalk(at:stop.id) != nil
        let detail = trip.map { $0.stops[stop.id].note } ?? stop.junction
        if !stale { notify(title: stop.title, body: hasWalk
               ? t("Park your bike and start the walk.", "Припаркуйте велосипед і почніть прогулянку.")
               : detail) }
        return true
    }
    private func notify(title: String, body: String) {
        guard !simulated, UserDefaults.standard.bool(forKey: "alerts") else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(.init(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
