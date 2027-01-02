import SwiftUI

struct BuilderView: View {
    let demo: Bool
    var layers = MapLayerSettings()
    @Environment(Ride.self) private var ride
    @Environment(\.dismiss) private var dismiss
    @State private var region = "Eeklo"
    @State private var graph: BuilderGraph?
    @State private var pack: MapPack?
    @State private var draft = BuilderDraft()
    @State private var result = BuilderResult()
    @State private var undo = [BuilderDraft]()
    @State private var recenter = 0
    @State private var selected: BuilderPin?
    @State private var info = false
    @State private var closing = false
    @State private var naming = false
    @State private var title = ""
    @State private var busy = false
    @State private var issue: String?

    private var walking: Bool { draft.activeWalk != nil }
    private var last: Int { draft.stops.count-1 }
    private var isLoop: Bool { last > 0 && draft.stops.first?.bike == draft.stops.last?.bike }
    private func suggestedTitle(_ draft:BuilderDraft) -> String {
        let hasWalk = draft.stops.contains { !$0.walk.isEmpty }
        return region + (hasWalk ? t(" · Ride & walk"," · Вело й пішки") : t(" · Ride"," · Велопоїздка"))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing:0) {
                canvas
                dock
            }
            .navigationTitle(walking ? t("Plan a walk","План прогулянки") : t("Build a route","Створити маршрут"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button {
                        if draft.stops.isEmpty { dismiss() } else { closing = true }
                    } label: {
                        Image(systemName:"xmark").accessibilityLabel(t("Close","Закрити"))
                    }.disabled(busy).accessibilityIdentifier("builderClose")
                }
                ToolbarItem(placement:.confirmationAction) {
                    Button(t("Save","Зберегти")) {
                        if title.isEmpty { title = suggestedTitle(draft) }
                        naming = true
                    }.disabled(result.trip == nil || busy).accessibilityIdentifier("builderSave")
                }
            }
        }
        .task(id:region) { await open() }
        .sheet(isPresented:$info) { help }
        .confirmationDialog(t("Discard this route?","Відхилити цей маршрут?"),isPresented:$closing,titleVisibility:.visible) {
            Button(t("Discard","Відхилити"),role:.destructive) { dismiss() }
        }
        .confirmationDialog(t("Edit point","Змінити точку"),isPresented:Binding(
            get:{ selected != nil },set:{ if !$0 { selected = nil } }),titleVisibility:.visible,presenting:selected
        ) { pin in
            if pin.via == nil && draft.stops.indices.contains(pin.stop) {
                let stop = draft.stops[pin.stop]
                Button(stop.walk.isEmpty ? t("Add walk here","Додати прогулянку тут") : t("Edit walk","Змінити прогулянку")) {
                    beginWalk(pin.stop)
                }
                if !stop.walk.isEmpty {
                    Button(t("Remove walk","Вилучити прогулянку"),role:.destructive) {
                        change { $0.stops[pin.stop].walk = []; $0.activeWalk = nil }
                    }
                }
            }
            Button(t("Remove point","Вилучити точку"),role:.destructive) { change { $0.remove(pin) } }
            Button(t("Cancel","Скасувати"),role:.cancel) {}
        }
        .alert(t("Save route","Зберегти маршрут"),isPresented:$naming) {
            TextField(t("Route name","Назва маршруту"),text:$title)
            Button(t("Save & open","Зберегти й відкрити"),action:save)
            Button(t("Cancel","Скасувати"),role:.cancel) {}
        } message: {
            Text(t("Check local signs. You can edit stops and times in Plan.", "Зважайте на місцеві знаки. Зупинки й час можна змінити в плані."))
        }
        .alert(t("Route builder","Планувальник"),isPresented:Binding(
            get:{ issue != nil },set:{ if !$0 { issue = nil } })
        ) { Button("OK",role:.cancel) {} } message: { Text(issue ?? "") }
    }

    private var canvas: some View {
        ZStack {
            Color.page
            if let graph, let pack {
                BuilderMap(pack:pack,style:layers.style,showTrails:layers.trails || walking,
                           graph:graph,draft:draft,result:result,recenter:recenter,isBusy:busy,
                           place:place,select:{ selected = $0 },failure:{ issue = $0 }).id(pack.id)
            } else if issue == nil { ProgressView() }
            VStack {
                HStack {
                    Menu {
                        ForEach(BuilderGraph.regions,id:\.self) { name in
                            Button { selectRegion(name) } label: {
                                if region == name { Label(name,systemImage:"checkmark") } else { Text(name) }
                            }.disabled(!draft.stops.isEmpty)
                        }
                        if !draft.stops.isEmpty {
                            Text(t("Start a new route to change area.","Щоб змінити місцевість, створіть новий маршрут."))
                        }
                    } label: {
                        HStack(spacing:7) {
                            Image(systemName:"map.fill").foregroundStyle(Color.accent)
                            Text(region)
                            Image(systemName:"chevron.down").font(.caption.bold())
                        }.font(.subheadline.bold()).padding(.horizontal,15).frame(height:44)
                            .background(.regularMaterial,in:.capsule)
                    }.foregroundStyle(.primary).accessibilityIdentifier("builderRegion")
                    Spacer()
                    if busy { ProgressView().padding(12).background(.regularMaterial,in:.circle) }
                    if !undo.isEmpty {
                        Button {
                            if let prior = undo.last { commit(prior,undoing:true) }
                        } label: { Disk(symbol:"arrow.uturn.backward",label:t("Undo","Повернути")) }
                            .accessibilityIdentifier("builderUndo")
                    }
                    Button { info = true } label: { Disk(symbol:"info",label:t("Help","Довідка")) }
                }
                Spacer()
                HStack(alignment:.bottom) {
                    Link("© OpenStreetMap contributors",destination:URL(string:"https://www.openstreetmap.org/copyright")!)
                        .font(.caption2).foregroundStyle(.primary)
                        .padding(.vertical,3).padding(.horizontal,6).background(.thinMaterial,in:.capsule)
                    Spacer()
                    Button { recenter += 1 } label: {
                        Disk(symbol:"viewfinder",label:t("Fit route","Показати маршрут"))
                    }.accessibilityIdentifier("builderFit")
                }
            }.padding(12).disabled(busy)
        }.frame(maxWidth:.infinity,maxHeight:.infinity).clipped()
    }

    private var hint: String {
        if walking { return t("Tap walking points. The path loops back to your bike.","Додайте точки прогулянки. Шлях поверне вас до велосипеда.") }
        if last < 0 { return t("Tap the map to place your start.","Торкніться карти, щоб вибрати старт.") }
        if last == 0 { return t("Tap your first destination or add a walk here.","Виберіть наступну точку або додайте прогулянку.") }
        return t("Tap to add a stop. Drag a pin to change the route.","Торкніться для зупинки. Перетягніть точку, щоб змінити маршрут.")
    }

    private var dock: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:14) {
                if let trip = result.trip {
                    Label(distanceText(trip.track.length),systemImage:"bicycle").foregroundStyle(Color.accent)
                    if result.walkDistance > 0 {
                        Label(distanceText(result.walkDistance),systemImage:"figure.walk").foregroundStyle(Color.violet)
                    }
                    Label(duration(trip.endOfDay-trip.departure),systemImage:"clock").foregroundStyle(.secondary)
                    Spacer(minLength:0)
                    TripShareButton(trip:trip).labelStyle(.iconOnly).frame(minWidth:38,minHeight:36)
                } else if walking {
                    Label(distanceText(result.walkDistance),systemImage:"figure.walk").foregroundStyle(Color.violet)
                } else {
                    Label(last < 0 ? t("Start a ride","Початок поїздки") : t("Next stop","Наступна зупинка"),
                          systemImage:"bicycle").foregroundStyle(Color.accent)
                }
            }.labelStyle(TightLabel()).font(.system(.headline,design:.rounded,weight:.bold))
                .lineLimit(1).minimumScaleFactor(0.72)
            Text(hint).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Picker(t("Route preference","Варіант маршруту"),selection:Binding(
                get:{ draft.preference },set:{ next in change { $0.preference = next } })
            ) {
                ForEach(BuilderPreference.allCases,id:\.self) { item in Text(item.name).tag(item) }
            }.pickerStyle(.segmented).accessibilityIdentifier("builderPreference")
            if walking {
                Button { draft.activeWalk = nil } label: {
                    Label(t("Back to ride","До велопоїздки"),systemImage:"bicycle")
                }.buttonStyle(Primary()).accessibilityIdentifier("builderRide")
            } else if last >= 0 {
                HStack(spacing:10) {
                    Button { beginWalk(last) } label: {
                        Label(draft.stops[last].walk.isEmpty ? t("Add walk here","Додати прогулянку") : t("Edit walk","Змінити прогулянку"),systemImage:"figure.walk")
                            .frame(maxWidth:.infinity,minHeight:48)
                            .foregroundStyle(Color.violet).background(Color.violet.opacity(0.12),in:.capsule)
                    }.accessibilityIdentifier("builderWalk")
                    if last > 0 && !isLoop {
                        Button(action:closeLoop) {
                            Label(t("Close loop","Замкнути коло"),systemImage:"arrow.uturn.backward")
                                .frame(maxWidth:.infinity,minHeight:48)
                                .foregroundStyle(Color.accent).background(Color.accent.opacity(0.11),in:.capsule)
                        }.accessibilityIdentifier("builderLoop")
                    }
                }.font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.72)
            } else {
                Text(draft.preference.explanation).font(.footnote).foregroundStyle(.secondary)
            }
        }.disabled(busy || graph == nil).padding(.horizontal,18).padding(.vertical,16)
            .background(Color(uiColor:.systemBackground)).shadow(color:.black.opacity(0.025),radius:4,y:-2)
    }

    private var help: some View {
        NavigationStack {
            List {
                Section(t("Ride & walk","Вело й пішки")) {
                    Text(t("Tap or hold to add stops. Drag a pin to reroute, or tap a pin to edit it.", "Торкніться карти або утримуйте палець для додавання зупинок. Перетягніть точку для зміни маршруту або торкніться її для редагування."))
                    Text(t("Add a walk at a bike stop. Tap places to visit on foot, then return to ride mode. Each walk automatically ends back at its bike stop.", "Додайте прогулянку на велозупинці. Виберіть місця для огляду й поверніться до велорежиму. Кожна прогулянка закінчується біля велосипеда."))
                }
                Section(t("Route preference","Варіант маршруту")) {
                    ForEach(BuilderPreference.allCases,id:\.self) { item in
                        VStack(alignment:.leading,spacing:4) {
                            Text(item.name).font(.headline)
                            Text(item.explanation).foregroundStyle(.secondary)
                        }
                    }
                }
                Text(t("Planning works within one included map. Points snap to connected paths up to 180 m away. Access and restrictions may be incomplete. Check signs and closures.", "Планування працює в межах однієї вбудованої карти. Точки прив’язуються до з’єднаних шляхів у радіусі 180 м. Дані про доступ і обмеження можуть бути неповними. Перевіряйте знаки й перекриття."))
            }.navigationTitle(t("Route builder","Планувальник")).navigationBarTitleDisplayMode(.inline)
                .toolbar { Button(t("Done","Готово")) { info = false } }
        }
    }

    private func selectRegion(_ name: String) {
        guard name != region, !busy, draft.stops.isEmpty else { return }
        // Each offline map has its own node IDs. Never reuse a draft or
        // cached leg from a previous region, even after removing every pin.
        graph = nil
        selected = nil
        undo.removeAll()
        draft = BuilderDraft(preference:draft.preference)
        result = BuilderResult()
        title = ""
        issue = nil
        region = name
    }

    private func open() async {
        pack = MapPack.all().first { $0.name == region }
        guard pack != nil else { issue = BuilderIssue.missing.localizedDescription; return }
        do {
            let name = region
            let network = try await Task.detached(priority:.userInitiated) { try BuilderGraph.load(name) }.value
            guard !Task.isCancelled else { return }
            graph = network
            #if DEBUG && targetEnvironment(simulator)
            if demo { try await runDemo() }
            #endif
        } catch is CancellationError {} catch { issue = error.localizedDescription }
    }

    private func place(_ point:Geo,_ pin:BuilderPin? = nil) {
        guard let graph else { return }
        change { try $0.place(point,graph:graph,replacing:pin) }
    }

    private func beginWalk(_ i:Int) {
        guard draft.stops.indices.contains(i), graph?.walkable(draft.stops[i].bike) == true
        else { issue = BuilderIssue.noWalk.localizedDescription; return }
        draft.activeWalk = i
    }

    private func closeLoop() {
        guard let first = draft.stops.first, !isLoop else { return }
        change { $0.stops.append(BuilderDraft.Stop(bike:first.bike)) }
    }

    private func change(_ edit: (inout BuilderDraft) throws -> Void) {
        guard !busy else { return }
        var next = draft
        do { try edit(&next); commit(next) } catch { issue = error.localizedDescription }
    }

    private func commit(_ next:BuilderDraft,undoing:Bool = false) {
        guard !busy, let graph else { return }
        let previous = result, name = suggestedTitle(next)
        busy = true
        Task {
            defer { busy = false }
            do {
                let resolved = try await Task.detached(priority:.userInitiated) {
                    try BuilderResult(next,graph:graph,title:name,previous:previous)
                }.value
                if undoing { _ = undo.popLast() }
                else {
                    undo.append(draft)
                    if undo.count > 100 { undo.removeFirst() }
                }
                draft = next
                result = resolved
                UISelectionFeedbackGenerator().selectionChanged()
            } catch { issue = error.localizedDescription }
        }
    }

    private func save() {
        guard var trip = result.trip, !ride.active, !busy else { return }
        trip.title = title.trimmingCharacters(in:.whitespacesAndNewlines)
        guard (1...100).contains(trip.title.count) else {
            issue = t("Choose a route name with 1 to 100 characters.","Назва маршруту має містити від 1 до 100 символів.")
            return
        }
        let plan = trip
        busy = true
        Task {
            defer { busy = false }
            do {
                try await Task.detached(priority:.userInitiated) { try TripLibrary.save(plan) }.value
                dismiss()
                if !ride.active { ride.selectTrip(plan,savedInLibrary:true) }
            } catch { issue = error.localizedDescription }
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    private func runDemo() async throws {
        func pause(_ ms:Int = 1050) async throws {
            try await Task.sleep(for:.milliseconds(ms))
            while busy { try await Task.sleep(for:.milliseconds(50)) }
        }
        try await pause(1250)
        place(Geo(51.176452,3.581555))
        try await pause()
        place(Geo(51.1735,3.570))
        try await pause()
        place(Geo(51.167095,3.573513))
        try await pause()
        change { $0.preference = .scenic }
        try await pause()
        beginWalk(2)
        try await pause(1400)
        place(Geo(51.16460,3.57366))
        try await pause()
        place(Geo(51.16530,3.57580))
        try await pause(1400)
        draft.activeWalk = nil
        try await pause()
        place(Geo(51.1726,3.585655))
        try await pause()
        closeLoop()
        try await pause(400)
        recenter += 1
    }
    #endif
}
