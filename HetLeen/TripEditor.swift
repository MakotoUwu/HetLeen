import SwiftUI
import MapKit
import PhotosUI

struct TripPreviewMap: View {
    let trip: Trip
    var selected: TripStop?
    var onPlace: ((Double) -> Void)?

    var body: some View {
        MapReader { proxy in
            Map {
                ForEach(trip.track.segments.indices,id:\.self) { i in
                    MapPolyline(coordinates:trip.track.segments[i].map(\.cl))
                        .stroke(Color.trail,style:StrokeStyle(lineWidth:5,lineCap:.round,lineJoin:.round))
                }
                ForEach(selected.map { [$0] } ?? trip.stops) { stop in
                    if let walk = stop.walk {
                        ForEach(walk.segments.indices,id:\.self) { i in
                            MapPolyline(coordinates:walk.segments[i].map(\.cl))
                                .stroke(Color.violet,style:StrokeStyle(lineWidth:4,lineCap:.round,dash:[5,6]))
                        }
                    }
                }
                if let stop = selected {
                    Marker(stop.title, systemImage:stop.typeIcon, coordinate:trip.track.at(stop.meters).cl)
                        .tint(stop.isWalk ? Color.violet : Color.mango)
                } else {
                    ForEach(trip.stops) { stop in
                        Marker(stop.title, systemImage:stop.typeIcon, coordinate:trip.track.at(stop.meters).cl)
                            .tint(stop.isWalk ? Color.violet : Color.pine)
                    }
                }
            }
            .mapStyle(.standard(elevation:.flat,pointsOfInterest:.excludingAll))
            .onTapGesture(coordinateSpace:.local) { point in
                guard let onPlace, let c = proxy.convert(point, from:.local) else { return }
                onPlace(trip.track.match(Geo(c.latitude,c.longitude), near:selected?.meters).meters)
            }
        }
        .frame(height:224).clipShape(RoundedRectangle(cornerRadius:18))
    }
}

// Keep decoding off the main thread. The same stop can redraw ten times a
// second in Preview, but its thumbnail only needs work when the photo changes.
struct StopThumbnail: View {
    let data: Data
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            if let image { Image(uiImage:image).resizable().scaledToFill() }
            else { Color.accent.opacity(0.09).overlay { Image(systemName:"camera.fill") } }
        }
        .task(id:data) {
            image = nil
            let source = data
            let thumb = await Task.detached(priority:.utility) {
                UIImage(data:source)?.preparingThumbnail(of:CGSize(width:256,height:256))
            }.value
            if !Task.isCancelled { image = thumb }
        }
    }
}

struct TripStopCell: View {
    let stop: TripStop
    let time: String
    var status: String? = nil
    var body: some View {
        HStack(spacing:12) {
            if let photo = stop.photo {
                StopThumbnail(data:photo).frame(width:52,height:52)
                    .clipShape(RoundedRectangle(cornerRadius:12))
            } else {
                Image(systemName:stop.typeIcon).font(.headline)
                    .foregroundStyle(stop.isWalk ? Color.violet : Color.accent)
                    .frame(width:44,height:44)
                    .background((stop.isWalk ? Color.violet : Color.accent).opacity(0.12),in:Circle())
            }
            VStack(alignment:.leading,spacing:3) {
                Text(stop.title).font(.headline).foregroundStyle(.primary)
                Text(km(stop.meters) + (stop.minutes == 0 ? "" : " · "+duration(stop.minutes)))
                    .font(.subheadline).foregroundStyle(.secondary)
                if stop.isWalk {
                    Label(stop.walk.map { distanceText($0.length) } ?? t("Free walk","Вільна прогулянка"),systemImage:"figure.walk").font(.caption.bold()).foregroundStyle(.purple)
                }
            }
            Spacer(minLength:4)
            VStack(alignment:.trailing,spacing:2) {
                Text(time).font(.subheadline.weight(.semibold)).monospacedDigit()
                if let status { Text(status).font(.caption).foregroundStyle(.secondary) }
            }.lineLimit(1).minimumScaleFactor(0.8)
        }.padding(.vertical,3).contentShape(Rectangle())
    }
}

struct TripTimingDisplay: View {
    @Environment(Ride.self) private var ride
    let tripID: UUID

    var body: some View {
        Picker(t("Stop times","Час зупинок"),selection:Binding(
            get:{ ride.previewClockID == tripID },
            set:{ ride.previewClockID = $0 ? tripID : nil })) {
            Text(t("From start","Від старту")).tag(false)
            Text(t("Clock preview","За годинником")).tag(true)
        }.pickerStyle(.segmented).accessibilityIdentifier("tripTimingDisplay")
    }
}

extension Trip {
    var previewEndsLate: Bool {
        endOfDay > returnBy + (returnBy < departure ? 1440 : 0)
    }
}

struct TripEditor: View {
    @Environment(Ride.self) private var ride
    @Environment(\.dismiss) private var dismiss
    @State var trip: Trip
    @State private var editing: TripStop?
    @State private var issue: String?
    @State private var saving = false
    @State private var addingWalk = false
    @State private var walkingFile = false

    var body: some View {
        let preview = ride.previewClockID == trip.id
        NavigationStack {
            Form {
                Section {
                    TextField(t("Route name","Назва маршруту"),text:$trip.title)
                        .font(.headline).accessibilityIdentifier("tripTitle")
                    TripPreviewMap(trip:trip)
                    HStack {
                        Label(km(trip.track.length),systemImage:"bicycle")
                        Spacer()
                        Label(preview ? clock(trip.departure)+" – "+clock(trip.endOfDay) : duration(trip.endOfDay-trip.departure),systemImage:"clock")
                            .foregroundStyle(preview && trip.previewEndsLate ? Color.mango : Color.secondary)
                    }.font(.subheadline.bold()).monospacedDigit()
                } footer: {
                    if trip.stops.contains(where: { $0.isWalk }) {
                        let distance = trip.stops.reduce(0.0) { $0 + ($1.walk?.length ?? 0) }
                        Label(distance > 0 ? t("On foot","Пішки") + " · " + distanceText(distance) : t("Free walk","Вільна прогулянка"),
                              systemImage:"figure.walk").foregroundStyle(.purple)
                    } else {
                        Text(t("Apple Maps uses data. The route line stays available on your device.", "Для Карт Apple потрібен інтернет. Лінія маршруту зберігається на пристрої."))
                    }
                }
                Section {
                    HStack(spacing:12) {
                        Button { addStop() } label: {
                            Label(t("Add stop","Зупинка"),systemImage:"plus.circle")
                        }.accessibilityIdentifier("tripAddStop")
                        .disabled(trip.stops.count >= 100)
                        Spacer()
                        Button { addingWalk = true } label: {
                            Label(t("Add walk","Прогулянка"),systemImage:"figure.walk")
                        }.foregroundStyle(.purple).accessibilityIdentifier("tripAddWalk")
                    }.buttonStyle(.borderless).font(.headline).frame(minHeight:40)
                }
                Section {
                    TripTimingDisplay(tripID:trip.id)
                    Stepper(t("Starting pace","Початкова швидкість")+"  \(trip.pace) "+t("km/h","км/год"),value:$trip.pace,in:5...50)
                    if preview {
                        Stepper(t("Preview start","Початок для перегляду")+"  "+clock(trip.departure),value:$trip.departure,in:0...1439,step:5)
                        Stepper(t("Return by","Повернутися до")+"  "+clock(trip.returnBy),value:$trip.returnBy,in:0...1439,step:5)
                    }
                } header: {
                    Text(t("Timing","Розклад"))
                } footer: {
                    Text(t("Start whenever you like. Arrival times adapt to your actual start and cycling speed.",
                           "Стартуйте, коли зручно. Час прибуття залежить від фактичного старту й швидкості їзди."))
                }
                Section(t("Stops and walks","Зупинки й прогулянки")) {
                    ForEach(Array(trip.stops.enumerated()),id:\.element.id) { i, stop in
                        let time = trip.planned(trip.track.stops[i])
                        Button { editing = stop } label: {
                            TripStopCell(stop:stop,time:preview ? clock(time) :
                                (i == 0 ? t("Start","Старт") : "+" + duration(time-trip.departure)))
                        }.accessibilityIdentifier("tripEditStop-\(i)")
                    }
                }
            }
            .disabled(saving)
            .interactiveDismissDisabled(saving)
            .navigationTitle(t("Route planner","Планувальник"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button(t("Cancel","Скасувати")) { dismiss() }
                        .disabled(saving).accessibilityIdentifier("tripEditorCancel")
                }
            }
            .safeAreaInset(edge:.bottom) {
                Button(action:save) {
                    Label(t("Save & open route","Зберегти й відкрити"),systemImage:"map")
                }.buttonStyle(Primary()).disabled(saving || ride.active || trip.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("tripEditorSave")
                    .padding().background(.regularMaterial)
            }
            .confirmationDialog(t("Add a walk","Додати прогулянку"),isPresented:$addingWalk,titleVisibility:.visible) {
                Button(t("Free walk","Вільна прогулянка")) { addStop(walking:true) }
                    .disabled(trip.stops.count >= 100).accessibilityIdentifier("freeWalk")
                Button(t("Import walking GPX","Імпортувати піший GPX")) { walkingFile = true }
                    .accessibilityIdentifier("autoWalk")
                Button(t("Cancel","Скасувати"),role:.cancel) {}
            } message: {
                Text(t("Choose a stop to explore on foot, or let the GPX suggest where to park the bikes.",
                       "Виберіть зупинку для прогулянки або додайте GPX, щоб знайти місце для велосипедів."))
            }
            .fileImporter(isPresented:$walkingFile,allowedContentTypes:[.item]) { result in
                guard case let .success(url) = result else { return }
                let plan = trip
                saving = true
                Task {
                    defer { saving = false }
                    do {
                        editing = try await Task.detached(priority:.userInitiated) {
                            let walk = try TripLibrary.loadTrack(url)
                            return try plan.proposedWalk(walk,name:url.deletingPathExtension().lastPathComponent)
                        }.value
                    } catch { issue = error.localizedDescription }
                }
            }
            .sheet(item:$editing) { stop in TripStopEditor(trip:$trip,stop:stop) }
            .alert(t("Route planner","Планувальник"), isPresented:errorVisible($issue)) {
                Button("OK",role:.cancel) {}
            } message: { Text(issue ?? "") }
        }
    }

    private func addStop(walking:Bool = false) {
        var place = trip.track.length / 2, longest = 0.0
        for (a,b) in zip(trip.stops,trip.stops.dropFirst()) where b.meters - a.meters > longest {
            longest = b.meters - a.meters
            place = a.meters + longest / 2
        }
        editing = TripStop(title:walking ? t("Walk break","Прогулянка") : "",
                           meters:place, minutes:walking ? 30 : 10, freeWalk:walking ? true : nil)
    }

    private func save() {
        guard !ride.active else { return }
        trip.title = trip.title.trimmingCharacters(in:.whitespacesAndNewlines)
        saving = true
        let saved = trip
        Task {
            defer { saving = false }
            do {
                try await Task.detached { try TripLibrary.save(saved) }.value
                guard !ride.active else { return }
                dismiss()
                ride.selectTrip(saved,savedInLibrary:true)
                ride.panel = nil
                ride.tab = 0
            } catch { issue = error.localizedDescription }
        }
    }
}

private func errorVisible(_ issue: Binding<String?>) -> Binding<Bool> {
    Binding(get:{ issue.wrappedValue != nil },set:{ if !$0 { issue.wrappedValue = nil } })
}

private struct TripStopEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var trip: Trip
    @State var stop: TripStop
    @State private var importing = false
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var issue: String?
    @State private var loading = false
    @State private var deleting = false

    var fixed: Bool { stop.id == trip.stops.first?.id || stop.id == trip.stops.last?.id }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(t("Stop name","Назва зупинки"),text:$stop.title)
                        .font(.headline).accessibilityIdentifier("tripStopTitle")
                    TextField(t("What should we look for?","Що тут варто побачити?"),text:$stop.note,axis:.vertical)
                        .lineLimit(2...8).accessibilityIdentifier("tripStopNote")
                    if stop.walk == nil {
                        Toggle(isOn:Binding(get:{stop.freeWalk == true}, set:{ enabled in
                            stop.freeWalk = enabled ? true : nil
                            if enabled && stop.minutes == 0 { stop.minutes = 30 }
                        })) {
                            Label(t("Free walk","Вільна прогулянка"),systemImage:"figure.walk")
                        }.tint(.purple).accessibilityIdentifier("freeWalkToggle")
                    }
                    Stepper(t("Stop time","Тривалість")+"  "+duration(stop.minutes),value:$stop.minutes,in:0...720,step:5)
                }
                Section {
                    TripPreviewMap(trip:trip,selected:stop,onPlace:fixed ? nil : { meters in
                        stop.meters = meters
                    })
                    LabeledContent(t("From start","Від старту"),value:distanceText(stop.meters))
                    if !fixed {
                        Slider(value:$stop.meters,in:0...trip.track.length)
                            .accessibilityLabel(t("Distance from start","Відстань від старту"))
                            .accessibilityIdentifier("tripStopDistance")
                    }
                } footer: {
                    if !fixed {
                        Text(t("Tap the route or move the slider to position this stop.", "Торкніться маршруту або посуньте повзунок, щоб обрати місце зупинки."))
                    }
                }
                media
                if !fixed && trip.stops.contains(where:{ $0.id == stop.id }) {
                    Button(t("Delete stop","Видалити зупинку"),role:.destructive) { deleting = true }
                }
            }
            .disabled(loading)
            .navigationTitle(t("Edit stop","Зупинка")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button(t("Cancel","Скасувати")) { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button(t("Done","Готово")) {
                        do {
                            stop.title = stop.title.trimmingCharacters(in:.whitespacesAndNewlines)
                            try trip.update(stop)
                            dismiss()
                        } catch { issue = error.localizedDescription }
                    }
                    .disabled(loading || stop.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("tripStopSave")
                }
            }
            .confirmationDialog(t("Delete this stop?","Видалити зупинку?"),isPresented:$deleting,titleVisibility:.visible) {
                Button(t("Delete stop","Видалити зупинку"),role:.destructive) {
                    do { try trip.removeStop(stop.id); dismiss() }
                    catch { issue = error.localizedDescription }
                }
            }
            .alert(t("Edit stop","Зупинка"),isPresented:errorVisible($issue)) {
                Button("OK",role:.cancel) {}
            } message: { Text(issue ?? "") }
            .fileImporter(isPresented:$importing,allowedContentTypes:[.item]) { result in
                guard case let .success(url) = result else { return }
                loading = true
                Task {
                    defer { loading = false }
                    do {
                        let walk = try await Task.detached { try TripLibrary.loadTrack(url) }.value
                        stop.walk = walk
                        stop.freeWalk = nil
                        stop.minutes = max(stop.minutes,min(720,Int(ceil(walk.length/400))*5))
                    } catch { issue = (error as? TripIssue ?? .route).localizedDescription }
                }
            }
            .onChange(of:pickedPhoto) { _, picked in
                guard let picked else { return }
                loading = true
                Task {
                    defer { loading = false; pickedPhoto = nil }
                    do {
                        guard let data = try await picked.loadTransferable(type:Data.self) else { throw TripIssue.photo }
                        stop.photo = try await Task.detached { try TripPhoto.prepare(data) }.value
                    } catch { issue = TripIssue.photo.localizedDescription }
                }
            }
        }
    }

    @ViewBuilder private var media: some View {
        Section(t("Walking route","Пішохідний маршрут")) {
            if stop.freeWalk == true && stop.walk == nil {
                Text(t("Park here and explore at your own pace. The ride keeps your place until you return.",
                       "Залиште велосипеди тут і гуляйте вільно. Ваш прогрес на велотреку збережеться."))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Button { importing = true } label: {
                Label(t("Attach a walking GPX","Додати GPX прогулянки"),systemImage:"figure.walk")
            }.accessibilityIdentifier("tripAttachWalk")
            if let walk = stop.walk {
                let point = trip.track.at(stop.meters)
                Label(distanceText(walk.length),systemImage:"figure.walk").font(.headline).foregroundStyle(.purple)
                LabeledContent(t("To trailhead","До початку стежки"),value:distanceText(point.meters(to:walk.points[0])))
                if walk.points[0].meters(to:point) > 150 || walk.points[walk.points.count-1].meters(to:point) > 150 {
                    Text(t("This walk starts or ends over 150 m from the stop. Check the route back to the bikes.", "Початок або кінець прогулянки далі ніж за 150 м від зупинки. Перевірте шлях до велосипедів."))
                        .font(.footnote).foregroundStyle(.orange)
                }
                Button(t("Remove walk","Вилучити прогулянку"),role:.destructive) { stop.walk = nil }
            }
        }
        Section(t("Photo","Фото")) {
            if let data = stop.photo, let image = UIImage(data:data) {
                Image(uiImage:image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius:12))
                Button(t("Remove photo","Вилучити фото"),role:.destructive) { stop.photo = nil }
            }
            PhotosPicker(selection:$pickedPhoto,matching:.images) {
                Label(t("Choose photo","Вибрати фото"),systemImage:"photo")
            }.accessibilityIdentifier("tripAttachPhoto")
            if loading { ProgressView() }
        }
    }
}
