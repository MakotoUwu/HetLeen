import SwiftUI
import SwiftData

struct Dashboard: View {
    @Environment(Ride.self) var ride
    @Environment(\.modelContext) var context
    @State private var ending = false
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        GeometryReader { outer in
            VStack(spacing:-28) {
                RideMap(topInset:outer.safeAreaInsets.top).ignoresSafeArea(edges:.top)
                if !ride.browsing { panel.transition(reduceMotion ? .opacity : .move(edge:.bottom).combined(with:.opacity)) }
            }
            .animation(reduceMotion ? nil : .smooth(duration:0.32),value:ride.browsing)
            .onChange(of:ride.browsing) { expanded = false }
        }
        .confirmationDialog(t("Finish ride?","Завершити поїздку?"), isPresented:$ending,titleVisibility:.visible) {
            if ride.workout.canSave {
                Button(t("Save to rides","Зберегти поїздку")) { ride.finish(context:context,save:true) }
            }
            Button(t("Discard recording","Видалити запис"),role:.destructive) { ride.finish(context:context,save:false) }
            Button(t("Cancel","Скасувати"),role:.cancel) {}
        }
        .sensoryFeedback(.selection,trigger:ride.mode)
        .sensoryFeedback(.selection,trigger:ride.walkMap) { _,_ in !ride.active }
    }
    private var panel: some View {
        VStack(spacing:0) {
            Capsule().fill(.secondary.opacity(0.28)).frame(width:36,height:4)
                .padding(.top,10).padding(.bottom,14)
                .frame(maxWidth:.infinity).contentShape(Rectangle())
                .onTapGesture { expand() }
            Group {
                if ride.walkMap { walkPanel }
                else if ride.active { ridePanel }
                else { welcome }
            }
            .transition(.opacity)
        }
        .padding(.horizontal,20).padding(.bottom,ride.showTabs ? 17 : 10)
        .background(Color(uiColor:.systemBackground),in:UnevenRoundedRectangle(topLeadingRadius:29,topTrailingRadius:29))
        .shadow(color:.black.opacity(0.05),radius:6,y:-3)
        .animation(reduceMotion ? nil : .smooth(duration:0.24),value:ride.walkMap)
        .animation(reduceMotion ? nil : .smooth(duration:0.28),value:ride.active)
        .animation(reduceMotion ? nil : .smooth(duration:0.28),value:ride.upcomingDiscovery?.id)
        .animation(reduceMotion ? nil : .smooth(duration:0.24),value:ride.walkAhead?.walk.stop.id)
        .animation(reduceMotion ? nil : .smooth(duration:0.22),value:ride.compactDiscovery)
        .animation(reduceMotion ? nil : .smooth(duration:0.22),value:ride.undoID)
        .gesture(DragGesture(minimumDistance:25).onEnded { value in
            if value.translation.height < -25 { expand() }
            else if value.translation.height > 25 { expanded = false }
        })
    }
    func expand() {
        if ride.walkMap { ride.panel = ride.trip == nil && ride.walkStopID != nil ? .park : .parking }
        else if ride.active { ride.panel = .detail }
        else { withAnimation(.snappy) { expanded.toggle() } }
    }
    var welcome: some View {
        VStack(alignment:.leading,spacing:17) {
            HStack(spacing:14) {
                VStack(alignment:.leading,spacing:6) {
                    HStack(spacing:5) {
                        Image(systemName:"bicycle").font(.system(size:15,weight:.bold))
                        Text(ride.trip == nil ? t("EEKLO","ЕКЛО") : t("MY TRIP","МІЙ МАРШРУТ")).tracking(1.3)
                    }.font(.system(size:11,weight:.heavy)).foregroundStyle(Color.accent)
                    Text(ride.trip?.title ?? "Het Leen").lineLimit(2).minimumScaleFactor(0.65).font(.system(size:35,weight:.bold,design:.rounded)).tracking(-1)
                    HStack(spacing:11) {
                        if let trip = ride.trip {
                            Label(km(trip.track.length),systemImage:"bicycle")
                            let walks = trip.stops.filter(\.isWalk)
                            if !walks.isEmpty {
                                let mapped = walks.compactMap { $0.walk?.length }.reduce(0,+)
                                Label(mapped > 0 ? km(mapped) : t("Free walk","Прогулянка"),systemImage:"figure.walk")
                            }
                            Label(duration(trip.endOfDay-trip.departure),systemImage:"clock")
                        } else {
                            Label(km(ride.track.length),systemImage:"point.topleft.down.to.point.bottomright.curvepath")
                            Label(duration(Int((ride.track.length*0.06/Double(ride.pace)).rounded())),systemImage:"clock")
                            Label("4",systemImage:"camera")
                        }
                    }.labelStyle(TightLabel()).font(.system(size:13,weight:.semibold)).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.76)
                }
                Spacer(minLength:1)
                if ride.trip != nil {
                    Button { ride.tab = 4 } label: { Disk(symbol:"folder.fill",label:t("My routes","Мої маршрути")) }
                } else {
                Button { ride.panel = .checkpoint(12) } label: {
                    Photo(key:"park").frame(width:88,height:88).clipShape(RoundedRectangle(cornerRadius:19))
                }.accessibilityLabel(t("Explore Het Leen","Оглянути Het Leen")).accessibilityIdentifier("cover")
                }
            }
            if expanded, let trip = ride.trip {
                HStack {
                    Button { ride.tab = 1 } label: { Label(t("Stops","Зупинки"),systemImage:"list.bullet") }
                    Spacer()
                    if ride.previewClockID == trip.id {
                        Text(clock(trip.departure)+" – "+clock(trip.endOfDay))
                    } else {
                        Text(t("Start anytime","Старт будь-коли")).foregroundStyle(.secondary)
                    }
                    Spacer()
                    TripShareButton(trip:trip).labelStyle(.iconOnly)
                }
            } else if expanded {
                HStack {
                    Label(t("Start at 98","Старт у 98"),systemImage:"flag.fill")
                    Spacer()
                    Text(clock(ride.plan.departure)+" – "+clock(ride.plan.finish))
                    Button { ride.panel = .plan } label: { Image(systemName:"pencil.circle.fill").font(.title2) }
                }.font(.subheadline.bold())
                Button { ride.panel = .rental } label: {
                    Label(t("Blue-bike & detour","Прокат та об’їзд"),systemImage:"bicycle")
                        .font(.subheadline.weight(.semibold))
                }
            }
            HStack(spacing:12) {
                Button { ride.start() } label: {
                    Label(t("Start ride","Почати"),systemImage:"location.fill")
                }.buttonStyle(Primary()).accessibilityIdentifier("startRide")
                Button { ride.preview() } label: {
                    Label(t("Preview","Перегляд"),systemImage:"play.fill").labelStyle(TightLabel())
                }.buttonStyle(Primary(secondary:true)).frame(maxWidth:141).accessibilityIdentifier("preview")
            }
        }
    }
    private var tabsButton: some View {
        Button { ride.showTabs.toggle() } label: {
            Disk(symbol:ride.showTabs ? "arrow.up.left.and.arrow.down.right" : "list.bullet",label:t("Show or hide tabs","Вкладки"))
        }.buttonStyle(.plain).accessibilityIdentifier("tabs")
    }
    var walkPanel: some View {
        let id = ride.walkStopID
        let exploring = ride.mode == .walking && (id == nil || ride.retracing)
        let custom = id.flatMap { ride.trip?.stops[$0] }
        return VStack(alignment:.leading,spacing:12) {
            HStack {
                VStack(alignment:.leading,spacing:5) {
                    Label(exploring ? t("PARK & EXPLORE","ПРОГУЛЯНКА") : ride.trip == nil ? t("WALK FROM 57","ПІШКИ ВІД 57") :
                            ride.walkTrack == nil ? t("FREE WALK","ВІЛЬНА ПРОГУЛЯНКА") : t("WALK","ПІШКИ"),systemImage:"figure.walk")
                        .font(.caption.bold()).foregroundStyle(Color.violet)
                    Text(exploring ? (ride.retracing ? ride.bikeReturnTitle : t("Walk at your pace","Вільна прогулянка")) :
                         (custom?.title ?? (ride.trip == nil ? t("Forest walk","Лісова прогулянка") : t("Walk break","Прогулянка"))))
                        .font(.system(.title2,design:.rounded).bold()).lineLimit(1).minimumScaleFactor(0.7)
                    if exploring {
                        Text(distanceText(ride.walkDistance) + t(" walked  ·  "," пішки  ·  ") + km(ride.ridden) + t(" by bike"," велосипедом"))
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else if let track = ride.walkTrack {
                        Text(km(track.length) + "  ·  " + duration(custom?.minutes ?? ride.plan.walk))
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else if let custom, custom.minutes > 0 {
                        Text(t("Planned","За планом") + " · " + duration(custom.minutes))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let id, ride.mode == .walking, ride.walkDistance > 0 {
                    Button { ride.panel = ride.trip == nil ? .park : .tripStop(id) } label: {
                        Disk(symbol:"map",label:t("Walk guide","Гід"))
                    }
                }
                if ride.trip == nil && id != nil {
                    Button { ride.panel = .lunch } label: { Disk(symbol:"fork.knife",label:t("Lunch","Обід")) }
                }
                if ride.mode == .walking {
                    Button { ride.pause() } label: { Disk(symbol:"pause.fill",label:t("Pause","Пауза")) }
                        .accessibilityIdentifier("pauseWalk")
                }
            }
            if ride.mode == .walking {
                let paths = ride.mappedWalks
                if ride.walkTrack == nil || paths.count > 1 { SavedWalkPicker(walks:paths) }
            }
            if !ride.previewing {
                HStack {
                    Button { ride.panel = .parking } label: {
                        Label(ride.bike == nil ? t("Set parking pin","Де велосипед?") : t("Edit pin","Змінити"),systemImage:"mappin.and.ellipse")
                    }.accessibilityIdentifier("parking")
                    Spacer()
                    if let bike = ride.bike {
                        Button { ride.findBike() } label: {
                            let distance = ride.position.map { ride.stale ? "" : " · " + distanceText($0.meters(to:bike)) }
                            Label(t("Bike pin","Велосипед")+(distance ?? ""),systemImage:"location.fill")
                        }.accessibilityIdentifier("findBikes")
                    }
                }.font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.8)
            }
            HStack {
                if ride.active { tabsButton }
                if ride.mode == .walking, ride.bike != nil, ride.walkDistance > 0 {
                    Button {
                        if ride.retracing { ride.stopRetracing() } else { ride.retrace() }
                    } label: {
                        Label(ride.retracing ? t("Explore","Гуляти") : t("Retrace","Назад"),systemImage:ride.retracing ? "figure.walk" : "arrow.uturn.backward")
                    }.buttonStyle(Primary(secondary:ride.retracing)).accessibilityIdentifier("retrace")
                } else if id != nil || (ride.trip == nil && !exploring) {
                    Button { ride.panel = ride.trip == nil ? .park : id.map(Panel.tripStop) } label:{
                        Label(ride.walkTrack == nil ? t("Stop details","Про зупинку") : t("Walk guide","Гід"),systemImage:"map")
                    }
                        .buttonStyle(Primary()).accessibilityIdentifier("guide")
                }
                Button {
                    if ride.mode == .walking && ride.nearBike && ride.retracing { ride.resumeCycling() }
                    else if ride.mode == .walking { ride.panel = .parking }
                    else { ride.returnToRide() }
                } label:{
                    Label(ride.mode == .walking ? t("Resume ride","Далі вело") : t("Ride","Їхати"),systemImage:"bicycle")
                }.buttonStyle(Primary(secondary:!ride.retracing)).accessibilityIdentifier("returnToRide")
            }
        }
    }
    var ridePanel: some View {
        VStack(spacing:12) {
            if let label = ride.undoLabel {
                HStack(spacing:8) {
                    Image(systemName:"checkmark.circle.fill")
                    Text(label).font(.subheadline.weight(.medium))
                    Spacer()
                    Button(t("Undo","Скасувати")) { ride.undoLastAction() }
                        .font(.subheadline.bold()).frame(minWidth:60,minHeight:44)
                        .accessibilityIdentifier("undoRideAction")
                }.foregroundStyle(Color.accent).lineLimit(1).minimumScaleFactor(0.8)
                    .padding(.horizontal,14).background(Color.accent.opacity(0.09),in:.capsule)
            } else if let approach = ride.walkAhead {
                WalkAheadCard(approach:approach).id(approach.walk.stop.id)
                    .transition(reduceMotion ? .opacity : .move(edge:.bottom).combined(with:.opacity))
            } else if let place = ride.upcomingDiscovery {
                DiscoveryCard(stop:place).id(place.id).transition(.move(edge:.bottom).combined(with:.opacity))
            }
            HStack {
                if ride.previewing {
                    Text(t("PREVIEW","ПЕРЕГЛЯД")).font(.caption2.bold()).foregroundStyle(Color.accent)
                    Slider(value:Binding(get:{ ride.previewMeters },set:{ ride.previewMeters = $0 }),in:0...ride.track.length)
                        .accessibilityLabel(t("Preview distance","Дистанція перегляду"))
                } else {
                    Label(ride.restoring ? t("Ride recovered","Запис відновлено") :
                            ride.paused ? t("Paused","Пауза") :
                            ride.stale ? t("Waiting for GPS","Очікуємо GPS") :
                            ride.autoStopped ? t("Stopped · recording","Зупинка · запис триває") :
                            "GPS ±\(Int(ride.accuracy)) " + t("m","м"),systemImage:"location.fill")
                        .font(.caption.bold()).foregroundStyle(Color.accent)
                    ProgressView(value:min(1,ride.progress/ride.track.length))
                }
                Button { ride.panel = .detail } label: { Image(systemName:"chart.bar.fill").frame(width:30,height:30) }
                    .accessibilityLabel(t("Ride stats","Статистика"))
            }
            HStack {
                DataPoint(value:String(format:"%.1f",ride.currentSpeed),name:t("km/h","км/год"))
                DataPoint(value:String(format:"%.1f",ride.ridden/1000),name:t("km ridden","км пройдено"))
                    .modifier(MilestoneCelebration(ending:ending))
                DataPoint(value:String(format:"%.1f",ride.remaining/1000),name:t("km left","км лишилося"))
            }
            if !ride.previewing && !ride.offRoute && !ride.restoredWalking, let next = ride.nextArrival {
                ArrivalStrip(next:next)
            }
            if ride.restoredWalking {
                Button { ride.panel = .parking } label: {
                    Label(t("Check bike location or resume cycling","Перевірити парковку або продовжити поїздку"),systemImage:"bicycle")
                }.font(.subheadline.bold()).accessibilityIdentifier("checkParking")
            }
            HStack(spacing:12) {
                tabsButton
                Button { ride.paused ? ride.resume() : ride.pause() } label: {
                    Label(ride.restoredWalking ? t("Continue walk","Далі пішки") : ride.paused ? t("Resume","Далі") : t("Pause","Пауза"),systemImage:ride.paused ? "play.fill" : "pause.fill")
                }.buttonStyle(Primary()).accessibilityIdentifier("pause")
                Button {
                    if ride.previewing { ride.finish(context:context,save:false) } else { ending = true }
                } label:{
                    Image(systemName:ride.previewing ? "xmark" : "stop.fill").font(.title3.bold()).foregroundStyle(.red)
                        .frame(width:50,height:50).background(.red.opacity(0.1),in:Circle())
                }.accessibilityLabel(ride.previewing ? t("End preview","Закрити перегляд") : t("Finish ride","Завершити"))
                    .accessibilityIdentifier("end")
            }
        }
    }
}

private struct ArrivalStrip: View {
    @Environment(Ride.self) private var ride
    let next: Checkpoint
    var body: some View {
        let times = ride.schedule
        let final = next.id == ride.track.stops.count - 1 && times.eta(next) == times.finish
        Button {
            ride.showTabs = true
            ride.tab = 1
        } label: {
            HStack(spacing:8) {
                Image(systemName:final ? "flag.checkered" : "clock")
                Text(final ? t("Finish","Фініш") : next.title).lineLimit(1)
                Spacer(minLength:0)
                Text(times.time(next)).bold()
                if !final {
                    Divider().frame(height:17).padding(.horizontal,3)
                    Image(systemName:"flag.checkered").accessibilityLabel(t("Finish","Фініш"))
                    Text(clock(times.finish)).bold()
                }
                Image(systemName:"chevron.right").font(.caption2.bold())
            }
            .font(.subheadline.weight(.medium)).monospacedDigit()
            .foregroundStyle(Color.accent)
            .padding(.horizontal,14).frame(minHeight:44)
            .background(Color.accent.opacity(0.09),in:RoundedRectangle(cornerRadius:15))
        }.buttonStyle(.plain).accessibilityIdentifier("liveArrivals")
            .accessibilityHint(t("Open all stop times","Відкрити час усіх зупинок"))
    }
}

struct DataPoint: View {
    var value: String, name: String
    var body: some View {
        VStack(spacing:1) {
            Text(value).font(.system(size:30,weight:.bold,design:.rounded)).monospacedDigit()
            Text(name).font(.caption.weight(.medium)).foregroundStyle(.secondary)
        }.lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth:.infinity)
    }
}
struct Guidance: View {
    @Environment(Ride.self) var ride
    private var nearbyStop: Checkpoint? {
        guard ride.guidingOnRoute else { return nil }
        return ride.track.stops.first { stop in
            guard stop.highlight || (ride.trip != nil && stop.id > 0),
                  abs(stop.meters - ride.progress) < 60,
                  !ride.navigator.dismissed.contains(stop.id),
                  ride.workout.startedWalks?.contains(stop.id) != true else { return false }
            return ride.track.sameLeg(ride.progress,stop.meters)
        }
    }

    var body: some View {
        let s = ride.next
        let arrived = ride.remaining == 0
        let walk = ride.walkAhead.flatMap { $0.atStop ? $0.walk.stop : nil }
        let near = walk ?? nearbyStop
        let off = ride.offRoute
        let access = ride.trip == nil && ride.accessDistance != nil && !ride.previewing
        let turn = near == nil && !arrived ? ride.turnCue : nil
        let target = near ?? s
        let walkingStop = ride.trip?.stops[target.id].isWalk == true
        let title: String = if !ride.insideArea { t("Outside map","Поза картою") }
            else if off { t("Off route","Поза маршрутом") }
            else if access { "Spoorwegpad" }
            else if walk != nil { t("Park & walk","Час прогулянки") }
            else if arrived { t("Route complete","Фініш") }
            else if let turn { turn.title }
            else if let near { near.title }
            else if s.id == 0 { t("Find the start","До старту") }
            else { distanceText(max(0,s.meters-ride.progress)) }
        let stopTitle = near != nil && !walkingStop ? t("View stop","Про зупинку") : target.title
        let subtitle: String = if access {
            arrived ? t("Return to Blue-bike","До Blue-bike") : distanceText(ride.accessDistance ?? 0) + " → 98"
        } else if off {
            distanceText(ride.deviation) + t(" from route"," від маршруту")
        } else if let turn {
            distanceText(turn.distance) + "  ·  " + target.junction
        } else {
            stopTitle + "  ·  " + ride.schedule.time(target)
        }
        Button { ride.panel = ride.trip == nil ? .checkpoint(target.id) : .tripStop(target.id) } label: {
            HStack(spacing:11) {
                if off {
                    Image(systemName:"exclamationmark.triangle.fill").font(.title)
                } else if let turn {
                    Image(systemName:turn.icon).font(.system(size:30,weight:.heavy)).frame(width:44)
                } else if walkingStop {
                    Image(systemName:"figure.walk").font(.title2.bold()).foregroundStyle(Color.violet)
                        .frame(width:44,height:44).background(Color.white,in:Circle())
                } else {
                    NumberBadge(number:target.number,size:44)
                }
                VStack(alignment:.leading,spacing:3) {
                    Text(title)
                        .font(.system(size:23,weight:.heavy,design:.rounded))
                    Text(subtitle)
                        .font(.system(size:14,weight:.semibold)).foregroundStyle(.white.opacity(0.9))
                }.lineLimit(1).minimumScaleFactor(0.65)
                Spacer(minLength:1)
                Image(systemName:"chevron.right").font(.subheadline.bold())
            }.padding(13).foregroundStyle(.white)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("guidance")
    }
}
