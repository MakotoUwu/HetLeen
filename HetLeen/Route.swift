import Foundation
import CoreLocation

private let useUkrainian = Bundle.main.preferredLocalizations.first == "uk"
func t(_ en: String, _ ua: String) -> String { useUkrainian ? ua : en }

func resource(_ file: String) -> URL {
    Bundle.main.resourceURL!.appendingPathComponent("Offline").appendingPathComponent(file)
}
func km(_ m: Double) -> String { String(format: "%.1f", m / 1000) + t(" km", " км") }
func distanceText(_ m: Double) -> String { m < 1000 ? "\(Int(m.rounded()))" + t(" m", " м") : km(m) }
func clock(_ minutes: Int) -> String {
    let dayMinute = (minutes % 1440 + 1440) % 1440
    return String(format: "%02d:%02d", dayMinute / 60, dayMinute % 60)
}
func duration(_ minutes: Int) -> String {
    let hour = minutes / 60
    let remain = minutes % 60
    return (hour > 0 ? "\(hour)" + t("h", " год") : "") +
        (remain > 0 || hour == 0 ? (hour > 0 ? " " : "") + "\(remain)" + t("m", " хв") : "")
}
func belgianMinute(_ date: Date) -> Int {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Europe/Brussels")!
    return cal.component(.hour, from: date) * 60 + cal.component(.minute, from: date)
}

struct Geo: Codable, Hashable, Sendable {
    var lat: Double, lon: Double
    init(_ lat: Double, _ lon: Double) { self.lat = lat; self.lon = lon }
    var cl: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
    func meters(to b: Geo) -> Double {
        hypot((b.lat - lat)*111195, (b.lon - lon)*111195*cos((b.lat + lat) * .pi / 360))
    }
    func interpolate(_ b: Geo, _ f: Double) -> Geo { Geo(lat+(b.lat-lat)*f, lon+(b.lon-lon)*f) }
    func course(to b: Geo) -> Double {
        let angle = atan2((b.lon - lon)*cos(lat * .pi / 180), b.lat - lat)*180 / .pi
        return angle < 0 ? angle + 360 : angle
    }
}

struct Checkpoint: Identifiable, Codable, Sendable {
    var id: Int, number: Int, point: Geo, meters: Double
    var customTitle: String? = nil
    var junction: String { t("Junction", "Вузол") + " \(number)" }
    var title: String {
        if let customTitle { return customTitle }
        return switch id {
        case 0: t("Eeklo · Start", "Екло · Старт")
        case 3: "Lembeekse Bossen"
        case 4: "Kwadenbos"
        case 6: "De Lieve"
        case 7: "Beirtjesbrug"
        case 9: "Schipdonkkanaal"
        case 12: "Het Leen"
        case 14: t("Eeklo · Finish", "Екло · Фініш")
        default: junction
        }
    }
    static let highlights = [3,6,7,9,12]
    var highlight: Bool { customTitle == nil && Self.highlights.contains(id) }
}

struct Match {
    var meters: Double
    var offset: Double
    var onLine: Geo
}
struct Track: Codable, Sendable {
    let segments: [[Geo]]
    let segmentStarts: [Int]

    // A conservative spatial bound for each run of edges. Construct once, and
    // never put edges on opposite sides of a recording gap in the same run.
    private struct Block: Sendable {
        let edges: Range<Int>
        let west: Double, east: Double, south: Double, north: Double

        init(_ points:[Geo], _ edges:Range<Int>) {
            self.edges = edges
            var w = points[edges.lowerBound].lon, e = w
            var s = points[edges.lowerBound].lat, n = s
            for i in edges {
                let p = points[i+1]
                w = min(w,p.lon); e = max(e,p.lon)
                s = min(s,p.lat); n = max(n,p.lat)
            }
            west = w; east = e; south = s; north = n
        }

        func lowerBoundSquared(_ point:Geo, scale:Double) -> Double {
            let x = max(0, max(west-point.lon,point.lon-east))*scale
            let y = max(0, max(south-point.lat,point.lat-north))*111195
            return x*x + y*y
        }
    }
    private let blocks: [Block]
    let points: [Geo], chain: [Double]
    var stops: [Checkpoint]
    var length: Double { chain.last! }
    var isLoop: Bool { points[0].meters(to: points.last!) < min(35, length / 5) }

    init(points: [Geo], waypoints: [(Int, Geo)] = []) throws {
        try self.init(segments: [points], waypoints: waypoints)
    }

    init(segments lines: [[Geo]], waypoints: [(Int, Geo)] = []) throws {
        segments = lines.filter { !$0.isEmpty }
        var flat = [Geo](), starts = [Int](), distances = [Double]()
        var total = 0.0
        for line in segments {
            starts.append(flat.count)
            for (i, point) in line.enumerated() {
                guard CLLocationCoordinate2DIsValid(point.cl) else { throw GPX.Problem.badTrack }
                if i > 0 { total += line[i - 1].meters(to: point) }
                flat.append(point)
                distances.append(total)
            }
        }
        guard total > 1, total.isFinite else { throw GPX.Problem.badTrack }
        points = flat
        segmentStarts = starts
        chain = distances
        var runs = [Block]()
        for (i, start) in starts.enumerated() {
            let end = start + segments[i].count - 1
            for edge in stride(from:start,to:end,by:32) {
                runs.append(Block(flat, edge..<min(edge+32,end)))
            }
        }
        blocks = runs

        // Duplicate points (notably the start and end of a loop) must match
        // in order. A lookup avoids quadratic scans of unmatched waypoints.
        var indices = [Geo:[Int]]()
        if !waypoints.isEmpty {
            for i in flat.indices.reversed() { indices[flat[i], default: []].append(i) }
        }
        var next = 0, checkpoints = [Checkpoint]()
        for (number, pt) in waypoints {
            while let index = indices[pt]?.popLast() {
                if index < next { continue }
                checkpoints.append(Checkpoint(id: checkpoints.count, number: number, point: pt, meters: distances[index]))
                next = index + 1
                break
            }
        }
        stops = checkpoints
    }

    func replacingStops(_ stops: [Checkpoint]) -> Track {
        var copy = self
        copy.stops = stops
        return copy
    }

    // Rebuild derived geometry on decode so archived chain lengths and indices
    // cannot go stale. Keep each coordinate only once in saved trips.
    private enum CodingKeys: CodingKey { case segments, stops }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(segments: container.decode([[Geo]].self, forKey: .segments))
        let decoded = try container.decode([Checkpoint].self, forKey: .stops)
        for (i, stop) in decoded.enumerated() {
            guard i == stop.id, (0...length).contains(stop.meters),
                  CLLocationCoordinate2DIsValid(stop.point.cl),
                  i == 0 || decoded[i-1].meters <= stop.meters else { throw GPX.Problem.badTrack }
        }
        stops = decoded
    }

    func gpx(title: String, walking: Bool = false) -> Data {
        let track = trackXML(title:title, type:walking ? "walking" : nil)
        return Data((GPX.header + waypointXML() + track + "</gpx>").utf8)
    }

    func waypointXML(includeDistances: Bool = false) -> String {
        var xml = ""
        for stop in stops {
            xml += "<wpt lat=\"\(stop.point.lat)\" lon=\"\(stop.point.lon)\"><name>\(GPX.escape(stop.customTitle ?? String(stop.number)))</name>"
            // Preserve a named stop on the correct pass of an out-and-back,
            // including numeric names between vertices. Bare junction numbers
            // on the official track still use their original waypoint format.
            if includeDistances || stop.customTitle != nil { xml += GPX.distanceExtension(stop.meters) }
            xml += "</wpt>"
        }
        return xml
    }

    func trackXML(title: String, type: String? = nil, at meters: Double? = nil) -> String {
        var xml = "<trk><name>\(GPX.escape(title))</name>"
        if let type { xml += "<type>\(GPX.escape(type))</type>" }
        if let meters { xml += GPX.distanceExtension(meters) }
        for line in segments {
            xml += "<trkseg>"
            for p in line { xml += "<trkpt lat=\"\(p.lat)\" lon=\"\(p.lon)\"/>" }
            xml += "</trkseg>"
        }
        return xml + "</trk>"
    }

    static let loop: Track = {
        let track = try! GPX.read(Data(contentsOf: resource("HetLeen.gpx")))
        precondition(track.stops.map(\.number) == [98,62,88,5,11,60,24,13,9,59,56,54,57,58,98])
        return track
    }()

    private func lineIndex(at point: Int) -> Int {
        var lo = 0, hi = segmentStarts.count
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if segmentStarts[mid] <= point { lo = mid } else { hi = mid }
        }
        return lo
    }

    func isGap(before index: Int) -> Bool {
        index > 0 && segmentStarts[lineIndex(at: index)] == index
    }

    private func bounds(containing index: Int) -> ClosedRange<Int> {
        let line = lineIndex(at: index)
        let first = segmentStarts[line]
        return first...(first + segments[line].count - 1)
    }

    func segment(_ meters: Double) -> Int {
        var lo = 0, hi = points.count-1
        while hi-lo > 1 {
            let mid = (hi+lo)/2
            if chain[mid] <= meters { lo = mid } else { hi = mid }
        }
        return lo
    }
    func at(_ meters: Double) -> Geo {
        if meters <= 0 { return points[0] }
        if meters >= length { return points.last! }
        let i = segment(meters)
        let f = min(1, max(0, (meters-chain[i]) / max(0.001, chain[i+1]-chain[i])))
        return points[i].interpolate(points[i+1], f)
    }
    // Both endpoints of a gap have the same cumulative distance. A tangent
    // at the end of a segment must sample the near bank, even at that tie.
    private func sample(_ meters: Double, in line: ClosedRange<Int>) -> Geo {
        if meters <= chain[line.lowerBound] { return points[line.lowerBound] }
        if meters >= chain[line.upperBound] { return points[line.upperBound] }
        return at(meters)
    }

    func bearing(_ meters: Double) -> Double {
        let line = bounds(containing: segment(meters))
        return sample(meters - 6, in: line).course(to: sample(meters + 22, in: line))
    }

    // Project onto segments, including the long straight towpaths between recorded points.
    func match(_ g: Geo, near progress: Double? = nil) -> Match {
        let east = 111195*cos(g.lat * .pi/180)
        var best = Match(meters: 0, offset: .infinity, onLine: points[0])
        var bestScore = Double.infinity
        // Score includes a non-negative progress penalty, so a run whose
        // nearest possible edge is farther cannot beat the current match.
        // Search the most promising run first, preserving file order for ties.
        var first = 0, minimum = Double.infinity
        for i in blocks.indices {
            let d = blocks[i].lowerBoundSquared(g,scale:east)
            if d < minimum { first = i; minimum = d }
        }
        var bestIndex = Int.max
        for j in -1..<blocks.count where j != first {
            let block = blocks[j < 0 ? first : j]
            let limit = bestScore + 0.000001
            if block.lowerBoundSquared(g,scale:east) > limit*limit { continue }
            for i in block.edges {
                let a = points[i], b = points[i+1]
                let x = (b.lon-a.lon)*east, y = (b.lat-a.lat)*111195
                let u = (g.lon-a.lon)*east, v = (g.lat-a.lat)*111195
                let f = min(1,max(0,(x*u+y*v)/max(0.00001,x*x+y*y)))
                let offset = hypot(u-f*x, v-f*y)
                let meters = chain[i] + f*(chain[i+1]-chain[i])
                // Break start/finish and crossing ties without dragging a distant GPS fix onto the loop.
                let score = offset + (progress.map { min(65, abs(meters - $0) * 0.02) } ?? 0)
                if score < bestScore || (score == bestScore && i < bestIndex) {
                    bestIndex = i
                    bestScore = score
                    best = Match(meters: meters, offset: offset, onLine: a.interpolate(b, f))
                }
            }
        }
        return best
    }
    // At a GPX gap the cumulative distance is shared by both endpoints.
    // Use the same interval choice as at() and anchoredDistance().
    func sameLeg(_ a:Double, _ b:Double) -> Bool {
        segmentStarts.count == 1 || lineIndex(at:segment(a)) == lineIndex(at:segment(b))
    }

    func nearby(_ point: Geo, progress: Double) -> Checkpoint? {
        stops.lazy.filter {
            abs($0.meters-progress) < 55 && sameLeg(progress,$0.meters) && point.meters(to:$0.point) < 35
        }
            .min { abs($0.meters-progress) < abs($1.meters-progress) }
    }
    func next(_ progress: Double) -> Checkpoint {
        stops.dropFirst().first { $0.meters > progress+20 } ?? stops.last!
    }
}

extension Track {
    // Two banks of a recording gap have the same distance. at() chooses
    // the second, so retain the first bank when the match is on that side.
    func anchoredDistance(_ match: Match) -> Double {
        let m = match.meters
        if m > 0, at(m).meters(to:match.onLine) > 0.1,
           at(m.nextDown).meters(to:match.onLine) < 0.1 { return m.nextDown }
        return m
    }
}

final class GPX: NSObject, XMLParserDelegate {
    enum Problem: Error { case badTrack, size, walkOnly, ambiguousActivity, tooManyStops }
    static let header = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><gpx xmlns=\"http://www.topografix.com/GPX/1/1\" version=\"1.1\" creator=\"Het Leen\">"

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    // An optional distance hint disambiguates repeated coordinates (especially
    // where the end of a loop coincides with the start). Other apps can ignore it.
    private static let tripNamespace = "urn:app:hetleen:gpx:1"
    static func distanceExtension(_ meters: Double) -> String {
        "<extensions><hl:meters xmlns:hl=\"\(tripNamespace)\">\(meters)</hl:meters></extensions>"
    }

    struct Path {
        var segments = [[Geo]]()
        var name = ""
        var type = ""
        var anchor: Double?

        enum Activity { case ride, walk, unknown }
        var activity: Activity {
            switch type.lowercased().filter({ $0.isLetter || $0.isNumber }) {
            case "walk", "walking", "foot", "onfoot", "pedestrian", "hike", "hiking",
                 "footwalking", "foothiking", "wandelen", "пішки": .walk
            case "", "ride", "roadride", "gravelride", "mountainbikeride", "ebikeride", "bike",
                 "biking", "bicycle", "cycling", "cycle", "bicycling", "cyclingroad", "roadcycling",
                 "roadbike", "mountainbike", "mountainbiking", "mtb", "cyclingregular",
                 "cyclingmountain", "cyclingelec", "gravel", "fietsen", "вело": .ride
            default: .unknown
            }
        }
    }

    private var paths = [Path](), routes = [Path]()
    private var current = Path(), route = Path()
    private var wpts = [(Int,Geo)](), labels = [(String,Geo,Double?)]()
    private var pointCount = 0, segmentCount = 0
    private var waypoint: Geo?, name = "", waypointMeters: Double?
    private var stack = [String](), reading: String?, text = ""
    private var invalid = false

    static func read(_ data: Data) throws -> Track {
        let parsed = try parse(data)
        return try parsed.track(parsed.paths)
    }

    // When adding a walk from Files, never stitch the ride and walks together.
    static func readWalking(_ data: Data) throws -> Track {
        let parsed = try parse(data)
        guard Set(parsed.paths.map(\.activity)).count == 1 else { throw Problem.badTrack }
        return try parsed.track(parsed.paths)
    }

    static func readTrip(_ data: Data) throws -> (ride: Track, walks: [Path]) {
        let parsed = try parse(data)
        let walks = parsed.paths.filter { $0.activity == .walk }
        guard walks.count < parsed.paths.count else { throw Problem.walkOnly }
        guard walks.count <= 100 else { throw Problem.tooManyStops }
        // Preserve old single-activity exports with provider-specific codes.
        // In a mixed file, an unfamiliar activity must not become a bike leg.
        if !walks.isEmpty, parsed.paths.contains(where:{ $0.activity == .unknown }) {
            throw Problem.ambiguousActivity
        }
        return (try parsed.track(parsed.paths.filter { $0.activity != .walk }), walks)
    }

    private static func parse(_ data: Data) throws -> GPX {
        guard data.count <= 12_000_000 else { throw Problem.size }
        let handler = GPX(), parser = XMLParser(data: data)
        parser.delegate = handler
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = true
        guard parser.parse(), !handler.invalid else { throw Problem.badTrack }
        if !handler.current.segments.isEmpty { handler.paths.append(handler.current) }
        if !handler.route.segments.isEmpty { handler.routes.append(handler.route) }
        if handler.paths.isEmpty {
            // Multiple cycling routes may be alternatives. Do not concatenate
            // them into a single ride.
            guard handler.routes.filter({ $0.activity != .walk }).count <= 1 else { throw Problem.badTrack }
            handler.paths = handler.routes
        } else {
            // Some exports include a simplified route alongside its detailed
            // track. Prefer the track, but retain a separately typed activity.
            let tracked = Set(handler.paths.map(\.activity))
            let extra = handler.routes.filter {
                !$0.type.isEmpty && $0.activity != .unknown && !tracked.contains($0.activity)
            }
            guard extra.filter({ $0.activity == .ride }).count <= 1 else { throw Problem.badTrack }
            handler.paths.append(contentsOf:extra)
        }
        guard !handler.paths.isEmpty else { throw Problem.badTrack }
        return handler
    }

    private func track(_ paths: [Path]) throws -> Track {
        let lines = paths.flatMap(\.segments)
        guard lines.count <= 1000, lines.reduce(0, { $0 + $1.count }) <= 60_000 else { throw Problem.size }
        var track = try Track(segments:lines, waypoints:wpts)

        // An edited stop may be between GPX vertices. Include only waypoints
        // on or close to a real track segment, never across a recording gap.
        for (index, label) in labels.enumerated() {
            let (title, point, hint) = label
            let last = index == labels.count - 1 && index > 0 && point == track.points.last
            let meters: Double
            if let hint, hint <= track.length + 0.01, track.at(hint).meters(to:point) < 1 {
                meters = point == track.points.last && abs(hint - track.length) < 0.01 ? track.length : min(track.length,hint)
            } else {
                let match = track.match(point, near:last ? track.length : nil)
                guard match.offset <= 20 else { continue }
                meters = track.anchoredDistance(match)
            }
            track.stops.append(Checkpoint(id:0, number:index+1, point:track.at(meters),
                                          meters:meters, customTitle:title))
        }
        track.stops.sort { $0.meters < $1.meters }
        for i in track.stops.indices { track.stops[i].id = i }
        return track
    }

    func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?,
                qualifiedName: String?, attributes a: [String:String] = [:]) {
        let parent = stack.last
        stack.append(e)
        guard stack.count <= 64 else { invalid = true; parser.abortParsing(); return }
        if (e == "name" && parent == "wpt") ||
            (["name","type"].contains(e) && (parent == "trk" || parent == "rte")) ||
            (e == "meters" && parent == "extensions" && namespaceURI == Self.tripNamespace) {
            reading = e
            text = ""
        }
        if e == "trkseg" {
            guard parent == "trk" || parent == "gpx", segmentCount < 2_000 else {
                invalid = true; parser.abortParsing(); return
            }
            current.segments.append([])
            segmentCount += 1
        }
        if e == "rte" {
            guard parent == "gpx", segmentCount < 2_000 else {
                invalid = true; parser.abortParsing(); return
            }
            segmentCount += 1
        }
        guard ["wpt","trkpt","rtept"].contains(e) else { return }
        pointCount += 1
        guard let lat = Double(a["lat"] ?? ""), let lon = Double(a["lon"] ?? ""),
              (-90...90).contains(lat), (-180...180).contains(lon),
              pointCount <= 120_100 else { invalid = true; parser.abortParsing(); return }
        let g = Geo(lat,lon)
        switch e {
        case "wpt": waypoint = g; name = ""; waypointMeters = nil
        case "trkpt":
            if current.segments.isEmpty { current.segments.append([]) }
            current.segments[current.segments.count-1].append(g)
        default:
            if route.segments.isEmpty { route.segments.append([]) }
            route.segments[0].append(g)
        }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if reading != nil, text.utf8.count < 512 { text += string }
    }
    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        if reading != nil, text.utf8.count < 512 { text += String(decoding:data, as:UTF8.self) }
    }
    func parser(_ parser: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
        stack.removeLast()
        if e == reading {
            let value = text.trimmingCharacters(in:.whitespacesAndNewlines)
            if e == "meters", let meters = Double(value), meters.isFinite, meters >= 0 {
                if stack.dropLast().last == "wpt" { waypointMeters = meters }
                else if stack.dropLast().last == "trk" { current.anchor = meters }
                else if stack.dropLast().last == "rte" { route.anchor = meters }
            } else if stack.last == "wpt" { name = value }
            else if stack.last == "trk" {
                if e == "name" { current.name = String(value.prefix(100)) }
                if e == "type" { current.type = value }
            } else if stack.last == "rte" {
                if e == "name" { route.name = String(value.prefix(100)) }
                if e == "type" { route.type = value }
            }
            reading = nil
        }
        if e == "wpt" {
            if let waypoint, !name.isEmpty {
                if let number = Int(name), waypointMeters == nil { wpts.append((number, waypoint)) }
                else if labels.count < 100 { labels.append((String(name.prefix(100)), waypoint, waypointMeters)) }
            }
            waypoint = nil
        }
        if e == "rte" {
            if !route.segments.isEmpty { routes.append(route) }
            route = Path()
        }
        if e == "trk" {
            current.segments.removeAll { $0.isEmpty }
            if !current.segments.isEmpty { paths.append(current) }
            current = Path()
        }
    }
}

struct Plan: Codable, Equatable {
    var departure = 675
    var returnBy = 960
    var pace = 12
    var breaks = [3:10, 6:0, 7:10, 9:5]
    var walk = 60, lunch = 55
    // A saved plan predating the two switches uses the original lunch-first timing.
    var lunchFirst: Bool? = true
    var skipWalk: Bool? = false
    var walkMinutes: Int { skipWalk == true ? 0 : walk }
    var lunchOffset: Int { lunchFirst == false ? walkMinutes : 0 }
    var walkOffset: Int { lunchFirst == false ? 0 : lunch }
    func stop(_ id: Int) -> Int { id == 12 ? walkMinutes + lunch : breaks[id, default: 0] }
    func rideMinutes(_ meters: Double, speed: Double? = nil) -> Int {
        Int((max(0,meters)*0.06 / max(1, speed ?? Double(pace))).rounded())
    }
    func planned(_ point: Checkpoint) -> Int {
        departure + rideMinutes(point.meters) + (0..<point.id).reduce(0) { $0+stop($1) }
    }
    func estimate(_ point: Checkpoint, now: Int, meters: Double, speed: Double, spent: Double = 0) -> Int {
        let future = Track.loop.stops.prefix(point.id).reduce(0) { total,s in
            if s.meters < meters-45 { return total }
            return total + max(0, stop(s.id) - (abs(s.meters-meters) <= 45 ? Int(spent / 60) : 0))
        }
        return now + rideMinutes(point.meters-meters, speed: speed) + future
    }
    var finish: Int { planned(Track.loop.stops.last!) }
}

struct Bend {
    let meters: Double
    let right: Bool
}
extension Track {
    /// A heads-up for changes in the GPX line, not a street-level routing instruction.
    func nextBend(after meters: Double) -> Bend? {
        let start = segment(meters)
        let line = bounds(containing: start)
        guard start + 1 < line.upperBound else { return nil }
        for i in (start + 1)..<line.upperBound {
            let remaining = chain[i]-meters
            if remaining > 125 { break }
            if remaining < 5 { continue }
            let incoming = sample(chain[i]-22, in:line).course(to:points[i])
            let outgoing = points[i].course(to:sample(chain[i]+22, in:line))
            let angle = (outgoing-incoming+540).truncatingRemainder(dividingBy:360)-180
            if abs(angle) >= 38 { return Bend(meters:remaining,right:angle > 0) }
        }
        return nil
    }
}
