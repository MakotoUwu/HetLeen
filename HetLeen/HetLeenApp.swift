import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import MapKit

@main
struct HetLeenApp: App {
    #if DEBUG && targetEnvironment(simulator)
    @State private var ride = SimulatorReview.sections.isEmpty ? Ride() : Ride(testFile:URL.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    private let ephemeral = !SimulatorReview.sections.isEmpty
    #else
    @State private var ride = Ride()
    private let ephemeral = false
    #endif
    var body: some Scene {
        WindowGroup {
            Home().environment(ride)
                .tint(Color.accent)
                .onOpenURL { url in Task { await openTripFile(url,ride:ride) } }
        }
        .modelContainer(for: SavedRide.self, inMemory:ephemeral)
    }
}
extension Color {
    static var accent: Color {
        Color(UIColor { t in
            t.userInterfaceStyle == .dark ? UIColor(red:0.34,green:0.86,blue:0.68,alpha:1) :
            UIColor(red:0.02,green:0.41,blue:0.30,alpha:1)
        })
    }
}
struct Home: View {
    @Environment(\.modelContext) private var context
    @Environment(Ride.self) var ride
    @Environment(\.scenePhase) var phase
    @AppStorage("awake") private var keepScreenAwake = true
    private var needsClock: Bool {
        #if DEBUG && targetEnvironment(simulator)
        if !SimulatorReview.sections.isEmpty { return false }
        #endif
        return phase == .active && ride.active && !ride.previewing
    }
    private var shouldAnimate: Bool {
        phase == .active && ride.previewing && ride.playing && !ride.walkMap && ride.tab == 0 && ride.panel == nil
    }
    var body: some View {
        @Bindable var ride = ride
        TabView(selection: $ride.tab) {
            Tab(t("Map","Карта"),systemImage:"map.fill",value:0) {
                Dashboard()
                    .toolbar(ride.showTabs ? .visible : .hidden, for:.tabBar)
                    .toolbarBackground(Color(uiColor:.systemBackground),for:.tabBar)
                    .toolbarBackground(.visible,for:.tabBar)
            }
            Tab(t("Routes","Маршрути"),systemImage:"point.topleft.down.to.point.bottomright.curvepath.fill",value:4) {
                NavigationStack { TripsView() }
            }
            Tab(t("Plan","План"),systemImage:"list.bullet.below.rectangle",value:1) { if ride.trip == nil { Timeline() } else { TripPlanView() } }
            Tab(t("Highlights","Місця"),systemImage:"camera.fill",value:2) { if let trip = ride.trip { CustomHighlights(trip:trip) } else { Highlights() } }
            Tab(t("Rides","Поїздки"),systemImage:"clock.arrow.circlepath",value:3) { History() }
        }
        #if DEBUG && targetEnvironment(simulator)
        .task { await SimulatorReview.run(ride,context) }
        #endif
        .sheet(item:$ride.panel) { panel in
            NavigationStack {
                Group {
                    switch panel {
                    case .tripStop(let i): TripStopView(index:i)
                    case .parking: ParkingView()
                    case .sights: SightsList()
                    case .sight(let sight):
                        SightDetail(sight:sight).presentationDetents([.height(530),.large])
                    case .nearby: ExploreNearby()
                    case .maps: MapOptions()
                    case .meetup: MeetupView()
                    case .guidanceOptions: GuidanceSettings()
                    case .checkpoint(let i):
                        if ride.trip != nil { TripStopView(index:i) }
                        else if Track.loop.stops.indices.contains(i) { StopSheet(stop:Track.loop.stops[i]) }
                    case .park: ParkGuide()
                    case .landmark(let landmark): ParkGuide(landmark:landmark)
                    case .settings: Settings(awake:$keepScreenAwake)
                    case .plan: ScheduleEditor()
                    case .lunch: Lunch()
                    case .rental: Rental()
                    case .detail: Statistics()
                    case .sources: Sources()
                    case .gps: LocationHelp()
                    }
                }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.topBarTrailing) {
                        Button { ride.panel = nil } label: { Image(systemName:"xmark") }
                            .accessibilityLabel(t("Close","Закрити")).accessibilityIdentifier("closeSheet")
                    }
                }
            }
            .presentationDragIndicator(.visible)
        }
        .sheet(item:$ride.finishedRide) { item in
            MemoryView(source:MemorySource(item),saved:item)
        }
        .onChange(of:ride.mode,initial:true) { RideStatus.shared.sync(ride,force:true) }
        // A traffic stop is still a live ride. Leave the system idle timer
        // alone when paused, on foot, previewing or away from the app.
        .onChange(of:phase == .active && ride.mode == .live && keepScreenAwake,initial:true) { _,awake in
            UIApplication.shared.isIdleTimerDisabled = awake
        }
        .alert(t("Het Leen","Het Leen"),isPresented:Binding(get:{ride.message != nil},set:{ if !$0 { ride.message = nil } })) {
            Button("OK") { ride.message = nil }
        } message: { Text(ride.message ?? "") }
        .onChange(of:phase) {
            if phase != .active { ride.persist() }
            else { ride.tick(); ride.applyPower() }
        }
        .task(id:needsClock ? (ride.paused ? 2 : 1) : 0) {
            guard needsClock else { return }
            while !Task.isCancelled {
                ride.tick()
                // Keep ETAs current during a pause without a per-second redraw.
                let delay = ride.paused ? 60 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy:60) : 1
                try? await Task.sleep(for:.seconds(delay))
            }
        }
        .task(id:shouldAnimate) {
            guard shouldAnimate else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for:.milliseconds(100)) } catch { return }
                ride.advance(0.1)
            }
        }
    }
}
struct Primary: ButtonStyle {
    var secondary = false
    func makeBody(configuration:Configuration) -> some View {
        configuration.label.font(.system(.headline,design:.rounded).weight(.bold))
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth:.infinity,minHeight:54)
            .foregroundStyle(secondary ? Color.accent : .white)
            .background(secondary ? Color.accent.opacity(0.11) : Color.pine, in:.capsule)
            .opacity(configuration.isPressed ? 0.73 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}
struct Disk: View {
    var symbol: String
    var label: String
    var selected = false
    var body: some View {
        Image(systemName:symbol).font(.system(size:18,weight:.semibold))
            .foregroundStyle(selected ? Color.white : Color.primary)
            .frame(width:46,height:46)
            .background(selected ? Color.pine : Color(uiColor:.systemBackground),in:Circle())
            .shadow(color:.black.opacity(0.15),radius:6,y:2)
            .accessibilityLabel(label)
    }
}
struct NumberBadge: View {
    let number: Int
    var size: Double = 32
    var filled = false
    var body: some View {
        Text("\(number)").font(.system(size:size*0.46,weight:.heavy,design:.rounded))
            .foregroundStyle(filled ? .white : Color.pine)
            .frame(width:size,height:size)
            .background(filled ? Color.pine : Color.white, in:Circle())
            .overlay(Circle().strokeBorder(filled ? Color.white : Color.pine,lineWidth:size*0.075))
            .accessibilityLabel(t("Junction","Вузол")+" \(number)")
    }
}

struct Photo: View {
    let key: String
    var body: some View {
        GeometryReader { geo in
            if let image = UIImage(named:"Offline/"+key+".jpg") {
                Image(uiImage:image).resizable().scaledToFill()
                    .frame(width:geo.size.width,height:geo.size.height).clipped()
            } else {
                Color.pine.overlay { Image(systemName:"tree.fill").foregroundStyle(.white.opacity(0.65)) }
            }
        }.accessibilityHidden(true)
    }
}

struct LocationHelp: View {
    var body: some View {
        ContentUnavailableView {
            Label(t("Location is off","Геолокацію вимкнено"),systemImage:"location.slash")
        } description: {
            Text(t("Allow precise location while using Het Leen, then resume the ride. Preview works without GPS.","Дозвольте точну геолокацію під час використання Het Leen і поновіть поїздку. Перегляд працює без GPS."))
        } actions: {
            Link(t("Open Settings","Відкрити параметри"),destination:URL(string:UIApplication.openSettingsURLString)!)
        }
    }
}
