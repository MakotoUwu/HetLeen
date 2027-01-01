import Foundation
import Synchronization

enum BuilderPreference: String, CaseIterable, Sendable {
    case quiet, scenic, direct

    var name: String {
        switch self {
        case .quiet: t("Quiet", "Тихий")
        case .scenic: t("Scenic", "Мальовничий")
        case .direct: t("Direct", "Прямий")
        }
    }

    var explanation: String {
        switch self {
        case .quiet: t("Favors paths and smaller streets.", "Перевага стежкам і малим вулицям.")
        case .scenic: t("Favors signed cycling and walking routes.", "Перевага позначеним вело- й пішохідним маршрутам.")
        case .direct: t("Shortest distance on the offline network.", "Найкоротша відстань офлайн-мережею.")
        }
    }
}

enum BuilderIssue: LocalizedError {
    case missing, outside, unlinked, repeated, noWalk

    var errorDescription: String? {
        switch self {
        case .missing: t("Couldn’t open this routing map.", "Не вдалося відкрити карту маршрутів.")
        case .outside: t("Choose a point closer to a mapped path in this area.", "Виберіть точку ближче до шляху на цій карті.")
        case .unlinked: t("No connected path found here.", "Тут немає з’єднаного шляху.")
        case .repeated: t("Choose a different point.", "Виберіть іншу точку.")
        case .noWalk: t("No walking path at this stop. Move the bike pin to a shared path.", "Тут немає пішохідного шляху. Перемістіть велопозначку на спільний шлях.")
        }
    }
}

/// Directed, mode-specific edges built from OSM node IDs, never inferred from
/// map pixels. The on-disk format lives in Tools/build-routing.py.
final class BuilderGraph: Sendable {
    enum Mode: UInt8 { case bike = 1, walk = 2 }
    private struct Vertex {
        let geo: Geo
        let label: Int
        let edges: Range<Int>
        let modes: UInt8
    }
    private struct Edge {
        let end: Int
        let flags: UInt8
        let length: Double

        func cost(_ mode: Mode, _ preference: BuilderPreference) -> Double {
            let signed = flags & (mode == .bike ? 4 : 8) != 0
            let path = flags & 16 != 0
            let busy = flags & 32 != 0
            switch preference {
            case .direct: return length
            case .scenic: return length * (signed ? 1 : busy ? 3 : path ? 1.55 : 1.9)
            case .quiet: return length * (busy ? 4 : path ? 1 : 1.4)
            }
        }
    }
    private let nodes: [Vertex]
    func contains(node: Int) -> Bool { nodes.indices.contains(node) }
    private let names: [String]
    private let edges: [Edge]
    private struct Segment: Sendable {
        let start, edge: Int32
    }
    private let surfaces: [Int:[Segment]]
    private static let cache = Mutex<(String, BuilderGraph)?>(nil)
    static let regions = ["Eeklo", "Gent", "Mechelen"]

    static func load(_ region: String) throws -> BuilderGraph {
        guard regions.contains(region) else { throw BuilderIssue.missing }
        return try cache.withLock { cached in
            if let (name, graph) = cached, name == region { return graph }
            let graph = try BuilderGraph(data:Data(contentsOf:resource("Builder\(region).bin"),options:.mappedIfSafe))
            cached = (region, graph)
            return graph
        }
    }

    init(data: Data) throws {
        guard data.prefix(4) == Data("HLB1".utf8) else { throw BuilderIssue.missing }
        var vertices = [Vertex](), labels = [String](), links = [Edge]()
        try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) throws in
            var offset = 4
            func read<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
                let size = MemoryLayout<T>.size
                guard offset + size <= bytes.count else { throw BuilderIssue.missing }
                defer { offset += size }
                return T(littleEndian:bytes.loadUnaligned(fromByteOffset:offset, as:type))
            }
            let count = Int(try read(UInt32.self))
            guard count > 0, count <= bytes.count / 11 else { throw BuilderIssue.missing }
            vertices.reserveCapacity(count)
            links.reserveCapacity(count * 2)
            for _ in 0..<(try read(UInt16.self)) {
                guard let end = bytes[offset...].firstIndex(of:0) else { throw BuilderIssue.missing }
                labels.append(String(decoding:bytes[offset..<end],as:UTF8.self))
                offset = end + 1
            }
            for _ in 0..<count {
                let point = try Geo(Double(read(Int32.self))/1e7,Double(read(Int32.self))/1e7)
                let label = Int(try read(UInt16.self))
                guard label < labels.count else { throw BuilderIssue.missing }
                let first = links.count
                var modes: UInt8 = 0
                for _ in 0..<(try read(UInt8.self)) {
                    let end = Int(try read(UInt32.self))
                    let flags = try read(UInt8.self)
                    guard end < count else { throw BuilderIssue.missing }
                    links.append(Edge(end:end,flags:flags,length:0))
                    modes |= flags
                }
                vertices.append(Vertex(geo:point,label:label,edges:first..<links.count,modes:modes))
            }
            guard offset == bytes.count else { throw BuilderIssue.missing }
        }
        for node in vertices {
            for index in node.edges {
                let edge = links[index]
                links[index] = Edge(end:edge.end,flags:edge.flags,length:node.geo.meters(to:vertices[edge.end].geo))
            }
        }
        nodes = vertices
        names = labels
        edges = links
        surfaces = Self.surfaceIndex(vertices,links)
    }

    // One 50 m grid cell per query. Include a short margin around each
    // segment for GPX imprecision. Generate cells only where rough cycling
    // surfaces exist, then add nearby ordinary roads to break ties.
    private static func cell(_ x:Int, _ y:Int) -> Int { (y << 32) | (x & 0xffffffff) }
    private static func surfaceIndex(_ nodes:[Vertex], _ edges:[Edge]) -> [Int:[Segment]] {
        var cells = [Int:[Segment]]()
        for rough in [true,false] {
            for (start,node) in nodes.enumerated() where node.modes & 1 != 0 {
                for i in node.edges {
                    let edge = edges[i]
                    guard edge.flags & 1 != 0, (edge.flags & 192 != 0) == rough,
                          edge.length > 0, edge.length < 2000 else { continue }
                    let a = node.geo, b = nodes[edge.end].geo
                    let x0 = Int(floor((min(a.lon,b.lon)*70000 - 9)/50))
                    let x1 = Int(floor((max(a.lon,b.lon)*70000 + 9)/50))
                    let y0 = Int(floor((min(a.lat,b.lat)*111195 - 9)/50))
                    let y1 = Int(floor((max(a.lat,b.lat)*111195 + 9)/50))
                    for y in y0...y1 {
                        for x in x0...x1 {
                            let key = cell(x,y)
                            if rough || cells[key] != nil {
                                cells[key,default:[]].append(Segment(start:Int32(start),edge:Int32(i)))
                            }
                        }
                    }
                }
            }
        }
        return cells
    }

    /// Surface of the closest cycling segment within 8 m, in either
    /// direction along the street. Course is degrees clockwise from north.
    func roughSurface(at point:Geo, course:Double) -> String? {
        guard (-90...90).contains(point.lat), (-180...180).contains(point.lon), course.isFinite else { return nil }
        let key = Self.cell(Int(floor(point.lon*70000/50)), Int(floor(point.lat*111195/50)))
        guard let segments = surfaces[key] else { return nil }
        let angle = course * (.pi/180)
        let east = sin(angle), north = cos(angle), scale = cos(point.lat * (.pi/180)) * 111195
        var closest = 64.0, surface: UInt8 = 0
        for segment in segments {
            let edge = edges[Int(segment.edge)]
            let a = nodes[Int(segment.start)].geo, b = nodes[edge.end].geo
            let dx = (b.lon-a.lon)*scale, dy = (b.lat-a.lat)*111195
            let squared = dx*dx + dy*dy
            let dot = dx*east + dy*north
            // Ignore crossings more than 30 degrees off the GPX bearing.
            guard squared > 0, dot*dot >= squared * 0.75 else { continue }
            let x = (point.lon-a.lon)*scale, y = (point.lat-a.lat)*111195
            let f = min(1,max(0,(x*dx + y*dy)/squared))
            let rx = x-dx*f, ry = y-dy*f
            let distance = rx*rx + ry*ry
            if distance < closest || (distance == closest && edge.flags >> 6 == 0) {
                closest = distance
                surface = edge.flags >> 6
            }
        }
        return switch surface {
        case 1: "cobble"
        case 2: "gravel"
        case 3: "unpaved"
        default: nil
        }
    }

    func point(_ id: Int) -> Geo { nodes[id].geo }
    func name(_ id: Int) -> String { names[nodes[id].label] }
    func walkable(_ id: Int) -> Bool { nodes[id].modes & Mode.walk.rawValue != 0 }

    func snap(_ point: Geo, mode: Mode, radius: Double = 180) throws -> Int {
        var nearest: Int?
        var best = radius
        for i in nodes.indices {
            let node = nodes[i]
            guard node.modes & mode.rawValue != 0, abs(node.geo.lat-point.lat)*111195 <= best else { continue }
            let d = point.meters(to:node.geo)
            if d <= best { best = d; nearest = i }
        }
        guard let nearest else { throw BuilderIssue.outside }
        return nearest
    }

    static func rejoin(from: Geo, to: Geo) throws -> [Geo] {
        guard let region = MapPack.all().first(where:{ regions.contains($0.name) && $0.contains(from) && $0.contains(to) })
        else { throw BuilderIssue.outside }
        let network = try load(region.name)
        let start = try network.snap(from,mode:.bike,radius:80)
        let end = try network.snap(to,mode:.bike,radius:80)
        return try network.route(from:start,to:end,mode:.bike,preference:.quiet)
    }

    // All costs are >= the edge length, so straight-line distance is a
    // lower bound. A slight margin covers the local projection approximation.
    func route(from start: Int, to end: Int, mode: Mode, preference: BuilderPreference) throws -> [Geo] {
        guard start != end else { throw BuilderIssue.repeated }
        var cost = Array(repeating:Double.infinity,count:nodes.count)
        var previous = Array(repeating:-1,count:nodes.count)
        let target = point(end)
        var open = Frontier()
        cost[start] = 0
        open.add(start, 0, 0)
        while let item = open.take() {
            let u = item.id
            if item.distance > cost[u] { continue }
            if u == end {
                var path = [target], v = u
                while v != start { v = previous[v]; path.append(point(v)) }
                return path.reversed()
            }
            for index in nodes[u].edges {
                let edge = edges[index], v = edge.end
                guard edge.flags & mode.rawValue != 0 else { continue }
                let next = item.distance + edge.cost(mode, preference)
                if next < cost[v] {
                    cost[v] = next
                    previous[v] = u
                    open.add(v,next,next + 0.995 * point(v).meters(to:target))
                }
            }
        }
        throw BuilderIssue.unlinked
    }

    private struct Frontier {
        typealias Item = (id:Int, distance:Double, rank:Double)
        private var heap: [Item] = []

        mutating func add(_ id:Int, _ distance:Double, _ rank:Double) {
            var i = heap.count
            heap.append((id,distance,rank))
            while i > 0 {
                let parent = (i-1)/2
                if heap[parent].rank <= rank { break }
                heap.swapAt(i,parent)
                i = parent
            }
        }

        mutating func take() -> Item? {
            guard !heap.isEmpty else { return nil }
            heap.swapAt(0,heap.count-1)
            let first = heap.removeLast()
            var i = 0
            while 2*i+1 < heap.count {
                var child = 2*i+1
                if child+1 < heap.count, heap[child+1].rank < heap[child].rank { child += 1 }
                if heap[i].rank <= heap[child].rank { break }
                heap.swapAt(i,child)
                i = child
            }
            return first
        }
    }
}
