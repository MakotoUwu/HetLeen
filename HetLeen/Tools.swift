import SwiftUI
import SwiftData
import UserNotifications
import UniformTypeIdentifiers

struct Statistics: View {
    @Environment(Ride.self) var ride
    var body: some View {
        List {
            Section(t("Cycling","Велосипедом")) {
                LabeledContent(t("Distance","Відстань"),value:km(ride.ridden))
                LabeledContent(t("Remaining","Залишилось"),value:km(ride.remaining))
                LabeledContent(t("Moving time","Час руху"),value:duration(Int(ride.movingTime/60)))
                LabeledContent(t("Average","Середня швидкість"),value:String(format:"%.1f",ride.previewing ? Double(ride.pace) : ride.workout.average)+t(" km/h"," км/год"))
                if !ride.previewing {
                    LabeledContent(t("Elapsed","Минуло"),value:duration(Int(ride.elapsed/60)))
                    LabeledContent(t("Ascent · estimate","Набір висоти"),value:distanceText(ride.workout.gain))
                    LabeledContent("GPS",value:ride.stale ? "—" : "±"+distanceText(ride.accuracy))
                }
            }
            Section(t("Ahead","Попереду")) {
                let times = ride.schedule
                if let point = ride.nextArrival {
                    LabeledContent(point.title,value:times.time(point))
                }
                LabeledContent(t("Finish estimate","Прогноз фінішу"),value:clock(times.finish))
                LabeledContent(t("Forecast pace","Швидкість для прогнозу"),value:String(format:"%.1f",times.speed)+t(" km/h"," км/год"))
                Text(t("Starts with your planned speed, then weighs the last three minutes of cycling most. Walks and pauses don’t change your cycling pace.",
                       "Спочатку враховуємо заплановану швидкість, потім більше зважаємо на останні три хвилини їзди. Прогулянки й паузи не змінюють темпу їзди."))
                    .font(.footnote).foregroundStyle(.secondary)
                Button(t("View plan","План дня")) { ride.panel = nil;ride.showTabs = true;ride.tab = 1 }
                Button(ride.trip == nil ? t("Walk at 57","Прогулянка на 57") : t("Switch to walking","Перейти до прогулянки")) { ride.walk() }
            }
        }.navigationTitle(t("Ride stats","Статистика"))
    }
}
struct History: View {
    @Environment(Ride.self) var ride
    @Environment(\.modelContext) var context
    @State private var preparing = false
    @State private var memory: MemorySource?
    @State private var action: RecordedAction?
    @Query(sort:\SavedRide.date,order:.reverse) var rides:[SavedRide]
    var body: some View {
        NavigationStack {
            List {
                if ride.active {
                    Button { ride.tab = 0 } label:{
                        Label(ride.previewing ? t("Return to preview","До перегляду") : t("Return to active ride","До поїздки"),systemImage:"location.fill")
                    }
                }
                if rides.isEmpty {
                    ContentUnavailableView {
                        Label(t("No rides yet","Поки що поїздок немає"),systemImage:"bicycle")
                    } description: {
                        Text(t("Finished rides stay on this iPhone. Try the loop in preview without recording GPS.", "Поїздки зберігаються на цьому iPhone. Перегляд працює без запису GPS."))
                    } actions: {
                        if !ride.active { Button(t("Preview route","Переглянути маршрут")) { ride.preview() }.buttonStyle(.borderedProminent) }
                    }.listRowBackground(Color.clear)
                }
                ForEach(rides) { item in
                    VStack(alignment:.leading,spacing:10) {
                        Text(item.date,format:.dateTime.day().month().year().hour().minute()).font(.caption).foregroundStyle(.secondary)
                        Text((item.title ?? "Het Leen") + (item.walkingOnly ? "" : " · "+km(item.distance))).font(.headline)
                        if let distance = item.walkingDistance, distance > 0 {
                            Label(distanceText(distance) + t(" on foot", " пішки"), systemImage:"figure.walk")
                                .font(.subheadline).foregroundStyle(Color.violet)
                        }
                        if !item.walkingOnly {
                            Text(recapTime(item.moving)+"  ·  "+String(format:"%.1f", item.distance*3.6/max(1,item.moving))+t(" km/h"," км/год")+"  ·  ↑ "+distanceText(item.gain))
                                .font(.subheadline)
                        }
                        Button { ride.finishedRide = item } label: {
                            Label(t("Ride recap", "Підсумки поїздки"), systemImage:"play.circle.fill")
                        }.buttonStyle(.borderless).accessibilityIdentifier("rideMemory")
                        if !ride.active && !item.walkingOnly {
                            Button {
                                let source = MemorySource(item)
                                if source.walk != nil { action = RecordedAction(source:source, reuse:true) }
                                else { reuse(source, source.bike) }
                            } label: {
                                Label(t("Use as route","Створити маршрут"),systemImage:"point.topleft.down.to.point.bottomright.curvepath")
                            }.buttonStyle(.borderless).disabled(preparing).accessibilityIdentifier("rideToRoute")
                        }
                        if item.walkingOnly, let walk = item.walkGPX {
                            ShareLink(item:RideFile(data:walk),preview:SharePreview("GPX")) {
                                Label(t("Export walk","Експорт прогулянки")+" · GPX",systemImage:"square.and.arrow.up")
                            }.buttonStyle(.borderless).accessibilityIdentifier("rideExport")
                        } else if (item.walkingDistance ?? 0) > 0 {
                            Button {
                                action = RecordedAction(source:MemorySource(item), reuse:false)
                            } label: {
                                Label(t("Export GPX","Експорт GPX"),systemImage:"square.and.arrow.up")
                            }.buttonStyle(.borderless).accessibilityIdentifier("rideExport")
                        } else {
                            ShareLink(item:RideFile(data:item.recording),preview:SharePreview("GPX")) {
                                Label(t("Export ride","Експорт поїздки")+" · GPX",systemImage:"square.and.arrow.up")
                            }.buttonStyle(.borderless).accessibilityIdentifier("rideExport")
                        }
                    }.padding(.vertical,8)
                }.onDelete { offsets in
                    for i in offsets { context.delete(rides[i]) }
                    do { try context.save() } catch { context.rollback(); ride.message = error.localizedDescription }
                }
                Section { GPXActions() }
            }.navigationTitle(t("Rides","Поїздки"))
                .sheet(item:$memory) { MemoryView(source:$0) }
                .sheet(item:$action) { request in
                    RecordingOptions(request:request) { data in
                        action = nil
                        reuse(request.source, data)
                    }
                }
                #if DEBUG && targetEnvironment(simulator)
                .onReceive(NotificationCenter.default.publisher(for:Notification.Name("rideExportDemo"))) { notification in
                    guard ride.tab == 3, let first = rides.first else { return }
                    action = RecordedAction(source:MemorySource(first), reuse:notification.object as? Int == 1)
                }
                .onReceive(NotificationCenter.default.publisher(for:Notification.Name("rideExportClose"))) { _ in
                    action = nil
                }
                .onReceive(NotificationCenter.default.publisher(for:Notification.Name("memoryDemo"))) { _ in
                    guard ride.tab == 3 else { return }
                    memory = .example()
                }
                #endif
                .toolbar { ToolbarItem(placement:.topBarTrailing) {
                    Button { ride.panel = .settings } label:{ Image(systemName:"gearshape") }
                } }
        }
    }

    private func reuse(_ source:MemorySource, _ data:Data) {
        preparing = true
        let name = String((source.title + " · " + source.date.formatted(date:.abbreviated,time:.omitted)).prefix(100))
        Task {
            defer { preparing = false }
            do {
                let trip = try await Task.detached { try Trip.fromGPX(data,title:name) }.value
                guard !ride.active, TripInbox.shared.pending == nil else { return }
                TripInbox.shared.pending = trip
                ride.tab = 4
            } catch { ride.message = error.localizedDescription }
        }
    }
}

private struct RecordedAction: Identifiable {
    let source: MemorySource
    let reuse: Bool
    var id: UUID { source.id }
}

private struct RecordingOptions: View {
    let request: RecordedAction
    let onReuse: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var mixed: Data?
    @State private var failure: String?
    private var source: MemorySource { request.source }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let mixed {
                        option(mixed, walking:true).accessibilityIdentifier("rideExportMixed")
                    } else if let failure {
                        Text(failure).font(.footnote).foregroundStyle(.secondary)
                    } else { ProgressView(t("Preparing walks…","Готуємо прогулянки…")) }
                    option(source.bike, walking:false).accessibilityIdentifier("rideExportCycling")
                } header: {
                    Text(source.title)
                } footer: {
                    Text(request.reuse
                         ? t("Review the new route before saving. The original recording stays in Rides.",
                             "Перегляньте новий маршрут перед збереженням. Запис залишиться в розділі «Поїздки».")
                         : t("GPX includes recorded locations and times. Walks appear as separate tracks in the same file.",
                             "GPX містить записані координати й час. Прогулянки зберігаються як окремі треки в тому ж файлі."))
                }
            }
            .navigationTitle(request.reuse ? t("Use as route","Створити маршрут") : t("Export GPX","Експорт GPX"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button(t("Done","Готово")) { dismiss() }.accessibilityIdentifier("rideExportClose")
            }
        }
        .presentationDetents([.medium,.large])
        .task {
            let recording = source
            guard let walk = recording.walk else { failure = t("No recorded walks.","Немає записаних прогулянок."); return }
            do {
                let data = try await Task.detached(priority:.userInitiated) {
                    try RecordedGPX.mixed(bike:recording.bike,walk:walk,title:recording.title)
                }.value
                if !Task.isCancelled { mixed = data }
            } catch { failure = error.localizedDescription }
        }
    }

    @ViewBuilder private func option(_ data:Data, walking:Bool) -> some View {
        let title = walking ? t("Ride & walks","Вело й піші треки") : t("Cycling only","Лише велотрек")
        let subtitle = km(source.bikeMeters) + (walking ? "  +  " + distanceText(source.walkMeters ?? 0) + t(" on foot"," пішки") : "")
        let row = HStack(spacing:14) {
            Image(systemName:walking ? "figure.walk" : "bicycle")
                .font(.title3.weight(.medium))
                .frame(width:40,height:40)
                .background((walking ? Color.violet : Color.accent).opacity(0.11),in:RoundedRectangle(cornerRadius:12))
                .foregroundStyle(walking ? Color.violet : Color.accent)
            VStack(alignment:.leading,spacing:4) {
                Text(title).font(.headline).foregroundStyle(Color.primary)
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName:request.reuse ? "chevron.right" : "square.and.arrow.up")
        }.padding(.vertical,6).contentShape(Rectangle())
        if request.reuse {
            Button { onReuse(data) } label: { row }
        } else {
            ShareLink(item:RideFile(data:data),preview:SharePreview(title + " · GPX")) { row }
        }
    }
}

private struct RideFile: Transferable {
    var data: Data
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType:UTType(importedAs:"com.topografix.gpx")) { $0.data }.suggestedFileName("Ride.gpx")
    }
}
struct GPXActions:View {
    @Environment(Ride.self) var ride
    var body: some View {
        if let trip = ride.trip { TripShareButton(trip:trip) }
        else { ShareLink(item:resource("HetLeen.gpx")) { Label(t("Share route GPX","Поділитися GPX"),systemImage:"square.and.arrow.up") } }
        Button { ride.tab = 4 } label:{ Label(t("My routes & GPX import","Мої маршрути й імпорт GPX"),systemImage:"folder") }
        ActionLink("cycle.travel","https://cycle.travel/map","bicycle")
    }
}
struct Settings: View {
    @Environment(Ride.self) var ride
    @AppStorage("pitch") private var pitch = 53.0
    @Binding var awake: Bool
    @AppStorage("alerts") private var alerts = false
    @AppStorage("autoZoom") private var autoZoom = true
    @AppStorage("suggestRide") private var suggestRide = true
    @State private var permissionMessage = false
    var body: some View {
        @Bindable var ride = ride
        Form {
            Section {
                NavigationLink { GuidanceSettings() } label: {
                    Label(t("Guidance & battery","Підказки та заряд"),systemImage:"speaker.wave.2")
                }
            }
            Section(t("Map","Карта")) {
                Button { ride.panel = .maps } label: { Label(t("Map & layers","Карта та шари"),systemImage:"square.3.layers.3d") }
                Toggle(t("Suggest a ride on the map","Пропонувати маршрут на карті"),isOn:$suggestRide)
                    .accessibilityIdentifier("suggestRide")
                Toggle(t("Keep north up","Північ угорі"),isOn:$ride.northUp)
                Toggle(t("Zoom with speed","Масштаб за швидкістю"),isOn:$autoZoom)
                LabeledContent(t("Perspective","Перспектива"),value:"\(Int(pitch))°")
                Slider(value:$pitch,in:0...70,step:1)
                Text(t("Drag two fingers up or down to tilt. Tap 2D to flatten the map or the location arrow to follow again.", "Проведіть двома пальцями вгору чи вниз для нахилу карти. Для пласкої карти натисніть 2D. Стрілка поверне стеження.")).font(.footnote).foregroundStyle(.secondary)
            }
            LiveSettings()
            Section(t("Recording","Запис")) {
                Toggle(isOn:$awake) {
                    Text(t("Keep screen awake","Не гасити екран"))
                    Text(t("While riding, even at stops. Pause to allow Auto-Lock.",
                           "Під час їзди й на зупинках. На паузі автоблокування знову працює."))
                }.accessibilityIdentifier("keepScreenAwake")
                Toggle(t("Junction & off-route alerts","Сповіщення про вузли та відхилення"),isOn:$alerts)
                    .onChange(of:alerts) {
                        if alerts {
                            Task {
                                let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound])) ?? false
                                if !granted { alerts = false;permissionMessage = true }
                            }
                        }
                    }
                if permissionMessage { ActionLink(t("Allow notifications in Settings","Дозволити сповіщення"),UIApplication.openSettingsURLString) }
                Text(t("Start ride enables GPS, including with the screen locked. Pausing stops location recording. GPS tracks are kept on this device.", "Початок поїздки вмикає GPS навіть на заблокованому екрані. Пауза зупиняє запис місця. Треки зберігаються на пристрої.")).font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                if !ride.browsing && ride.trip == nil {
                NavigationLink { Rental() } label: { Label("Blue-bike · Eeklo",systemImage:"bicycle") }
                NavigationLink { ScheduleEditor() } label: { Label(t("Ride timing","Час поїздки"),systemImage:"clock") }
                NavigationLink { ParkGuide() } label:{ Label(t("Park maps","Карти парку"),systemImage:"tree") }
                ShareLink(item:resource("HetLeen.gpx")) { Label(t("Share route GPX","Експорт GPX"),systemImage:"square.and.arrow.up") }
                }
                NavigationLink { Sources() } label:{ Label(t("Maps & photo credits","Карти та автори фото"),systemImage:"info.circle") }
            }
        }.navigationTitle(ride.browsing ? t("Map settings","Налаштування карти") : t("Ride settings","Налаштування"))
    }
}
struct Sources: View {
    var body: some View {
        List {
            Section(t("Offline map","Офлайн-карта")) {
                Text(t("Offline maps use MapLibre and local OpenStreetMap data. This guide follows a fixed GPX. Follow the green junction signs and local closures. Use cycle.travel for separate routing.", "Офлайн-карти MapLibre на основі OpenStreetMap. Це гід за GPX. Зважайте на зелені вказівники й перекриття. Для інших маршрутів є cycle.travel."))
                ActionLink("© OpenStreetMap contributors · ODbL","https://www.openstreetmap.org/copyright")
                ActionLink("Geofabrik · Belgium · 30 Dec 2026","https://download.geofabrik.de/europe/belgium.html")
                ActionLink("Routen · Het Leen GPX",Web.route)
                ActionLink("Provincie Oost-Vlaanderen · Het Leen",Web.park)
                ActionLink("Kabouterpad · RouteYou",Web.paths)
                ActionLink("Blue-bike",Web.bike)
                ActionLink("De Bosserie",Web.contact)
            }
            Section(t("Photos · Wikimedia Commons","Фото · Wikimedia Commons")) {
                ForEach(Picture.all) { p in
                    VStack(alignment:.leading,spacing:5) {
                        HStack {
                            Photo(key:p.id).frame(width:60,height:60).clipShape(RoundedRectangle(cornerRadius:12))
                            VStack(alignment:.leading) {
                                ActionLink(p.title,p.source)
                                Text(p.author).font(.caption)
                            }
                        }
                        ActionLink(p.license,p.licenseURL)
                        Text(p.changes).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }.navigationTitle(t("Sources","Джерела"))
    }
}
