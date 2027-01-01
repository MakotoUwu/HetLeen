import SwiftUI

struct DiscoveryCard: View {
    @Environment(Ride.self) var ride
    let stop: Checkpoint

    var body: some View {
        let minutes = ride.stopMinutes(stop.id)
        let compact = ride.compactDiscovery
        let side: CGFloat = compact ? 36 : 68
        HStack(spacing:8) {
            Button {
                ride.panel = ride.trip == nil ? .checkpoint(stop.id) : .tripStop(stop.id)
            } label: {
                HStack(spacing:12) {
                    Group {
                        if let trip = ride.trip {
                            let info = trip.stops[stop.id]
                            if let data = info.photo {
                                StopThumbnail(data:data)
                            } else {
                                Image(systemName:info.typeIcon).font(compact ? .body : .title).frame(width:side,height:side)
                                    .background(Color.accent.opacity(0.1))
                            }
                        } else { Photo(key:Picture.key(stop.id)) }
                    }.frame(width:side,height:side).clipShape(RoundedRectangle(cornerRadius:compact ? 10 : 15))
                    if compact {
                        Text(stop.title).font(.subheadline.bold()).foregroundStyle(.primary)
                            .lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength:0)
                        Text(distanceText(max(0,stop.meters-ride.progress)))
                            .font(.subheadline.bold()).monospacedDigit().foregroundStyle(Color.accent)
                            .fixedSize()
                    } else {
                        VStack(alignment:.leading,spacing:3) {
                            Label(distanceText(stop.meters-ride.progress) + t(" ahead"," попереду"),systemImage:"sparkle")
                                .font(.caption.weight(.bold)).foregroundStyle(Color.accent).monospacedDigit()
                            Text(stop.title).font(.system(.headline,design:.rounded)).foregroundStyle(.primary)
                            Text(t("Explore","Детальніше") + (minutes > 0 ? " · " + duration(minutes) : "") + "  ›")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(Color.accent)
                        }.lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength:0)
                    }
                }.frame(minHeight:44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("discoverStop")
            Button(t("Skip","Пропустити")) {
                ride.skipDiscovery(stop.id)
            }.font(.subheadline.bold()).padding(.horizontal,4).frame(minWidth:44,minHeight:44)
                .accessibilityIdentifier("skipDiscovery")
        }.padding(.horizontal,9).padding(.vertical,compact ? 2 : 9)
            .background(Color.accent.opacity(0.075),in:RoundedRectangle(cornerRadius:18))
    }
}

struct NearbyPlaces: View {
    @Environment(Ride.self) var ride
    let point: Geo
    var body: some View {
        let places = GuideIndex.local.near(point)
        if !places.isEmpty {
            VStack(alignment:.leading,spacing:8) {
                Text(t("Near this stop","Біля зупинки")).font(.headline)
                ForEach(places,id:\.self) { place in
                    Button { ride.showOnMap(place.point) } label: {
                        HStack {
                            Image(systemName:place.icon).frame(width:26)
                            Text(place.title).lineLimit(2)
                            Spacer()
                            Text(distanceText(point.meters(to:place.point))).foregroundStyle(.secondary)
                            Image(systemName:"arrow.up.right").font(.caption)
                        }.font(.subheadline.weight(.medium)).frame(minHeight:39)
                    }
                }
                Text(t("Straight-line distances · © OpenStreetMap","Відстань по прямій · © OpenStreetMap"))
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(15).background(Color.accent.opacity(0.065),in:RoundedRectangle(cornerRadius:18))
        }
    }
}

/// One offline snapshot when the sheet opens or the walker asks to refresh.
/// Only include path geometry returned by the walking graph.
struct WalkNearby: Sendable {
    struct Destination: Equatable, Sendable {
        let title, icon: String
        let point: Geo
        let path: [Geo]?
        let meters: Double
        // An easy walking pace of 4.5 km/h. A straight-line fallback has no ETA.
        var minutes: Int? { path == nil ? nil : max(1, Int(ceil(meters / 75))) }
    }

    let bike: Destination?
    let places: [Destination]

    static func search(from origin: Geo, bike: Geo?) -> Self {
        let region = MapPack.all().first { BuilderGraph.regions.contains($0.name) && $0.contains(origin) }
        let graph = region.flatMap { try? BuilderGraph.load($0.name) }
        let start = try? graph?.snap(origin, mode:.walk, radius:40)
        func destination(_ title: String, _ icon: String, _ point: Geo) -> Destination {
            if !Task.isCancelled, let graph, let start, region?.contains(point) == true,
               let end = try? graph.snap(point, mode:.walk, radius:40),
               let path = try? graph.route(from:start, to:end, mode:.walk, preference:.direct) {
                let meters = zip(path,path.dropFirst()).reduce(0.0) { $0 + $1.0.meters(to:$1.1) }
                return Destination(title:title,icon:icon,point:point,path:path,meters:meters)
            }
            return Destination(title:title,icon:icon,point:point,path:nil,meters:origin.meters(to:point))
        }

        let parking = bike.map { destination(t("Back to the bike","До велосипеда"),"bicycle",$0) }
        var places = [Destination]()
        // Prefer the named landmark over a second unnamed viewpoint at its pin.
        for poi in ParkData.pois where poi.icon != "bicycle" && origin.meters(to:poi.point) <= 1600 {
            places.append(destination(poi.name,poi.icon,poi.point))
        }
        for place in GuideIndex.local.near(origin) {
            guard !places.contains(where: {
                $0.title == place.title || ($0.icon == place.icon && $0.point.meters(to:place.point) < 35)
            }) else { continue }
            places.append(destination(place.title,place.icon,place.point))
        }
        places.sort { $0.meters < $1.meters }
        return Self(bike:parking,places:Array(places.prefix(6)))
    }
}

struct ExploreNearby: View {
    @Environment(Ride.self) private var ride
    @State private var result: WalkNearby?
    @State private var refresh = 0
    @State private var waiting = false
    @State private var live = false

    var body: some View {
        Group {
            if let result {
                List {
                    if let bike = result.bike {
                        Section {
                            row(bike, tint:.blue).accessibilityIdentifier("nearbyBike")
                        }
                    }
                    Section {
                        if result.places.isEmpty {
                            Text(t("No places in the offline guide within 1.6 km.",
                                   "В офлайн-путівнику немає місць у радіусі 1,6 км."))
                                .foregroundStyle(.secondary)
                        }
                        ForEach(result.places.indices,id:\.self) { index in
                            row(result.places[index],tint:.pine).accessibilityIdentifier("nearbyPlace-\(index)")
                        }
                    } header: {
                        Text(live ? t("From your location","Від вашого місця") : t("From the walk start","Від початку прогулянки"))
                    } footer: {
                        Text(t("Tap to see a place on the map. Walking estimates use nearby mapped paths at 4.5 km/h. Refresh after moving. © OpenStreetMap",
                               "Торкніться місця, щоб побачити його на карті. Час розраховано для найближчих стежок зі швидкістю 4,5 км/год. Оновіть після переміщення. © OpenStreetMap"))
                    }
                }
            } else if waiting {
                ContentUnavailableView(t("Waiting for GPS","Очікуємо GPS"),systemImage:"location.slash",
                    description:Text(t("Refresh when your position is available.","Оновіть, коли з’являться дані про ваше місце.")))
            } else {
                ProgressView(t("Finding walking paths…","Шукаємо пішохідні шляхи…"))
            }
        }
        .navigationTitle(t("Explore nearby","Що поруч"))
        .toolbar {
            ToolbarItem(placement:.topBarLeading) {
                Button { refresh += 1 } label: {
                    Label(t("Refresh","Оновити"),systemImage:"arrow.clockwise")
                }.disabled(result == nil && !waiting)
            }
        }
        .task(id:refresh) {
            result = nil
            live = ride.mode == .walking
            let source = live ? (ride.stale ? nil : ride.position) : (ride.walkTrack?.points.first ?? ride.walkPoint)
            waiting = source == nil
            guard let source else { return }
            let bike = ride.bike
            let work = Task.detached(priority:.userInitiated) {
                WalkNearby.search(from:source,bike:bike)
            }
            let snapshot = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            if !Task.isCancelled { result = snapshot }
        }
    }

    private func row(_ place: WalkNearby.Destination, tint: Color) -> some View {
        Button {
            ride.showOnMap(place.point,walk:true)
            ride.nearbyDestination = place
        } label: {
            HStack(spacing:12) {
                Image(systemName:place.icon)
                    .font(.headline).foregroundStyle(tint).frame(width:40,height:40)
                    .background(tint.opacity(0.11),in:.circle)
                VStack(alignment:.leading,spacing:5) {
                    Text(place.title).font(.headline).foregroundStyle(.primary)
                    HStack(spacing:5) {
                        if let minutes = place.minutes {
                            Image(systemName:"figure.walk")
                            Text("\(minutes)" + t(" min · "," хв · ") + distanceText(place.meters))
                        } else {
                            Text(distanceText(place.meters) + t(" · straight line"," · по прямій"))
                        }
                    }.font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer(minLength:4)
                Image(systemName:"map").font(.subheadline).foregroundStyle(tint)
            }.padding(.vertical,4).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
