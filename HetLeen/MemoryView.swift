import SwiftUI
import UniformTypeIdentifiers

/// Snapshot SwiftData on the main actor. Parsing never needs the model context.
struct MemorySource: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let date: Date
    let bikeMeters: Double
    let walkMeters: Double?
    let moving: TimeInterval
    let gain: Double
    let bike: Data
    let walk: Data?
    #if DEBUG && targetEnvironment(simulator)
    private(set) var demo = false
    #endif
}

extension MemorySource {
    @MainActor init(_ saved: SavedRide) {
        self.init(title:saved.title ?? "Het Leen", date:saved.date, bikeMeters:saved.distance,
                  walkMeters:saved.walkingDistance, moving:saved.moving, gain:saved.gain,
                  bike:saved.recording, walk:saved.walkGPX)
    }

    #if DEBUG && targetEnvironment(simulator)
    static func example() -> Self {
        let start = Date(timeIntervalSince1970: 1_798_891_200)
        let loop = Track.loop
        let junction = loop.stops[12]
        let split = loop.points.firstIndex(of: junction.point) ?? loop.points.count - 1
        let arrival = start.addingTimeInterval(junction.meters / 4)
        var samples = loop.points.enumerated().map { index, point in
            Sample(point:point, time:start.addingTimeInterval(loop.chain[index] / 4 + (index > split ? 3300 : 0)),
                   elevation:nil, newSegment:index == 0)
        }
        samples.insert(Sample(point:junction.point, time:arrival.addingTimeInterval(3300),
                              elevation:nil, newSegment:true), at:split + 1)
        let walk = ParkData.walk.map { trail in
            Workout.gpx(trail.points.enumerated().map { i, point in
                Sample(point:point, time:arrival.addingTimeInterval(60 + trail.chain[i] / 1.3),
                       elevation:nil, newSegment:i == 0)
            }, title:"Het Leen", walking:true)
        }
        var source = Self(title:"Het Leen", date:start, bikeMeters:loop.length,
                          walkMeters:ParkData.walk?.length, moving:loop.length / 4, gain:36,
                          bike:Workout.gpx(samples, title:"Het Leen"), walk:walk)
        source.demo = true
        return source
    }
    #endif
}

private enum Ink {
    static let forest = Color(red:0.025, green:0.18, blue:0.15)
    static let green = Color(red:0.06, green:0.29, blue:0.23)
    static let bike = Color(red:0.66, green:0.97, blue:0.72)
    static let walk = Color(red:0.84, green:0.72, blue:1)
    static let gold = Color(red:1, green:0.76, blue:0.35)
}

/// One local projection for the two activities. Separate subpaths preserve all GPX breaks.
private struct MemoryDrawing {
    let replay: MemoryReplay
    let bike: Path
    let walk: Path
    let bounds: CGRect
    let origin: Geo
    let east: Double

    init(_ replay: MemoryReplay) {
        self.replay = replay
        let ref = replay.origin, factor = cos(ref.lat * .pi / 180) * 111195
        origin = ref
        east = factor
        func outline(_ track: Track?) -> Path {
            Path { path in
                for segment in track?.segments ?? [] {
                    for (i, p) in segment.enumerated() {
                        let point = CGPoint(x:(p.lon - ref.lon) * factor, y:(ref.lat - p.lat) * 111195)
                        if i == 0 { path.move(to:point) } else { path.addLine(to:point) }
                    }
                }
            }
        }
        bike = outline(replay.bike)
        walk = outline(replay.walk)
        bounds = bike.boundingRect.union(walk.boundingRect)
    }

    func point(_ p: Geo) -> CGPoint {
        CGPoint(x:(p.lon - origin.lon) * east, y:(origin.lat - p.lat) * 111195)
    }

    func transform(_ size: CGSize) -> CGAffineTransform {
        let scale = max(0, min((size.width - 40) / max(1,bounds.width), (size.height - 34) / max(1,bounds.height)))
        return CGAffineTransform(a:scale, b:0, c:0, d:scale,
                                 tx:size.width / 2 - bounds.midX * scale,
                                 ty:size.height / 2 - bounds.midY * scale)
    }
}

private struct MemoryPaper: View {
    var body: some View {
        LinearGradient(colors:[Ink.green, Ink.forest], startPoint:.topLeading, endPoint:.bottomTrailing)
            .overlay {
                Canvas { context, size in
                    var contour = Path()
                    for i in 0..<17 {
                        let r = CGFloat(i) * 11
                        contour.addEllipse(in:CGRect(x:-160-r, y:-112-r, width:182+r*2.2, height:116+r*1.8))
                        contour.addEllipse(in:CGRect(x:size.width-47-r, y:size.height-18-r,
                                                      width:155+r*2, height:180+r*2))
                    }
                    context.stroke(contour, with:.color(.white.opacity(0.065)), lineWidth:0.8)
                }.clipped()
            }.accessibilityHidden(true)
    }
}

private struct MemoryRoute: View {
    let drawing: MemoryDrawing
    let frame: MemoryReplay.Frame

    var body: some View {
        Canvas { ctx, size in
            let matrix = drawing.transform(size)
            let style = StrokeStyle(lineWidth:3.5, lineCap:.round, lineJoin:.round)
            func line(_ path: Path, meters: Double, total: Double, ink: Color) {
                guard total > 0 else { return }
                let route = path.applying(matrix)
                if meters < total {
                    ctx.stroke(route, with:.color(ink.opacity(0.24)), style:style)
                }
                let completed = meters >= total ? route : route.trimmedPath(from:0, to:meters / total)
                ctx.stroke(completed, with:.color(ink), style:style)
            }
            func dot(_ geo: Geo, _ radius: CGFloat, _ ink: Color) {
                let p = drawing.point(geo).applying(matrix)
                ctx.fill(Path(ellipseIn:CGRect(x:p.x-radius,y:p.y-radius,width:radius*2,height:radius*2)), with:.color(ink))
            }
            line(drawing.bike, meters:frame.bikeMeters, total:drawing.replay.bike?.length ?? 0, ink:Ink.bike)
            line(drawing.walk, meters:frame.walkMeters, total:drawing.replay.walk?.length ?? 0, ink:Ink.walk)
            for stop in drawing.replay.stops where stop.meters <= frame.bikeMeters {
                dot(stop.point,4.4,Ink.forest)
                dot(stop.point,2.6,Ink.bike)
            }
            dot(frame.point,12,Ink.gold.opacity(0.2))
            dot(frame.point,6.7,Ink.forest)
            dot(frame.point,4.7,Ink.gold)
        }.accessibilityHidden(true)
    }
}

private struct MemoryClock {
    var offset = 0.0
    var start: Date?
    var seconds = 14.0
    func fraction(_ now: Date) -> Double {
        min(1, offset + max(0, start.map { now.timeIntervalSince($0) } ?? 0) / seconds)
    }
    mutating func seek(_ value: Double) {
        start = nil
        offset = min(1, max(0,value))
    }
    mutating func toggle() {
        if start != nil { seek(fraction(.now)) }
        else {
            if offset >= 1 { offset = 0 }
            start = .now
        }
    }
}

private struct ReplayPlayer: View {
    let drawing: MemoryDrawing
    let moments: [RideMoment]
    @Binding var clock: MemoryClock
    @Binding var selected: RideMoment?
    let onSelect:(RideMoment)->Void
    @State private var paper = false

    var body: some View {
        TimelineView(.animation(minimumInterval:1 / 30, paused:clock.start == nil)) { context in
            let fraction = clock.fraction(context.date)
            let frame = drawing.replay.frame(fraction)
            VStack(spacing:0) {
                Group {
                    if paper {
                        MemoryRoute(drawing:drawing, frame:frame).padding(10).background { MemoryPaper() }
                    } else {
                        RecapMap(replay:drawing.replay,frame:frame,moments:moments,selected:selected?.id,
                                 onSelect:onSelect,fallback:{ paper = true })
                    }
                }.frame(height:246)
                HStack(spacing:12) {
                    Button {
                        selected = nil
                        clock.toggle()
                    } label: {
                        Image(systemName:clock.start != nil ? "pause.fill" : (fraction >= 1 ? "arrow.counterclockwise" : "play.fill"))
                            .font(.body.bold()).frame(width:44,height:44)
                            .foregroundStyle(Color.accent).background(Color.accent.opacity(0.11),in:.circle)
                    }.accessibilityLabel(clock.start != nil ? t("Pause","Пауза") : t("Play","Відтворити"))
                        .accessibilityIdentifier("recapPlay")
                    VStack(spacing:0) {
                        HStack {
                            if let selected {
                                Text(selected.title).lineLimit(1)
                                Spacer(minLength:6)
                                Text(selected.date,style:.time)
                            } else {
                                Label(frame.walking ? t("Walking","Пішки") : t("Cycling","Їзда"),
                                      systemImage:frame.walking ? "figure.walk" : "bicycle")
                                Spacer(minLength:6)
                                Text(distanceText(frame.walking ? frame.walkMeters : frame.bikeMeters))
                            }
                        }.font(.subheadline.weight(.semibold)).monospacedDigit()
                        Slider(value:Binding(get:{ fraction },set:{ clock.seek($0); selected = nil }),in:0...1)
                            .tint(frame.walking ? Color.violet : Color.accent)
                            .accessibilityLabel(t("Ride progress","Перебіг поїздки"))
                    }
                }.padding(.horizontal,15).padding(.top,11).padding(.bottom,7)
            }.background(Color(uiColor:.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius:24))
                .onChange(of:fraction >= 1) { if fraction >= 1 { clock.seek(1) } }
        }
    }
}

struct MemoryView: View {
    let source: MemorySource
    var saved: SavedRide? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawing: MemoryDrawing?
    @State private var failed = false
    @State private var clock = MemoryClock()
    @State private var card = false
    @State private var selected: RideMoment?
    @State private var summary: RideSummary?
    private var moments: [RideMoment] { summary?.moments ?? [] }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment:.leading,spacing:18) {
                        VStack(alignment:.leading,spacing:3) {
                            Text(source.date,format:.dateTime.weekday(.wide).day().month(.wide).year())
                                .font(.subheadline).foregroundStyle(.secondary)
                            Text(source.title).font(.largeTitle.bold()).lineLimit(2).minimumScaleFactor(0.75)
                        }.id("top")
                        if let drawing {
                            ReplayPlayer(drawing:drawing,moments:moments,clock:$clock,selected:$selected) { moment in
                                seek(moment)
                                scroll(proxy,to:"moment-\(moment.id)",anchor:.center)
                            }
                            .onDisappear { clock.seek(clock.fraction(.now)) }
                        } else if failed {
                            ContentUnavailableView(t("No recorded path","Немає записаного шляху"),
                                systemImage:"point.topleft.down.to.point.bottomright.curvepath",
                                description:Text(t("Your saved statistics and journal are below.", "Статистика та щоденник доступні нижче.")))
                        } else {
                            ProgressView().frame(maxWidth:.infinity).frame(height:250)
                        }
                        if let saved {
                            RecapStats(saved:saved,summary:summary)
                            RecapJournal(saved:saved,moments:moments) { moment in
                                seek(moment)
                                scroll(proxy,to:"top",anchor:.top)
                            }.id("journal")
                        } else { metrics }
                        if let drawing, source.bikeMeters > 1 && drawing.replay.bike == nil {
                            Text(t("Cycling trace unavailable.", "Велотрек недоступний."))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        if let drawing, source.walk != nil && drawing.replay.walk == nil {
                            Text(t("Walking trace unavailable.", "Трек прогулянки недоступний."))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        if let drawing, !drawing.replay.stops.isEmpty {
                            photos(drawing.replay) { scroll(proxy,to:"top",anchor:.top) }
                        }
                    }.padding(.horizontal,20).padding(.bottom,32)
                }
                .background(Color(uiColor:.systemGroupedBackground))
                #if DEBUG && targetEnvironment(simulator)
                .onReceive(NotificationCenter.default.publisher(for:Notification.Name("recapDemoJournal"))) { _ in
                    clock.seek(1)
                    scroll(proxy,to:"journal",anchor:.top)
                }
                .onReceive(NotificationCenter.default.publisher(for:Notification.Name("recapDemoReturn"))) { _ in
                    if let first = moments.first { seek(first) }
                    scroll(proxy,to:"top",anchor:.top)
                }
                #endif
            }
            .sheet(isPresented:$card) {
                if let drawing { MemoryShare(source:source,drawing:drawing) }
            }
            .navigationTitle(t("Ride recap","Підсумки поїздки")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button(t("Done","Готово")) { dismiss() }.accessibilityIdentifier("recapDone")
                }
                ToolbarItem(placement:.primaryAction) {
                    Button { clock.seek(clock.fraction(.now)); card = true } label: {
                        Label(t("Share card","Поділитися карткою"),systemImage:"square.and.arrow.up")
                    }.disabled(drawing == nil).accessibilityIdentifier("memoryShare")
                }
            }
        }
        .task {
            let source = source
            summary = saved?.rideSummary
            let result = await Task.detached(priority:.userInitiated) {
                try? MemoryReplay(ride:source.bike, walking:source.walk)
            }.value
            guard !Task.isCancelled else { return }
            guard let result else { failed = true; return }
            drawing = MemoryDrawing(result)
            #if DEBUG && targetEnvironment(simulator)
            if source.demo {
                clock.seconds = 6
                clock.toggle()
                do { try await Task.sleep(for:.milliseconds(7150)) } catch { return }
                clock.seek(1)
                card = true
                return
            }
            #endif
            if !reduceMotion {
                clock.seconds = 10
                try? await Task.sleep(for:.milliseconds(550))
                if !Task.isCancelled && selected == nil && clock.offset == 0 && clock.start == nil { clock.toggle() }
            } else { clock.seek(1) }
        }
        .onChange(of:phase) {
            if phase != .active { clock.seek(clock.fraction(.now)) }
        }
    }

    private func seek(_ moment:RideMoment) {
        clock.seek(moment.fraction)
        selected = moment
    }

    private func scroll(_ proxy:ScrollViewProxy, to id:String, anchor:UnitPoint) {
        withAnimation(reduceMotion ? nil : .smooth(duration:0.42)) { proxy.scrollTo(id,anchor:anchor) }
    }

    private var metrics: some View {
        HStack(spacing:10) {
            stat(t("Cycling","Велосипедом"), "bicycle", km(source.bikeMeters), Color.accent)
            if let walk = source.walkMeters, walk > 0 {
                stat(t("Walking","Пішки"), "figure.walk", distanceText(walk), Color.violet)
            }
            stat(t("Ride time","Час їзди"), "clock", duration(Int(source.moving / 60)), .secondary)
        }
    }

    private func stat(_ text: String, _ icon: String, _ value: String, _ ink: Color) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Label(text,systemImage:icon).font(.caption.weight(.medium)).foregroundStyle(ink)
            Text(value).font(.system(.title3,design:.rounded).bold())
        }.frame(maxWidth:.infinity,alignment:.leading).lineLimit(1).minimumScaleFactor(0.68)
            .accessibilityElement(children:.combine)
    }

    private func photos(_ replay: MemoryReplay, jump: @escaping () -> Void) -> some View {
        VStack(alignment:.leading, spacing:10) {
            Text(t("Places you passed","Місця на твоєму шляху")).font(.headline)
            ScrollView(.horizontal) {
                HStack(alignment:.top,spacing:12) {
                    ForEach(replay.stops) { stop in
                        Button { selected = nil; clock.seek(replay.fraction(at:stop)); jump() } label: {
                            VStack(alignment:.leading,spacing:6) {
                                Photo(key:Picture.key(stop.id)).frame(width:151,height:102)
                                    .clipShape(RoundedRectangle(cornerRadius:15))
                                    .overlay(alignment:.bottomLeading) {
                                        Text(km(stop.meters)).foregroundStyle(.white).font(.caption2.bold())
                                            .padding(.vertical,4).padding(.horizontal,8)
                                            .background(.black.opacity(0.6),in:.capsule).padding(8)
                                    }
                                Text(stop.title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.78)
                            }.frame(width:151,alignment:.leading)
                        }.buttonStyle(.plain).accessibilityHint(t("Jump to this place","Перейти до цього місця"))
                    }
                }
            }.scrollIndicators(.hidden)
            NavigationLink { Sources() } label: {
                Label(t("Guide photos & credits","Фото з путівника й автори"),systemImage:"info.circle").font(.footnote)
            }
        }
    }
}

private struct MemoryPrint: View {
    let source: MemorySource
    let drawing: MemoryDrawing

    var body: some View {
        VStack(alignment:.leading, spacing:0) {
            HStack {
                Label("Het Leen",systemImage:"leaf.fill").foregroundStyle(Ink.bike)
                Spacer()
                Text(source.date,format:.dateTime.day().month(.abbreviated).year())
            }.font(.system(size:14,weight:.medium))
            Text(source.title).font(.system(size:39,weight:.bold)).tracking(-1.5)
                .lineLimit(1).minimumScaleFactor(0.5).padding(.top,8)
            MemoryRoute(drawing:drawing,frame:drawing.replay.frame(1))
            Rectangle().fill(.white.opacity(0.25)).frame(height:1)
            HStack(spacing:12) {
                if drawing.replay.bike != nil {
                    metric(t("Cycling","Велосипедом"), "bicycle", km(source.bikeMeters), Ink.bike)
                }
                if let meters = source.walkMeters, meters > 0 {
                    metric(t("Walking","Пішки"),"figure.walk",distanceText(meters), Ink.walk)
                }
                if drawing.replay.bike != nil {
                    metric(t("Ascent","Підйом"), "mountain.2", distanceText(source.gain), Ink.gold)
                }
            }.padding(.top,17)
        }
        .foregroundStyle(.white).padding(24)
        .frame(width:360,height:450).background { MemoryPaper() }
        .environment(\.dynamicTypeSize,.medium)
    }

    private func metric(_ label: String, _ symbol: String, _ value: String, _ ink: Color) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Label(label,systemImage:symbol).foregroundStyle(ink).font(.system(size:12,weight:.semibold))
            Text(value).font(.system(size:23,weight:.bold,design:.rounded))
        }.frame(maxWidth:.infinity,alignment:.leading).lineLimit(1).minimumScaleFactor(0.64)
    }
}

private struct MemoryPNG: Transferable {
    let data: Data
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType:.png) { $0.data }.suggestedFileName("Het-Leen.png")
    }
}

private struct MemoryShare: View {
    let source: MemorySource
    let drawing: MemoryDrawing
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var png: Data?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing:22) {
                    if let image, let png {
                        let art = Image(uiImage:image)
                        art.resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius:22))
                            .accessibilityLabel(source.title + " · " + km(source.bikeMeters))
                        Text(t("The image shows your route outline, title, date and stats. Your GPX stays on this device.",
                               "На зображенні є контур маршруту, назва, дата та статистика. Файл GPX залишається на пристрої."))
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        ShareLink(item:MemoryPNG(data:png),preview:SharePreview(source.title,image:art)) {
                            Label(t("Share image","Поділитися зображенням"), systemImage:"square.and.arrow.up")
                        }.buttonStyle(Primary()).accessibilityIdentifier("shareRideImage")
                    } else if failed {
                        Text(t("Couldn’t create the image. Try again.", "Не вдалося створити зображення. Спробуйте ще раз."))
                    } else { ProgressView() }
                }.padding(22)
            }
            .navigationTitle(t("Your ride card","Картка поїздки"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button(t("Done","Готово")) { dismiss() } }
            }
        }.task {
            // Render only the chosen artwork. No location metadata or guide photos are exported.
            let renderer = ImageRenderer(content:MemoryPrint(source:source, drawing:drawing))
            renderer.scale = 3
            guard let result = renderer.uiImage, let bytes = result.pngData() else { failed = true; return }
            image = result
            png = bytes
        }
    }
}
