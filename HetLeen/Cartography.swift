import SwiftUI
import CoreGraphics

// Local east/south metres over the Meetjesland area. The map uses a fixed scale at 51.155°.
extension Geo {
    var local: CGPoint { CGPoint(x:(lon-3.60)*69740, y:(51.155-lat)*111195) }
    init(local p: CGPoint) { self.init(51.155-p.y/111195,3.60+p.x/69740) }
}
extension CGPoint {
    static func +(a: CGPoint,b: CGPoint) -> CGPoint { .init(x:a.x+b.x, y:a.y+b.y) }
    static func -(a: CGPoint,b: CGPoint) -> CGPoint { .init(x:a.x-b.x, y:a.y-b.y) }
    static func *(a: CGPoint,k: CGFloat) -> CGPoint { .init(x:a.x*k,y:a.y*k) }
    func turned(_ a: Double) -> CGPoint {
        CGPoint(x: x*cos(a)-y*sin(a), y: x*sin(a)+y*cos(a))
    }
}

struct Camera {
    var center: CGPoint
    var scale: CGFloat
    var angle: Double
    var tilt: Double
    var anchor: CGPoint
    var size: CGSize
    var depth: Double { max(400, size.height * 1.08) }
    func project(_ point: CGPoint) -> CGPoint {
        let local = (point-center).turned(-angle)*scale
        let factor = max(0.12, 1 - local.y*sin(tilt)/depth)
        return CGPoint(x:local.x/factor+anchor.x, y:local.y*cos(tilt)/factor+anchor.y)
    }
    func invert(_ pixel: CGPoint) -> CGPoint {
        let delta = pixel-anchor
        let y = delta.y / max(0.06,cos(tilt)+delta.y*sin(tilt)/depth)
        let x = delta.x*(1-y*sin(tilt)/depth)
        return center + CGPoint(x:x,y:y).turned(angle)*(1/scale)
    }
    var bounds: CGRect {
        [CGPoint.zero, CGPoint(x:size.width,y:0),CGPoint(x:0,y:size.height),CGPoint(x:size.width,y:size.height)]
            .reduce(CGRect.null) { $0.union(CGRect(origin:invert($1),size:.zero)) }
    }
}

struct RouteArrow {
    let meters: Double
    let center: CGPoint
    let direction: CGPoint
    let opacity: Double
}

extension Camera {
    // Place arrows on a grid of distances along the GPX. At lower zooms keep
    // every other anchor, so changing scale never shifts the surviving arrows.
    func routeArrows(on route: Track, excluding pins: [CGRect]) -> [RouteArrow] {
        guard scale > 0 else { return [] }
        let area = CGRect(origin: .zero, size: size)
        var spacing = 15.625
        while spacing * scale < 50 { spacing *= 2 }
        let fade = min(1, (spacing * scale - 50) / 20)
        var result = [RouteArrow]()
        for i in 0..<(route.points.count - 1) {
            let start = route.chain[i], end = route.chain[i+1]
            guard end > start else { continue }
            let a = route.points[i].local
            let delta = route.points[i+1].local - a
            // Use a half-open interval so GPX vertices get at most one arrow.
            let first = max(1, Int(ceil(start / spacing)))
            let limit = Int(ceil(end / spacing))
            guard first < limit else { continue }
            for index in first..<limit {
                let meters = Double(index) * spacing
                let point = a + delta * ((meters - start) / (end - start))
                let center = project(point)
                guard area.contains(center), !pins.contains(where: { $0.contains(center) }) else { continue }
                // Project a local tangent. A long segment can extend beyond
                // the perspective horizon, distorting its far endpoint.
                let tangent = project(point + delta * (1 / (end - start))) - center
                let length = hypot(tangent.x, tangent.y)
                guard length > 0 else { continue }
                // Fade crowded arrows near the horizon independently of zoom level.
                let visibility = min(1, max(0, (length / scale - 0.19) / 0.16))
                let opacity = visibility * (index.isMultiple(of: 2) ? 1 : fade)
                if opacity > 0 {
                    result.append(RouteArrow(meters: meters, center: center,
                                             direction: tangent * (1 / length), opacity: opacity))
                }
            }
        }
        return result
    }
}

struct Landscape: Sendable {
    struct Shape: Decodable {
        var kind: String
        var name: String?
        var points: [[Double]]
    }
    struct Line: Sendable {
        var points: [CGPoint]
        var box: CGRect
        var name: String?
    }
    let groups: [String:[Line]]
    static let countryside = Landscape()
    init() {
        var all = [String:[Line]]()
        if let data = try? Data(contentsOf: resource("Countryside.json"), options: .mappedIfSafe),
           let shapes = try? JSONDecoder().decode([Shape].self, from:data) {
            for item in shapes where !item.points.isEmpty {
                let points = item.points.map { Geo($0[0],$0[1]).local }
                let bounds = points.reduce(CGRect.null) { $0.union(CGRect(origin:$1,size:.zero)) }.insetBy(dx:-1, dy:-1)
                all[item.kind, default:[]].append(Line(points:points,box:bounds,name:item.name))
            }
        }
        groups = all
    }
}

extension Color {
    init(hex: Int) { self.init(red:Double((hex>>16)&255)/255, green:Double((hex>>8)&255)/255,blue:Double(hex&255)/255) }
    static let pine = Color(hex:0x07664E)
    static let trail = Color(hex:0x05865E)
    static let mango = Color(hex:0xEB722A)
    static let violet = Color(hex:0x8258C9)
    static let sea = Color(hex:0x2475C0)
    static let page = Color(uiColor:.systemGroupedBackground)
    static let paper = Color(uiColor:.secondarySystemGroupedBackground)
}

struct TerrainView: View {
    let camera: Camera
    let route: Track
    let progress: Double
    let walking: Bool
    let exclusion: [CGRect]
    @Environment(\.colorScheme) var scheme
    var body: some View {
        Canvas { context,size in
            let dark = scheme == .dark
            func ink(_ day: Int,_ night: Int) -> Color { Color(hex:dark ? night : day) }
            let area = CGRect(origin:.zero,size:size)
            let bounds = camera.bounds.insetBy(dx:-300,dy:-300)
            let scale = camera.scale
            let density = min(7, pow(scale/0.047,0.6))
            let local = Landscape.countryside
            let field = ink(0xF3F3E7,0x172B28)
            let street = ink(0xFFFFFF,0x465952)
            let edge = ink(0xD8D8CB,0x273A36)
            let water = ink(0x8DCADF,0x33647B)
            context.fill(Path(area), with:.color(field))
            var named = [(String,String,CGPoint,Double)]()
            for kind in ["built","green","wood","water","stream","rail","major","road","minor","track","foot","cycle","town","village","hamlet"] {
                if (kind=="foot" || kind=="track") && scale < 0.08 { continue }
                if kind=="hamlet" && scale < 0.09 { continue }
                let filled = ["built","green","wood","water"].contains(kind)
                var path = Path()
                for line in local.groups[kind] ?? [] where line.box.intersects(bounds) {
                    if filled && max(line.box.width,line.box.height)*scale < 2 { continue }
                    if line.points.count == 1 {
                        if let name = line.name { named.append((name,kind,camera.project(line.points[0]),0)) }
                        continue
                    }
                    let pts = line.points.map(camera.project)
                    path.addLines(pts)
                    if filled { path.closeSubpath() }
                    if let name = line.name, !name.isEmpty, !filled,
                       (scale > 0.15 || kind == "stream") && kind != "rail" && kind != "foot" {
                        var bestPair = (CGPoint.zero,CGPoint.zero), longest = 0.0
                        for (a,b) in zip(pts,pts.dropFirst()) {
                            let d = hypot(b.x-a.x,b.y-a.y)
                            if d > longest && area.contains((a+b)*0.5) { longest = d; bestPair = (a,b) }
                        }
                        if longest > Double(name.count)*4 {
                            let (a,b) = bestPair
                            let dir = a.x < b.x ? b-a : a-b
                            named.append((name,kind,(a+b)*0.5,atan2(dir.y,dir.x)))
                        }
                    }
                }
                func line(_ color:Color, _ width:Double, dash:[CGFloat] = []) {
                    context.stroke(path,with:.color(color),style:.init(lineWidth:width,lineCap:.round,lineJoin:.round,dash:dash))
                }
                switch kind {
                case "built": context.fill(path,with:.color(ink(0xE7E5DD,0x283B37)),style:FillStyle(eoFill:true))
                case "green": context.fill(path,with:.color(ink(0xDBEAC9,0x233F35)),style:FillStyle(eoFill:true))
                case "wood": context.fill(path,with:.color(ink(0xB8DAAE,0x28533F)),style:FillStyle(eoFill:true))
                case "water": context.fill(path,with:.color(water),style:FillStyle(eoFill:true))
                case "stream": line(water.opacity(0.85),max(0.7,1.15*density))
                case "rail": line(ink(0xB7B5AD,0x7B8682),1.9*density); line(street,0.9*density,dash:[5,5])
                case "major": line(ink(0xDFC89F,0x655F50),4*density); line(ink(0xFFF1CF,0x7A7567),2.8*density)
                case "road": line(edge,3.6*density); line(street,2.3*density)
                case "minor": line(edge,2.1*density); line(street,1.45*density)
                case "track": line(ink(0xB5B49F,0x8B9686),max(1,density*0.48),dash:[3,3])
                case "foot": line(ink(0xAA907B,0xAC9B86),max(1,density*0.4),dash:[2,3])
                case "cycle": line(ink(0x5EAA96,0x6FB596).opacity(0.72),min(3,0.85*density),dash:[4,2])
                default: break
                }
            }
            var used = exclusion
            var drawn = Set<String>()
            for (name,kind,at,angle) in named.reversed() {
                let isTown = kind=="town", place = isTown || kind=="village" || kind=="hamlet"
                let fontSize: Double = isTown ? 17 : (place ? 13 : 10.5)
                let label = Text(verbatim:name).font(.system(size:fontSize,weight:place ? .semibold : .medium))
                    .foregroundStyle(kind=="stream" ? ink(0x437F99,0xA1D7F1) : place ? ink(0x515E56,0xC2D3C9) : ink(0x777A70,0xC1C5B9))
                let resolved = context.resolve(label)
                let s = resolved.measure(in:CGSize(width:350,height:40))
                let center = at + CGPoint(x:sin(angle)*10,y:place ? 0 : -cos(angle)*10)
                let rect = CGRect(x:center.x-s.width/2-2,y:center.y-s.height/2-3,width:s.width+4,height:s.height+6)
                guard area.contains(rect), !drawn.contains(name), !used.contains(where:{$0.intersects(rect)}) else { continue }
                used.append(rect)
                drawn.insert(name)
                var labels = context
                labels.translateBy(x:center.x,y:center.y)
                labels.rotate(by:.radians(angle))
                labels.addFilter(.shadow(color:field, radius:1.2))
                labels.draw(resolved,at:.zero)
            }
            guard !walking || route.stops.isEmpty else { return }
            if !walking {
                var link = Path()
                link.addLines(ParkData.approach.points.map {camera.project($0.local)})
                context.stroke(link,with:.color(.white),style:.init(lineWidth:5.5,lineCap:.round,lineJoin:.round))
                context.stroke(link,with:.color(Color.sea),style:.init(lineWidth:3.5,lineCap:.round,lineJoin:.round,dash:[5,5]))
            }
            let coords = route.points.map { camera.project($0.local) }
            let width = walking ? 4.5 : min(10,5.6+density*0.6)
            var path = Path()
            path.addLines(coords)
            let routeColor = walking ? ink(0x8858C5,0xC298FF) : ink(0x008663,0x47D7A3)
            context.stroke(path, with:.color(ink(0xFFFFFF,0x112C27)), style:.init(lineWidth:width+3.4,lineCap:.round,lineJoin:.round))
            context.stroke(path, with:.color(routeColor),style:.init(lineWidth:width,lineCap:.round,lineJoin:.round,dash: walking ? [6,5] : []))
            if progress > 0 {
                var done = Path()
                done.addLines(Array(coords[0...route.segment(progress)]) + [camera.project(route.at(progress).local)])
                context.stroke(done,with:.color(ink(0x93A7A0,0x70887D)), style:.init(lineWidth:width, lineCap:.round, lineJoin:.round))
            }
            if !walking {
                for marker in camera.routeArrows(on: route, excluding: exclusion) {
                    var arrow = Path()
                    let center = marker.center, v = marker.direction
                    let side = CGPoint(x:-v.y,y:v.x)
                    arrow.addLines([center-v*2.3+side*2.4,center+v*1.4,center-v*2.3-side*2.4])
                    context.stroke(arrow, with:.color(.white.opacity(marker.opacity)),
                                   style:.init(lineWidth:1.8,lineCap:.round,lineJoin:.round))
                }
            }
        }.allowsHitTesting(false)
    }
}
