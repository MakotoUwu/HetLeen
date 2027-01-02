import SwiftUI

private extension RideSchedule {
    func displayTime(_ point:Checkpoint, preview:Bool) -> String {
        live || preview ? time(point) : relative(point)
    }
}

struct TripPlanView: View {
    @Environment(Ride.self) private var ride
    @State private var editing: Trip?

    var body: some View {
        NavigationStack {
            if let trip = ride.trip {
                let schedule = ride.schedule
                let preview = ride.previewing || ride.previewClockID == trip.id
                ScrollView {
                    LazyVStack(alignment:.leading, spacing:16) {
                        summary(trip,schedule,preview:preview)
                        if !ride.active { TripTimingDisplay(tripID:trip.id) }
                        MeetupButton()
                        if !ride.active {
                            Button { editing = trip } label: {
                                Label(t("Edit route and stops","Змінити маршрут і зупинки"),systemImage:"slider.horizontal.3")
                            }.font(.headline).accessibilityIdentifier("tripPlanEdit")
                        }
                        ForEach(trip.track.stops) { point in
                            let stop = trip.stops[point.id]
                            Button { ride.panel = .tripStop(point.id) } label: {
                                HStack(spacing:8) {
                                    TripStopCell(stop:stop,time:schedule.displayTime(point,preview:preview),
                                                 status:schedule.live ? schedule.status(point) : nil)
                                    Image(systemName:ride.visited.contains(point.id) ? "checkmark.circle.fill" : "chevron.right")
                                        .font(.subheadline.bold()).foregroundStyle(Color.accent)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityIdentifier("tripPlanStop-\(point.id)")
                            if point.id < trip.stops.count - 1 { Divider().padding(.leading,56) }
                        }
                    }.padding(.horizontal,20).padding(.bottom,28)
                }
                .navigationTitle(t("Day plan","План дня"))
                .toolbar {
                    ToolbarItem(placement:.topBarTrailing) { TripShareButton(trip:trip) }
                }
            }
        }.sheet(item:$editing) { trip in TripEditor(trip:trip) }
    }

    @ViewBuilder private func summary(_ trip: Trip, _ schedule: RideSchedule, preview: Bool) -> some View {
        let span = schedule.live || preview ? clock(schedule.departure)+" – "+clock(schedule.finish) : duration(trip.endOfDay-trip.departure)
        let onFoot = trip.stops.compactMap { $0.walk?.length }.reduce(0, +)
        let freeWalks = trip.stops.filter { $0.isWalk && $0.walk == nil }
        VStack(alignment:.leading,spacing:12) {
            Text(schedule.live ? t("LIVE ARRIVALS","ЧАС ПРИБУТТЯ") :
                 preview ? t("CLOCK PREVIEW","ПОПЕРЕДНІЙ РОЗКЛАД") : t("START ANYTIME","СТАРТУЙТЕ БУДЬ-КОЛИ"))
                .font(.caption.weight(.heavy)).tracking(1)
            Text(trip.title).font(.system(.title, design:.rounded).bold())
            HStack {
                Label(km(trip.track.length),systemImage:"bicycle")
                if onFoot > 0 { Label(km(onFoot),systemImage:"figure.walk") }
            }.font(.subheadline.weight(.medium))
            if !freeWalks.isEmpty {
                let time = freeWalks.reduce(0) { $0 + $1.minutes }
                Label(t("Free walk","Вільна прогулянка") + (time > 0 ? " · " + duration(time) : ""),systemImage:"figure.walk")
                    .font(.subheadline.weight(.medium))
            }
            ViewThatFits(in:.horizontal) {
                HStack {
                    Label(span,systemImage:"clock").fixedSize()
                    Spacer(minLength:8)
                    Text(schedule.paceLabel).fixedSize()
                }
                VStack(alignment:.leading,spacing:6) {
                    Label(span,systemImage:"clock")
                    Text(schedule.paceLabel)
                }
            }.font(.subheadline.bold()).monospacedDigit()
            if schedule.live {
                if let next = ride.nextArrival {
                    Divider().overlay(.white.opacity(0.3))
                    Button { ride.panel = .tripStop(next.id) } label: {
                        HStack {
                            Text(t("Next · ","Далі · ") + next.title).lineLimit(2)
                            Spacer()
                            Text(schedule.time(next)).monospacedDigit()
                            Image(systemName:"chevron.right").font(.caption.bold())
                        }.font(.headline)
                    }.buttonStyle(.plain).accessibilityIdentifier("tripNextStop")
                }
            } else {
                Text(t("Arrival times adjust when you start and as you ride.",
                       "Час прибуття оновиться на старті й під час поїздки."))
                    .font(.subheadline).foregroundStyle(.white.opacity(0.9))
            }
        }.padding(20).foregroundStyle(.white).background(Color.pine.gradient,in:RoundedRectangle(cornerRadius:24))
        if !schedule.live && preview && trip.previewEndsLate {
            Label(t("You may finish after ", "Можете завершити поїздку після ")+clock(trip.returnBy),systemImage:"clock.badge.exclamationmark")
                .font(.subheadline.bold()).padding(12)
                .frame(maxWidth:.infinity,alignment:.leading).background(Color.mango.opacity(0.13),in:RoundedRectangle(cornerRadius:14))
        }
    }
}

struct TripStopView: View {
    @Environment(Ride.self) private var ride
    let index: Int

    var body: some View {
        if let trip = ride.trip, trip.stops.indices.contains(index) {
            let stop = trip.stops[index]
            let point = trip.track.stops[index]
            let schedule = ride.schedule
            let preview = ride.previewing || ride.previewClockID == trip.id
            let time = schedule.displayTime(point,preview:preview)
            let status = schedule.live ? schedule.status(point) : preview ? t("Preview","Попередньо") : t("From start","Від старту")
            ScrollView {
                VStack(alignment:.leading,spacing:18) {
                    if let photo = stop.photo, let image = UIImage(data:photo) {
                        Image(uiImage:image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius:20))
                    } else if let key = trip.guidePhoto(at:index) {
                        GalleryPhoto(key:key)
                    }
                    Text(stop.title).font(.system(.title,design:.rounded).bold())
                    HStack {
                        metric(status,time)
                        if schedule.live && index != 0 {
                            metric(t("Initial ETA","На старті"),clock(schedule.baseline(point)))
                        }
                        metric(t("Distance","Відстань"),distanceText(stop.meters))
                        metric(t("Left","Залишок"),distanceText(trip.track.length - stop.meters))
                    }
                    if schedule.live && !schedule.passed(point) && ride.workout.arrived[index] == nil && index > 0 {
                        Label(schedule.paceLabel,systemImage:"speedometer")
                            .font(.subheadline.weight(.medium)).foregroundStyle(Color.accent)
                    }
                    if stop.minutes > 0 {
                        Label(duration(stop.minutes),systemImage:"clock").font(.headline)
                    }
                    if !stop.note.isEmpty { Text(stop.note).lineSpacing(4).textSelection(.enabled) }
                    if stop.isWalk {
                        Button {
                            if stop.walk != nil { ride.showWalkRoute(at:index) }
                            else { ride.walk(stopID:index) }
                        } label: {
                            Label(walkAction(stop),systemImage:"figure.walk")
                        }.buttonStyle(Primary()).accessibilityIdentifier("tripStopWalk")
                        if stop.walk == nil {
                            Text(t("Explore on foot without a fixed path. Check the parking pin before you leave your bike. Cycling distance pauses until you resume.",
                                   "Гуляйте без заданого маршруту. Перевірте позначку парковки, перш ніж іти. Велосипедний кілометраж знову рахуватиметься, коли продовжите поїздку."))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    TripPreviewMap(trip:trip,selected:stop)
                    Button {
                        if stop.walk != nil { ride.showWalkRoute(at:index) }
                        else { ride.showOnMap(point.point) }
                    } label: {
                        Label(t("Show on map","На карті"),systemImage:"map.fill")
                    }.buttonStyle(Primary(secondary:true)).accessibilityIdentifier("tripStopMap")
                    NearbyPlaces(point:point.point)
                    actions(stop, point, timing:status+" "+time)
                }.padding(.horizontal,20).padding(.bottom,32)
            }
            .navigationTitle(t("Stop","Зупинка")+" \(index+1)")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func walkAction(_ stop: TripStop) -> String {
        if let walk = stop.walk { return t("Walking map","Пішохідна карта")+" · "+km(walk.length) }
        if ride.walkMap && ride.walkStopID == index { return t("Back to walk","До прогулянки") }
        if ride.active && !ride.previewing { return t("Start free walk","Почати вільну прогулянку") }
        return t("Preview free walk","Оглянути місце прогулянки")
    }

    @ViewBuilder private func actions(_ stop: TripStop, _ point: Checkpoint, timing: String) -> some View {
        let visited = ride.visited.contains(index)
        Button {
            if visited { ride.visited.remove(index) } else { ride.visited.insert(index) }
        } label: {
            Label(visited ? t("Visited · Undo","Відвідано · Скасувати") : t("Mark as visited","Позначити відвіданим"),
                  systemImage:visited ? "checkmark.circle.fill" : "circle")
        }.accessibilityIdentifier("tripStopVisit")
        let pin = "https://maps.apple.com/?ll=\(point.point.lat),\(point.point.lon)&q=\(point.point.lat),\(point.point.lon)"
        let message = stop.title + " · " + timing + "\n" + pin
        ShareLink(item:message) {
            Label(t("Share pin and time","Поділитися місцем і часом"),systemImage:"square.and.arrow.up")
        }.accessibilityIdentifier("tripStopShare")
        ActionLink(t("Open in Apple Maps","Відкрити в Картах Apple"),pin)
        if let walk = stop.walk {
            Divider()
            TripGPXButton(track:walk,title:stop.title,walking:true)
            Text(t("Share a walking GPX only if you have permission.", "Діліться пішохідним треком GPX лише з дозволу автора."))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func metric(_ title:String,_ value:String) -> some View {
        VStack(alignment:.leading) {
            Text(title).foregroundStyle(.secondary).font(.caption)
            Text(value).font(.subheadline.bold()).monospacedDigit()
        }.lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth:.infinity,alignment:.leading)
    }
}

// A personal copy can display the guide imagery already installed on this
// phone. No third-party image bytes are placed in a .hetleen attachment.
private extension Trip {
    func guidePhoto(at index: Int) -> String? {
        guard stops[index].photo == nil else { return nil }
        let point = track.stops[index].point
        guard let match = Track.loop.stops.first(where:{ $0.highlight && point.meters(to:$0.point) < 3 })
        else { return nil }
        return Picture.key(match.id)
    }
}

struct CustomHighlights: View {
    @Environment(Ride.self) private var ride
    let trip: Trip
    @State private var editing: Trip?

    var body: some View {
        let schedule = ride.schedule
        let preview = ride.previewing || ride.previewClockID == trip.id
        NavigationStack {
            ScrollView {
                LazyVStack(alignment:.leading,spacing:20) {
                    let walks = trip.stops.indices.filter { trip.stops[$0].isWalk }
                    let photos = trip.stops.indices.filter {
                        !trip.stops[$0].isWalk && (trip.stops[$0].photo != nil || trip.guidePhoto(at:$0) != nil)
                    }
                    let notes = trip.stops.indices.filter {
                        !walks.contains($0) && !photos.contains($0) &&
                        (!trip.stops[$0].note.isEmpty || trip.stops[$0].minutes > 0)
                    }
                    if walks.isEmpty && photos.isEmpty && notes.isEmpty {
                        ContentUnavailableView(t("Choose a stop","Виберіть зупинку"),systemImage:"map",
                            description:Text(t("Add a photo, note or walking route to see it here.","Додайте фото, нотатку або пішохідний маршрут до зупинки.")))
                    }
                    if !walks.isEmpty {
                        Text(t("On foot","Пішки")).font(.title2.bold())
                        ForEach(walks,id:\.self) { i in card(i,schedule,preview:preview) }
                    }
                    if !photos.isEmpty {
                        Text(t("Photo stops","Фотозупинки")).font(.title2.bold())
                        ForEach(photos,id:\.self) { i in card(i,schedule,preview:preview) }
                    }
                    if !notes.isEmpty {
                        Text(t("Along the way","Дорогою")).font(.title2.bold())
                        ForEach(notes,id:\.self) { i in
                            let point = trip.track.stops[i]
                            Button { ride.panel = .tripStop(i) } label: {
                                TripStopCell(stop:trip.stops[i],time:schedule.displayTime(point,preview:preview),
                                             status:schedule.live ? schedule.status(point) : nil)
                            }.buttonStyle(.plain).accessibilityIdentifier("tripHighlight-\(i)")
                        }
                    }
                    if trip.stops.indices.contains(where:{ trip.guidePhoto(at:$0) != nil }) {
                        Button(t("Photo credits","Автори світлин")) { ride.panel = .sources }
                    }
                }.padding(.horizontal,20).padding(.bottom,36)
            }
            .navigationTitle(t("Highlights","Цікаві місця"))
            .toolbar {
                if !ride.active {
                    ToolbarItem(placement:.topBarTrailing) {
                        Button(t("Edit","Змінити")) { editing = trip }
                            .accessibilityIdentifier("tripHighlightsEdit")
                    }
                }
            }
        }.sheet(item:$editing) { draft in TripEditor(trip:draft) }
    }

    private func card(_ index:Int, _ schedule: RideSchedule, preview: Bool) -> some View {
        let stop = trip.stops[index]
        let point = trip.track.stops[index]
        let timing = (schedule.live ? schedule.status(point)+" " : "") + schedule.displayTime(point,preview:preview)
        let free = t("Free walk","Вільна прогулянка") + (stop.minutes > 0 ? " · " + duration(stop.minutes) : "")
        let detail = stop.walk.map { km($0.length) } ?? (stop.isWalk ? free : km(stop.meters))
        return Button { ride.panel = .tripStop(index) } label: {
            ZStack(alignment:.bottomLeading) {
                if let data = stop.photo, let image = UIImage(data:data) {
                    GeometryReader { proxy in
                        Image(uiImage:image).resizable().scaledToFill()
                            .frame(width:proxy.size.width,height:proxy.size.height).clipped()
                    }
                } else if let key = trip.guidePhoto(at:index) {
                    Photo(key:key)
                } else {
                    Rectangle().fill(Color.violet.gradient)
                    Image(systemName:"figure.walk").font(.system(size:100,weight:.bold))
                        .foregroundStyle(.white.opacity(0.20))
                        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topTrailing).padding(24)
                }
                LinearGradient(colors:[.clear,.black.opacity(0.8)],startPoint:.top,endPoint:.bottom)
                VStack(alignment:.leading,spacing:5) {
                    Text(stop.title).font(.system(.title2,design:.rounded).bold())
                    Label(timing+" · "+detail,systemImage:stop.isWalk ? "figure.walk" : "camera.fill")
                        .font(.subheadline.bold())
                }.foregroundStyle(.white).padding(18)
            }.frame(height:213).clipShape(RoundedRectangle(cornerRadius:24))
        }.buttonStyle(.plain).accessibilityIdentifier("tripHighlight-\(index)")
    }
}
