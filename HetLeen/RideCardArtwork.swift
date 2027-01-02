import SwiftUI

// A single static background sits behind both exports. Rendering the map or trees
// and typography once keeps the frame loop independent of SwiftUI and UIKit.
private struct MemoryPrint: View {
    let source: MemorySource
    let cycling: Bool
    let map: CGImage?

    var body: some View {
        ZStack {
            if let map {
                mapPaper(map)
            } else {
                forest
            }
            VStack(alignment:.leading,spacing:0) {
                Text(source.date,format:.dateTime.weekday(.abbreviated).day().month(.abbreviated).year())
                    .font(.system(size:12,weight:.semibold)).tracking(0.6).foregroundStyle(.white.opacity(0.83))
                Text(source.title).font(.system(size:38,weight:.bold)).tracking(-1.4)
                    .lineLimit(1).minimumScaleFactor(0.46).padding(.trailing,map == nil ? 84 : 44).padding(.top,3)
                Spacer()
                HStack(spacing:10) {
                    if cycling { metric(t("Ride","Вело"),"bicycle",distanceText(source.bikeMeters),Color(hex:0xC4FF90)) }
                    if let meters = source.walkMeters, meters > 0 {
                        metric(t("Walk","Пішки"),"figure.walk",distanceText(meters),Color(hex:0xEAC5FF))
                    }
                    if let elapsed = source.elapsed {
                        metric(t("Total time","Усього"),"clock",recapTime(elapsed),Color(hex:0xFFCC84))
                    } else if cycling {
                        metric(t("Ascent","Підйом"),"mountain.2",distanceText(source.gain),Color(hex:0xFFCC84))
                    }
                }.padding(.bottom,13)
                Rectangle().fill(.white.opacity(0.21)).frame(height:0.7)
                HStack {
                    Label("Het Leen",systemImage:"leaf.fill")
                    Spacer()
                    if cycling && source.elapsed != nil {
                        Label(distanceText(source.gain) + t(" ascent"," підйому"),systemImage:"arrow.up.right")
                    }
                }.font(.system(size:11,weight:.semibold)).foregroundStyle(.white.opacity(0.72)).padding(.top,10)
                if map != nil {
                    Text(verbatim:"© OpenStreetMap contributors · openstreetmap.org/copyright")
                        .font(.system(size:10,weight:.medium)).lineLimit(1).minimumScaleFactor(0.85)
                        .foregroundStyle(.white.opacity(0.82)).padding(.top,6)
                }
            }.foregroundStyle(.white).padding(.horizontal,22).padding(.top,22).padding(.bottom,15)
        }
        .frame(width:360,height:450).clipped().environment(\.dynamicTypeSize,.medium)
    }

    private func mapPaper(_ image:CGImage) -> some View {
        let ink = Color(hex:0x061C22)
        return Image(decorative:image,scale:3).resizable()
            .overlay {
                LinearGradient(stops:[
                    .init(color:ink.opacity(0.96),location:0),
                    .init(color:ink.opacity(0.70),location:0.13),
                    .init(color:ink.opacity(0.02),location:0.24),
                    .init(color:ink.opacity(0.02),location:0.65),
                    .init(color:ink.opacity(0.88),location:0.76),
                    .init(color:ink,location:0.95)
                ],startPoint:.top,endPoint:.bottom)
            }
            .overlay {
                LinearGradient(stops:[
                    .init(color:ink.opacity(0.92),location:0),
                    .init(color:.clear,location:0.12),
                    .init(color:.clear,location:0.88),
                    .init(color:ink.opacity(0.92),location:1)
                ],startPoint:.leading,endPoint:.trailing)
            }
            .overlay(alignment:.topTrailing) {
                VStack(spacing:3) {
                    Text(verbatim:"N").font(.system(size:10,weight:.bold))
                    Image(systemName:"location.north.fill").font(.system(size:16))
                }.foregroundStyle(.white.opacity(0.90))
                .padding(.top,26).padding(.trailing,24)
            }
    }

    @ViewBuilder private var forest: some View {
        LinearGradient(stops:[
            .init(color:Color(hex:0x093734),location:0),
            .init(color:Color(hex:0x2A6661),location:0.32),
            .init(color:Color(hex:0xDBB777),location:0.68),
            .init(color:Color(hex:0x092E2B),location:1)
        ],startPoint:.top,endPoint:.bottom)
        Canvas { c,_ in
            let sun = CGPoint(x:302,y:61)
            c.fill(Path(ellipseIn:CGRect(x:202,y:-39,width:200,height:200)),with:.radialGradient(
                Gradient(colors:[Color(hex:0xFFC582).opacity(0.30),.clear]),center:sun,startRadius:8,endRadius:100))
            c.fill(Path(ellipseIn:CGRect(x:279,y:38,width:46,height:46)),
                   with:.linearGradient(Gradient(colors:[Color(hex:0xFFF1BF),Color(hex:0xFFAC65)]),
                                        startPoint:CGPoint(x:302,y:38),endPoint:CGPoint(x:302,y:84)))
            // Decorative silhouettes only. The line above them comes from GPS.
            for (i,hex) in [0x497970,0x285E58,0x124843,0x08352F,0x062C28].enumerated() {
                let n = Double(i)
                let stride = 1.8 + n * 1.45
                var ridge = Path()
                ridge.move(to:CGPoint(x:-12,y:455))
                for k in 0...Int(390/stride) {
                    let x = Double(k)*stride-12
                    let t = abs(x-180)/180
                    let y = 239 + n*33 - t*t*(52 - n*3) + sin(x/51 + n*2.1)*17 + cos(x/25+n)*3
                    let h = (4+n*4.8)*(0.48 + abs(sin(Double(k*139+i*17)))*(0.55+t*t*1.75))
                    ridge.addLine(to:CGPoint(x:x,y:y))
                    for j in 0..<3 {
                        let a = Double(j)
                        ridge.addLine(to:CGPoint(x:x+stride*(0.15+a*0.1),y:y-h*(0.10+a*0.23)))
                        ridge.addLine(to:CGPoint(x:x+stride*(0.02+a*0.09),y:y-h*(0.08+a*0.23)))
                    }
                    ridge.addLine(to:CGPoint(x:x+stride/2,y:y-h))
                    for j in (0..<3).reversed() {
                        let a = Double(j)
                        ridge.addLine(to:CGPoint(x:x+stride*(0.98-a*0.09),y:y-h*(0.08+a*0.23)))
                        ridge.addLine(to:CGPoint(x:x+stride*(0.85-a*0.1),y:y-h*(0.10+a*0.23)))
                    }
                    ridge.addLine(to:CGPoint(x:x+stride,y:y))
                }
                ridge.addLine(to:CGPoint(x:378,y:455))
                ridge.closeSubpath()
                c.fill(ridge,with:.color(Color(hex:hex)))
            }
        }
    }

    private func metric(_ label: String, _ symbol: String, _ value: String, _ ink: Color) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Label(label,systemImage:symbol).foregroundStyle(ink).font(.system(size:13,weight:.semibold))
            Text(value).font(.system(size:22,weight:.bold,design:.rounded)).monospacedDigit()
        }.frame(maxWidth:.infinity,alignment:.leading).lineLimit(1).minimumScaleFactor(0.60)
    }
}

struct RideCardArtwork: Sendable {
    private let background: CGImage
    private let replay: MemoryReplay
    private let bike: [CGPoint]
    private let walk: [CGPoint]
    private let stops: [CGPoint]
    private let mapped: Bool

    @MainActor init?(source:MemorySource, drawing:MemoryDrawing, map:RideCardMap? = nil) {
        let renderer = ImageRenderer(content:MemoryPrint(source:source,cycling:drawing.replay.bike != nil,map:map?.image))
        renderer.isOpaque = true
        renderer.scale = 3
        guard let image = renderer.cgImage else { return nil }
        background = image
        replay = drawing.replay
        mapped = map != nil
        if let map {
            bike = map.bike
            walk = map.walk
            stops = map.stops
        } else {
            var matrix = drawing.transform(CGSize(width:350,height:272))
            matrix.tx += 5
            matrix.ty += 82
            func project(_ p:Geo) -> CGPoint { drawing.point(p).applying(matrix) }
            bike = drawing.replay.bike?.points.map(project) ?? []
            walk = drawing.replay.walk?.points.map(project) ?? []
            stops = drawing.replay.stops.map { project($0.point) }
        }
    }

    // Draw in native bitmap coordinates. Route projection uses screen coordinates.
    func draw(_ c:CGContext, fraction:Double) {
        c.saveGState()
        defer { c.restoreGState() }
        let width = CGFloat(c.width), height = CGFloat(c.height)
        c.draw(background,in:CGRect(x:0,y:0,width:width,height:height))
        c.translateBy(x:0,y:height)
        c.scaleBy(x:width/360,y:-height/450)
        if !mapped {
            // A slow glide in the sky keeps the last beat alive after arrival.
            c.setStrokeColor(gray:1,alpha:0.72)
            c.setLineWidth(0.9)
            for i in 0..<3 {
                let phase = 2 * Double.pi * fraction
                let wing = 1.3 + 1.1*cos(5*phase + Double(i))
                let x = 242 + Double(i)*10 + (1-fraction)*52
                let y = [76.0,67,70][i] - 11*(1-fraction) + sin(phase+Double(i))*1.5
                c.move(to:CGPoint(x:x-4,y:y-wing))
                c.addQuadCurve(to:CGPoint(x:x,y:y+1),control:CGPoint(x:x-1,y:y-wing*0.8))
                c.addQuadCurve(to:CGPoint(x:x+4,y:y-wing),control:CGPoint(x:x+1,y:y-wing*0.8))
                c.strokePath()
            }
        }
        let travel = min(1,max(0,(fraction-0.035)/0.79))
        let progress = travel - 0.11 * sin(2 * .pi * travel)
        let frame = replay.frame(progress)
        let ink = CGColor(red:0.018,green:0.14,blue:0.13,alpha:0.85)
        let lime = CGColor(red:0.77,green:1,blue:0.56,alpha:1)
        let violet = CGColor(red:0.91,green:0.72,blue:1,alpha:1)
        let cream = CGColor(red:1,green:0.97,blue:0.82,alpha:1)
        func dot(_ p:CGPoint,_ r:CGFloat,_ color:CGColor) {
            c.setFillColor(color)
            c.fillEllipse(in:CGRect(x:p.x-r,y:p.y-r,width:2*r,height:2*r))
        }
        c.setLineCap(.round)
        c.setLineJoin(.round)
        @discardableResult
        func line(_ track:Track?,_ points:[CGPoint],_ meters:Double,_ color:CGColor,_ stroke:CGFloat) -> CGPoint? {
            guard let track, !points.isEmpty else { return nil }
            let end = meters >= track.length ? points.count-1 : track.segment(meters)
            let path = CGMutablePath()
            var next = 0
            for i in 0...end {
                if next < track.segmentStarts.count && i == track.segmentStarts[next] {
                    path.move(to:points[i])
                    next += 1
                } else { path.addLine(to:points[i]) }
            }
            if end+1 < points.count && !track.isGap(before:end+1) && meters > track.chain[end] {
                let f = (meters-track.chain[end]) / max(0.001,track.chain[end+1]-track.chain[end])
                let a = points[end], b = points[end+1]
                path.addLine(to:CGPoint(x:a.x+(b.x-a.x)*f,y:a.y+(b.y-a.y)*f))
            }
            // The animated marker and stroke share the same projected
            // endpoint, including where a GPX segment resumes after a gap.
            let tip = path.currentPoint
            c.addPath(path)
            c.setStrokeColor(ink)
            c.setLineWidth(stroke+2.1)
            c.strokePath()
            c.addPath(path)
            c.setStrokeColor(color)
            c.setLineWidth(stroke)
            c.strokePath()
            return tip
        }
        if progress < 1 {
            c.setAlpha(0.23)
            line(replay.bike,bike,replay.bike?.length ?? 0,cream,1.5)
            line(replay.walk,walk,replay.walk?.length ?? 0,cream,1.5)
            c.setAlpha(1)
        }
        let rideTip = line(replay.bike,bike,frame.bikeMeters,lime,3.6)
        for (index,stop) in replay.stops.enumerated() where stop.meters <= frame.bikeMeters {
            dot(stops[index],4,ink)
            dot(stops[index],2.1,cream)
        }
        let walkTip = line(replay.walk,walk,frame.walkMeters,violet,4)
        guard let p = frame.walking ? walkTip : rideTip else { return }
        let r = 10 + 4 * (1-cos(2 * .pi * fraction * 5))
        dot(p,r,cream.copy(alpha:0.22) ?? cream)
        dot(p,7,ink)
        dot(p,5.3,cream)
        dot(p,3.3,frame.walking ? violet : lime)
    }

    func still() -> CGImage? {
        guard let c = CGContext(data:nil,width:1080,height:1350,bitsPerComponent:8,bytesPerRow:0,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        draw(c,fraction:1)
        return c.makeImage()
    }

    func export(to url:URL) async throws {
        try await RideCardMovie.export(to:url,width:864,height:1080,frames:210,fps:30) { context,fraction in
            draw(context,fraction:fraction)
        }
    }
}
