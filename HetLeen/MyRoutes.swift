import SwiftUI
import UniformTypeIdentifiers

/// Offline, shape-only thumbnails. Project each segment independently so
/// recordings with a gap never gain a fictitious shortcut in the library.
struct RouteOutline: Sendable {
    var lines = [[CGPoint]]()
    var walks = [CGPoint]()
    init(_ trip:Trip?) {
        guard let trip else { return }
        let points = trip.track.points
        let latitude = points[0].lat * .pi/180
        let scale = max(0.001,cos(latitude))
        var west = points[0].lon, east = west, south = points[0].lat, north = south
        for point in points {
            west = min(west,point.lon); east = max(east,point.lon)
            south = min(south,point.lat); north = max(north,point.lat)
        }
        let span = max(0.000001, (east-west)*scale, north-south)
        func xy(_ point:Geo) -> CGPoint {
            CGPoint(x:0.5+(point.lon-(west+east)*0.5)*scale/span, y:0.5+((south+north)*0.5-point.lat)/span)
        }
        for leg in trip.track.segments where leg.count > 1 {
            let step = max(1,Int(ceil(Double(leg.count)/360)))
            var line = stride(from:0,to:leg.count-1,by:step).map { xy(leg[$0]) }
            line.append(xy(leg[leg.count-1]))
            lines.append(line)
        }
        walks = trip.stops.filter(\.isWalk).map { xy(trip.track.at($0.meters)) }
    }
}

struct RouteThumbnail: View {
    let outline: RouteOutline
    var body: some View {
        Canvas { ctx,size in
            func pixel(_ p:CGPoint)->CGPoint {
                .init(x:11+p.x*(size.width-22),y:11+p.y*(size.height-22))
            }
            for x in stride(from:5, to:size.width, by:9) {
                for y in stride(from:5, to:size.height, by:9) {
                    ctx.fill(Path(ellipseIn:CGRect(x:x,y:y,width:1.3,height:1.3)),with:.color(.accent.opacity(0.16)))
                }
            }
            for line in outline.lines {
                var path = Path()
                path.addLines(line.map(pixel))
                ctx.stroke(path,with:.color(Color.accent),style:StrokeStyle(lineWidth:2.8,lineCap:.round,lineJoin:.round))
            }
            func dot(_ point:CGPoint,_ color:Color) {
                let p = pixel(point)
                let path = Path(ellipseIn:CGRect(x:p.x-4.5,y:p.y-4.5,width:9,height:9))
                ctx.fill(path,with:.color(color))
                ctx.stroke(path,with:.color(.white),lineWidth:1.4)
            }
            if let start = outline.lines.first?.first { dot(start,.pine) }
            for point in outline.walks { dot(point,.violet) }
        }
        .frame(width:82,height:82).background(Color.accent.opacity(0.09),in:RoundedRectangle(cornerRadius:18))
        .accessibilityHidden(true)
    }
}

struct TripsView: View {
    @Environment(Ride.self) private var ride
    @State private var inbox = TripInbox.shared
    @State private var summaries: [TripLibrary.Summary] = []
    @State private var importing = false
    private enum BuilderLaunch: Int, Identifiable {
        case plan, demo
        var id: Int { rawValue }
    }
    @State private var building: BuilderLaunch?
    @State private var loading = false
    @State private var deleting: TripLibrary.Summary?
    @State private var query = ""
    @State private var withWalks = false
    @State private var issue: String?
    @AppStorage("packVersion") private var version = 0
    private var matches: [TripLibrary.Summary] {
        summaries.filter { (!$0.keywords.isEmpty && (query.isEmpty || $0.keywords.localizedCaseInsensitiveContains(query))) &&
            (!withWalks || $0.walkCount > 0) }
    }
    private var originalVisible:Bool {
        (query.isEmpty || "Het Leen Eeklo Kwadenbos Beirtjesbrug".localizedCaseInsensitiveContains(query)) &&
        (!withWalks || ride.plan.walkMinutes > 0)
    }
    var body: some View {
        List {
            if ride.active {
                Button { ride.tab = 0 } label: {
                    Label(t("Back to the current ride","До поточної поїздки"),systemImage:"arrow.uturn.left")
                }
                let walks = ride.mappedWalks
                if !walks.isEmpty {
                    Section(t("Walks on this route","Прогулянки на маршруті")) {
                        ForEach(walks, id: \.stop.id) { walk in
                            Button { ride.showWalkRoute(at:walk.stop.id) } label: {
                                HStack(spacing:12) {
                                    Image(systemName:"figure.walk").foregroundStyle(Color.violet)
                                    Text(walk.subtitle).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                    Spacer()
                                    Image(systemName:"map").foregroundStyle(Color.violet)
                                }.padding(.vertical,6)
                            }
                            .accessibilityHint(t("Show this walking route on the map.","Показати цю прогулянку на карті."))
                            .accessibilityIdentifier("routeWalk-\(walk.stop.id)")
                        }
                    }
                }
                Text(t("Finish the ride or preview to switch routes.","Завершіть поїздку або перегляд, щоб змінити маршрут."))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Group {
                actions
                if !summaries.isEmpty {
                    Picker(t("Filter routes","Фільтр маршрутів"),selection:$withWalks) {
                        Text(t("All routes","Усі маршрути")).tag(false)
                        Text(t("Ride & walk","Вело й пішки")).tag(true)
                    }.pickerStyle(.segmented).listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top:0,leading:0,bottom:0,trailing:0))
                        .accessibilityIdentifier("walkFilter")
                }
                if !matches.isEmpty {
                    Section(t("Saved on this iPhone","На цьому iPhone")) {
                        ForEach(Array(matches.enumerated()),id:\.element.id) { i,row in
                            saved(row,index:i)
                        }
                    }
                }
                if originalVisible { guide }
                if !originalVisible && matches.isEmpty {
                    ContentUnavailableView.search(text:query)
                }
            }.disabled(ride.active || loading)
        }
        .listSectionSpacing(15)
        .navigationTitle(t("My routes","Мої маршрути"))
        .searchable(text:$query, placement:.navigationBarDrawer(displayMode:.automatic),
                    prompt:t("Route or stop","Маршрут або зупинка"))
        .overlay { if loading { ProgressView().controlSize(.large).padding(24).background(.regularMaterial,in:.circle) } }
        .task(id:version) { await refresh() }
        .confirmationDialog(t("Delete this route?","Видалити цей маршрут?"),
                            isPresented:Binding(get:{ deleting != nil }, set:{ if !$0 { deleting = nil } }),
                            titleVisibility:.visible, presenting:deleting) { entry in
            Button(t("Delete","Видалити"),role:.destructive) { delete(entry) }
        } message: { Text($0.title) }
        .fileImporter(isPresented:$importing,allowedContentTypes:[.item]) { result in
            if case let .success(url) = result { load { try TripLibrary.loadFile(url) } }
        }
        .sheet(item:$inbox.pending,onDismiss:{ Task { await refresh() } }) { trip in
            TripEditor(trip:trip)
        }
        .fullScreenCover(item:$building,onDismiss:{ Task { await refresh() } }) { launch in
            BuilderView(demo:launch == .demo)
        }
        #if DEBUG && targetEnvironment(simulator)
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name("builderDemo"))) { _ in
            guard !ride.active, building == nil else { return }
            building = .demo
        }
        #endif
        .alert(t("My routes","Мої маршрути"),isPresented:Binding(get:{issue != nil},set:{ if !$0 { issue = nil } })) {
            Button("OK",role:.cancel) {}
        } message: { Text(issue ?? "") }
    }

    private var actions: some View {
        Section {
            Button { building = .plan } label: {
                Label(t("Build a route","Створити маршрут"),systemImage:"point.topleft.down.to.point.bottomright.curvepath.fill")
            }.buttonStyle(Primary()).accessibilityIdentifier("tripBuild")
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
            Button { importing = true } label: {
                Label(t("Import GPX or trip","Імпорт GPX або поїздки"),systemImage:"square.and.arrow.down")
            }.buttonStyle(Primary(secondary:true)).accessibilityIdentifier("tripImport")
                .listRowInsets(EdgeInsets(top:8,leading:0,bottom:0,trailing:0)).listRowBackground(Color.clear).listRowSeparator(.hidden)
            Link(destination:URL(string:"https://cycle.travel/map")!) {
                HStack(spacing:5) {
                    Text(t("Plan on cycle.travel","Спланувати в cycle.travel"))
                    Image(systemName:"arrow.up.right").font(.caption.bold())
                }.font(.subheadline.weight(.medium)).frame(maxWidth:.infinity)
            }.listRowBackground(Color.clear).listRowSeparator(.hidden)
        } footer: {
            if summaries.isEmpty {
                Text(t("Plan a ride with walks offline in Eeklo, Gent or Mechelen. Import GPX for other areas.",
                       "Плануйте велопоїздки з прогулянками офлайн в Екло, Генті й Мехелені. Для інших місць імпортуйте GPX."))
            }
        }
    }

    private var guide: some View {
        Section(t("Included guide","Вбудований маршрут")) {
            Button {
                ride.selectTrip(nil)
            } label: {
                HStack(spacing:14) {
                    Photo(key:"park").frame(width:82,height:82).clipShape(RoundedRectangle(cornerRadius:18))
                    VStack(alignment:.leading,spacing:6) {
                        title("Het Leen", active:!ride.browsing && ride.trip == nil)
                        stats(Track.loop.length, ride.plan.walkMinutes > 0 ? ParkData.walk?.length ?? 0 : 0,
                              ride.plan.walkMinutes > 0 ? 1 : 0)
                        Label("Eeklo   ·   " + duration(ride.plan.finish-ride.plan.departure),systemImage:"clock")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.vertical,4).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("tripBuiltIn")
            Button {
                let plan = ride.plan
                load { try TripLibrary.copyOfGuide(plan:plan) }
            } label: {
                Label(t("Customize Het Leen","Налаштувати Het Leen"),systemImage:"doc.on.doc")
                    .font(.subheadline.weight(.semibold))
            }.accessibilityIdentifier("tripCustomize")
        }
    }

    private func title(_ name:String, active:Bool) -> some View {
        HStack {
            Text(name).font(.headline).foregroundStyle(.primary).lineLimit(2)
            Spacer(minLength:0)
            if active {
                Image(systemName:"checkmark.circle.fill").foregroundStyle(Color.accent)
                    .accessibilityLabel(t("Current route","Поточний маршрут"))
            }
        }
    }

    private func stats(_ length:Double,_ walk:Double,_ count:Int) -> some View {
        HStack(spacing:12) {
            Label(km(length),systemImage:"bicycle").foregroundStyle(Color.accent)
            if count > 0 {
                Label(walk > 0 ? distanceText(walk) : t("Free walk","Вільна прогулянка"),
                      systemImage:"figure.walk").foregroundStyle(.purple)
            }
        }.labelStyle(TightLabel()).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.78)
    }

    private func saved(_ row:TripLibrary.Summary, index:Int) -> some View {
        HStack(spacing:4) {
            Button {
                load(action:.open) { try TripLibrary.read(row.id) }
            } label: {
                HStack(spacing:12) {
                    RouteThumbnail(outline:row.outline)
                    VStack(alignment:.leading,spacing:6) {
                        title(row.title,active:!ride.browsing && ride.trip?.id == row.id)
                        if row.length > 0 {
                            stats(row.length,row.walkLength,row.walkCount)
                            HStack(spacing:10) {
                                Label(duration(row.minutes),systemImage:"clock")
                                Label(String(row.stopCount),systemImage:"mappin")
                                if row.walkCount > 0 { Label(String(row.walkCount),systemImage:"figure.walk") }
                            }.labelStyle(TightLabel()).font(.caption).foregroundStyle(.secondary)
                            if !row.offline {
                                Label(t("Check offline maps","Перевірте офлайн-карти"),systemImage:"exclamationmark.triangle")
                                    .foregroundStyle(.orange).font(.caption)
                            }
                        }
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("tripLibrary-\(index)")
            Menu {
                Button { load { try TripLibrary.read(row.id) } } label: {
                    Label(t("Edit","Змінити"),systemImage:"pencil")
                }.accessibilityIdentifier("routeEdit")
                Button { load(action:.copy) { try TripLibrary.read(row.id) } } label: {
                    Label(t("Duplicate","Дублювати"),systemImage:"doc.on.doc")
                }.accessibilityIdentifier("routeDuplicate")
                Button(role:.destructive) { deleting = row } label: {
                    Label(t("Delete","Видалити"),systemImage:"trash")
                }
            } label: {
                Image(systemName:"ellipsis").frame(width:36,height:46).contentShape(Rectangle())
            }.buttonStyle(.borderless).accessibilityLabel(t("Route options","Параметри маршруту"))
                .accessibilityIdentifier("routeOptions-\(index)")
        }.padding(.vertical,5)
        .swipeActions {
            Button(t("Delete","Видалити"),role:.destructive) { deleting = row }
        }
    }

    private enum Action { case open, edit, copy }
    private func load(action:Action = .edit, _ read:@escaping @Sendable () throws -> Trip) {
        guard !loading, !ride.active else { return }
        loading = true
        Task {
            defer { loading = false }
            do {
                var trip = try await Task.detached(priority:.userInitiated,operation:read).value
                guard !ride.active, inbox.pending == nil else { return }
                switch action {
                case .open: ride.selectTrip(trip,savedInLibrary:true)
                case .edit:
                    Ride.migrateVisits(for:trip)
                    inbox.pending = trip
                case .copy:
                    trip.id = UUID()
                    trip.title = String(trip.title.prefix(90)) + t(" · Copy"," · Копія")
                    inbox.pending = trip
                }
            } catch { issue = error.localizedDescription }
        }
    }

    private func delete(_ entry:TripLibrary.Summary) {
        guard !ride.active else { return }
        do {
            if entry.id == ride.trip?.id {
                ride.selectTrip(nil)
                guard ride.trip == nil else { throw TripIssue.storage }
                ride.browseMap()
                ride.tab = 4
            }
            try TripLibrary.remove(entry.id)
            for prefix in ["visits.","standaloneBike."] {
                UserDefaults.standard.removeObject(forKey:prefix + entry.id.uuidString)
            }
            summaries.removeAll { $0.id == entry.id }
            if summaries.isEmpty { withWalks = false }
        } catch { issue = error.localizedDescription }
    }

    private func refresh() async {
        do {
            let rows = try await Task.detached { try TripLibrary.summaries() }.value
            if !Task.isCancelled { summaries = rows }
        } catch { issue = error.localizedDescription }
    }
}
