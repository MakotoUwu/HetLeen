import SwiftUI
import CoreLocation
import AVFAudio

struct GuideIndex: Decodable, Sendable {
    struct Section: Decodable { let start, end: Double; let street, surface: String }
    struct Place: Decodable, Hashable {
        let lat, lon: Double
        let name, kind: String
        var point: Geo { Geo(lat, lon) }
        var title: String {
            if !name.isEmpty { return name }
            switch kind {
            case "drinking_water": return t("Drinking water","Питна вода")
            case "picnic_site": return t("Picnic spot","Місце для пікніка")
            default: return t("Viewpoint","Оглядовий майданчик")
            }
        }
        var icon: String {
            switch kind {
            case "drinking_water": "drop.fill"
            case "picnic_site": "tree.fill"
            case "viewpoint": "binoculars.fill"
            case "restaurant": "fork.knife"
            default: "cup.and.saucer.fill"
            }
        }
    }
    let roads: [Section]
    let places: [Place]
    static let local: GuideIndex = {
        guard let data = try? Data(contentsOf:resource("GuideIndex.json")),
            let guide = try? JSONDecoder().decode(GuideIndex.self,from:data)
        else { return GuideIndex(roads:[], places:[]) }
        return guide
    }()

    func near(_ point:Geo) -> [Place] {
        var names = Set<String>()
        return Array(places.filter { abs($0.lat-point.lat) < 0.016 && point.meters(to:$0.point) <= 1600 }
            .sorted { point.meters(to:$0.point) < point.meters(to:$1.point) }
            .filter { names.insert($0.title).inserted }.prefix(4))
    }
    func street(after distance:Double) -> String? {
        let s = roads.first { $0.start <= distance + 18 && $0.end > distance + 18 }
        guard let s, s.end - s.start >= 30, !s.street.isEmpty else { return nil }
        return s.street
    }
    func rough(after distance:Double) -> String? {
        guard let s = roads.first(where:{ $0.end - $0.start >= 30 && $0.end > distance && $0.start <= distance+200 && ["gravel","cobble","unpaved"].contains($0.surface) }) else { return nil }
        let name = s.surface == "cobble" ? t("Cobbles","Бруківка") : s.surface == "gravel" ? t("Gravel","Гравій") : t("Unpaved","Ґрунт")
        return s.start <= distance ? name : name + " · " + distanceText(s.start-distance)
    }
}

struct TurnCue {
    var distance: Double
    var right: Bool
    var street: String?
    var title: String { right ? t("Turn right","Праворуч") : t("Turn left","Ліворуч") }
    var icon: String { right ? "arrow.turn.up.right" : "arrow.turn.up.left" }
    var spoken: String {
        let target = street.map { t(" onto "," на ") + $0 } ?? ""
        return title + target + t(" in "," через ") + "\(Int(distance.rounded()))" + t(" metres"," м")
    }
}

@MainActor @Observable final class Navigator {
    var voice = UserDefaults.standard.bool(forKey:"voiceTurns") {
        didSet {
            UserDefaults.standard.set(voice,forKey:"voiceTurns")
            if !voice { speech?.stopSpeaking(at:.immediate) }
        }
    }
    var haptic = UserDefaults.standard.object(forKey:"hapticTurns") as? Bool ?? true {
        didSet { UserDefaults.standard.set(haptic,forKey:"hapticTurns") }
    }
    var saver = UserDefaults.standard.bool(forKey:"rideSaver") {
        didSet { UserDefaults.standard.set(saver,forKey:"rideSaver") }
    }
    var discover = UserDefaults.standard.object(forKey:"discover") as? Bool ?? true {
        didSet { UserDefaults.standard.set(discover,forKey:"discover") }
    }
    var dismissed = Set<Int>()
    private(set) var surfaceNote: String?
    @ObservationIgnored private var lookup: Task<Void,Never>?
    @ObservationIgnored private var lastLookup: Double?
    @ObservationIgnored private var graph: BuilderGraph?
    @ObservationIgnored private var pack: MapPack?
    private(set) var rejoin: Track?
    private(set) var rejoinRevision = 0
    private(set) var calculating = false
    private(set) var attempted = false
    @ObservationIgnored private var origin: Geo?
    @ObservationIgnored private var reroute: Task<Void,Never>?
    @ObservationIgnored private var speech: AVSpeechSynthesizer?
    @ObservationIgnored private var lastTurn: Double?
    @ObservationIgnored private var feedback: Task<Void,Never>?

    func suspendGuidance() {
        clearRejoin()
        lookup?.cancel()
        lookup = nil; lastLookup = nil
        surfaceNote = nil
        lastTurn = nil
        feedback?.cancel()
        speech?.stopSpeaking(at:.immediate)
    }

    func reset() {
        suspendGuidance()
        graph = nil; pack = nil
        dismissed.removeAll()
    }

    func applyPower(_ gps: CLLocationManager,_ ride: Ride) {
        let efficient = saver && ride.mode == .live
        let filter: Double = efficient ? (ride.autoStopped ? 10 : 5) : kCLDistanceFilterNone
        if gps.distanceFilter != filter { gps.distanceFilter = filter }
    }

    func speak(_ phrase:String) {
        if speech == nil { speech = AVSpeechSynthesizer() }
        let cue = AVSpeechUtterance(string:phrase)
        cue.voice = AVSpeechSynthesisVoice(language:t("en-GB","uk-UA"))
        speech?.stopSpeaking(at:.immediate)
        speech?.speak(cue)
    }

    static func surfaceAhead(on track:Track, progress:Double, graph:BuilderGraph) -> String? {
        let start = track.segment(progress)
        let end = track.segmentStarts.first(where:{$0 > start}).map { track.chain[$0 - 1] } ?? track.length
        var last: String?
        for distance in stride(from:0.0, through:min(200, end - progress - 1), by:10) {
            let m = progress + distance
            let kind = graph.roughSurface(at:track.at(m),course:track.bearing(m))
            if let kind, kind == last {
                let name = kind == "cobble" ? t("Cobbles","Бруківка") : kind == "gravel" ? t("Gravel","Гравій") : t("Unpaved","Ґрунт")
                return distance <= 10 ? name : name + " · " + distanceText(distance - 10)
            }
            last = kind
        }
        return nil
    }

    private func survey(_ ride:Ride) {
        guard ride.trip != nil, !ride.autoStopped, !ride.offRoute, let p = ride.position else {
            surfaceNote = nil
            return
        }
        let progress = ride.progress
        guard lastLookup.map({ abs($0-progress) >= 10 }) ?? true else { return }
        lastLookup = progress
        if let graph, pack?.contains(p) == true {
            surfaceNote = Self.surfaceAhead(on:ride.track, progress:progress, graph:graph)
        } else if lookup == nil {
            let work = Task.detached(priority:.utility) { () -> (MapPack,BuilderGraph)? in
                guard let pack = MapPack.all().first(where:{BuilderGraph.regions.contains($0.name) && $0.contains(p)}),
                      let graph = try? BuilderGraph.load(pack.name) else { return nil }
                return (pack,graph)
            }
            lookup = Task { [weak self,weak ride] in
                let result = await work.value
                guard !Task.isCancelled, let self, let ride else { return }
                self.lookup = nil
                guard let (pack,graph) = result else { return }
                self.pack = pack
                self.graph = graph
                if ride.mode == .live && !ride.offRoute {
                    self.surfaceNote = Self.surfaceAhead(on:ride.track, progress:ride.progress, graph:graph)
                }
            }
        }
    }

    func update(_ ride: Ride) {
        guard ride.mode == .live, !ride.stale else { return }
        survey(ride)
        if ride.offRoute {
            if let p = ride.position, !calculating, origin.map({$0.meters(to:p) > 80}) ?? true {
                if let leg = rejoin, leg.match(p).offset < 28 { return }
                requestRejoin(ride, from:p)
            }
            return
        }
        if attempted { clearRejoin() }
        guard !ride.autoStopped, let cue = ride.turnCue, cue.distance < 78 else { return }
        let at = ride.progress + cue.distance
        if let lastTurn, abs(at - lastTurn) < 22 { return }
        lastTurn = at
        if voice { speak(cue.spoken) }
        guard haptic else { return }
        feedback?.cancel()
        feedback = Task { @MainActor in
            let generator = UIImpactFeedbackGenerator(style:.heavy)
            generator.impactOccurred()
            if cue.right {
                try? await Task.sleep(for:.milliseconds(220))
                if !Task.isCancelled { generator.impactOccurred() }
            }
        }
    }

    func clearRejoin() {
        reroute?.cancel()
        if rejoin != nil { rejoin = nil; rejoinRevision += 1 }
        calculating = false
        attempted = false
        origin = nil
    }

    func requestRejoin(_ ride: Ride, from p: Geo) {
        clearRejoin()
        origin = p
        attempted = true
        calculating = true
        let route = ride.track
        let progress = ride.progress
        reroute = Task { [weak self, weak ride] in
            let result = await Task.detached(priority:.userInitiated) { () -> Track? in
                let nearest = route.match(p,near:progress)
                // Stay on this leg. Do not route ahead across a gap in a GPX.
                let along = max(progress,nearest.meters)
                let index = route.segment(progress)
                let last = route.segmentStarts.first(where:{$0 > index}).map { $0-1 } ?? (route.points.count-1)
                let end = route.chain[last]
                for delta in [100.0,0,220] {
                    let goal = along + delta >= end ? route.points[last] : route.at(along+delta)
                    guard p.meters(to:goal) < 4000,
                          let path = try? BuilderGraph.rejoin(from:p, to:goal),
                          let first = path.first, let last = path.last,
                          first.meters(to:p) < 60, last.meters(to:goal) < 40,
                          let track = try? Track(points:path) else { continue }
                    return track
                }
                return nil
            }.value
            guard let self, !Task.isCancelled else { return }
            self.calculating = false
            guard let ride, ride.offRoute else { self.clearRejoin(); return }
            self.rejoin = result
            self.rejoinRevision += 1
        }
    }
}

extension Ride {
    var guidingOnRoute: Bool {
        (previewing || (mode == .live && latestFixReliable)) && !walkMap && !stale && !offRoute && accessDistance == nil
    }

    var turnCue: TurnCue? {
        guard guidingOnRoute, insideArea, next.id != 0, let bend = track.nextBend(after:progress) else { return nil }
        let street = trip == nil ? GuideIndex.local.street(after:progress + bend.meters) : nil
        return TurnCue(distance:bend.meters,right:bend.right,street:street)
    }
    var upcomingDiscovery: Checkpoint? {
        guard navigator.discover, guidingOnRoute else { return nil }
        return track.stops.first {
            let delta = $0.meters - progress
            guard delta > 45, delta <= 400, !navigator.dismissed.contains($0.id), !visited.contains($0.id),
                  track.sameLeg(progress,$0.meters) else { return false }
            if let trip { return trip.stops[$0.id].photo != nil || trip.stops[$0.id].isWalk || !trip.stops[$0.id].note.isEmpty }
            return $0.highlight
        }
    }
    var compactDiscovery: Bool { !paused && !autoStopped && (previewing || speed >= 2.5) }
}

struct NavigationAccessory: View {
    @Environment(Ride.self) private var ride
    @State private var place: Settlement?

    private var rider: Geo? {
        guard (ride.mode == .live || ride.previewing), !ride.walkMap, !ride.stale else { return nil }
        return ride.actualPosition
    }

    @ViewBuilder private var instruction: some View {
        if let cue = ride.turnCue {
            Label(cue.street ?? ride.next.title,systemImage:"signpost.right.fill")
        } else if let rough = ride.trip == nil ? GuideIndex.local.rough(after:ride.progress) : ride.navigator.surfaceNote {
            Label(rough,systemImage:"exclamationmark.triangle.fill")
        } else if ride.navigator.saver {
            Label(t("Low power","Економія"),systemImage:"leaf.fill")
        } else {
            Label(ride.next.title,systemImage:"signpost.right.fill")
        }
    }

    private func nearby(_ place:Settlement) -> some View {
        let title = t("Near ","Поруч · ") + place.name
        return HStack(spacing:4) {
            Image(systemName:"mappin").font(.caption.bold()).accessibilityHidden(true)
            Text(title)
        }
        .font(.system(.subheadline,design:.rounded,weight:.bold))
        .foregroundStyle(Color.accent)
        .padding(.horizontal,9).padding(.vertical,5)
        .background(Color.accent.opacity(0.12),in:.capsule)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(title)
        .accessibilityIdentifier("nearbySettlement")
    }

    var body: some View {
        if ride.active && !ride.walkMap {
            HStack {
                if ride.offRoute {
                    Button {
                        if let route = ride.navigator.rejoin {
                            ride.frame(route.at(route.length/2))
                        } else if let position = ride.position { ride.navigator.requestRejoin(ride,from:position) }
                    } label: {
                        if let route = ride.navigator.rejoin {
                            Label(t("Rejoin","До маршруту") + " · " + distanceText(route.length - (ride.position.map {route.match($0).meters} ?? 0)),systemImage:"arrow.triangle.turn.up.right.diamond.fill")
                        } else {
                            Text(ride.navigator.calculating ? t("Finding a way back…","Пошук шляху…") : t("Retry rejoin","Знайти шлях"))
                        }
                    }
                    .disabled(ride.navigator.calculating)
                    Spacer()
                } else {
                    // Keep a long street name readable on compact displays.
                    ViewThatFits(in:.horizontal) {
                        if let place {
                            HStack(spacing:5) {
                                instruction.fixedSize()
                                Spacer(minLength:0)
                                nearby(place).fixedSize()
                            }
                        }
                        HStack { instruction; Spacer(minLength:0) }
                    }.lineLimit(1)
                }
                Button { ride.panel = .guidanceOptions } label: {
                    Image(systemName:ride.navigator.voice ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .frame(width:32,height:35)
                }.accessibilityIdentifier("guidanceOptions")
                 .accessibilityLabel(t("Ride guidance","Підказки"))
            }
            .font(.subheadline.bold()).foregroundStyle(.primary)
            .padding(.horizontal,12).padding(.vertical,3)
            .background(.regularMaterial,in:.capsule)
            .onChange(of:rider,initial:true) { _,point in
                let next = Settlement.near(point,keeping:place)
                if place != next { place = next }
            }
        }
    }
}

struct GuidanceSettings: View {
    @Environment(Ride.self) private var ride
    @AppStorage("distanceMilestones") private var milestones = true
    var body: some View {
        @Bindable var navigator = ride.navigator
        Form {
            Section {
                Toggle(isOn:$navigator.voice) { Label(t("Spoken turns","Голосові підказки"),systemImage:"speaker.wave.2.fill") }
                if navigator.voice {
                    Button(t("Play sample","Прослухати приклад")) { navigator.speak(ride.turnCue?.spoken ?? t("Turn left in 50 metres","Через 50 метрів ліворуч")) }
                }
                Toggle(isOn:$navigator.haptic) { Label(t("Turn vibrations","Вібрація на поворотах"),systemImage:"iphone.radiowaves.left.and.right") }
                Toggle(isOn:$navigator.discover) { Label(t("Photo stops","Фотозупинки"),systemImage:"camera.fill") }
                Toggle(isOn:$milestones) {
                    Label(t("Celebrate every 5 km","Відзначати кожні 5 км"),systemImage:"flag.checkered")
                }.accessibilityIdentifier("distanceMilestones")
            } footer: {
                Text(t("One pulse for left, two for right. Turns follow the GPX shape. Check local signs.","Один сигнал ліворуч, два праворуч. Повороти за формою GPX. Зважайте на знаки."))
            }
            Section {
                Toggle(isOn:$navigator.saver) {
                    Label(t("Low power","Економія заряду"),systemImage:"leaf.fill")
                }.onChange(of:navigator.saver) { ride.applyPower() }.accessibilityIdentifier("energySaver")
                if navigator.saver {
                    Label(t("Fewer GPS updates on the bike","Менше оновлень GPS на велосипеді"),systemImage:"location.circle")
                    Label(t("Reduced map frame rate","Нижча частота кадрів карти"),systemImage:"map")
                    Label(t("Full detail on foot","Повна точність пішки"),systemImage:"figure.walk")
                }
            } header: { Text(t("Battery","Акумулятор")) }
            footer: {
                Text(t("Low power requests a location update after 5 m of movement and 10 m when stopped. Short movements may be missed.","В економному режимі поріг руху для GPS 5 м, на зупинці 10 м. Невеликі переміщення можуть не фіксуватися."))
            }
        }.navigationTitle(t("Ride guidance","Підказки")).navigationBarTitleDisplayMode(.inline)
    }
}
