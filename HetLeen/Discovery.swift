import SwiftUI

struct DiscoveryCard: View {
    @Environment(Ride.self) var ride
    let stop: Checkpoint

    var body: some View {
        let minutes = ride.stopMinutes(stop.id)
        HStack(spacing:11) {
            Button {
                ride.panel = ride.trip == nil ? .checkpoint(stop.id) : .tripStop(stop.id)
            } label: {
                HStack(spacing:12) {
                    Group {
                        if let trip = ride.trip {
                            let info = trip.stops[stop.id]
                            if let data = info.photo, let image = UIImage(data:data) {
                                Image(uiImage:image).resizable().scaledToFill()
                            } else {
                                Image(systemName:info.typeIcon).font(.title).frame(width:68,height:68)
                                    .background(Color.accent.opacity(0.1))
                            }
                        } else { Photo(key:Picture.key(stop.id)) }
                    }.frame(width:68,height:68).clipShape(RoundedRectangle(cornerRadius:15))
                    VStack(alignment:.leading,spacing:3) {
                        Label(distanceText(stop.meters-ride.progress) + t(" ahead"," попереду"),systemImage:"sparkle")
                            .font(.caption.weight(.bold)).foregroundStyle(Color.accent).monospacedDigit()
                        Text(stop.title).font(.system(.headline,design:.rounded)).foregroundStyle(.primary)
                        Text(t("Explore","Детальніше") + (minutes > 0 ? " · " + duration(minutes) : "") + "  ›")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Color.accent)
                    }.lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength:0)
                }
            }.buttonStyle(.plain).accessibilityIdentifier("discoverStop")
            Button(t("Skip","Пропустити")) {
                withAnimation(.snappy) { _ = ride.navigator.dismissed.insert(stop.id) }
            }.font(.subheadline.bold()).padding(.trailing,6).frame(minHeight:44)
                .accessibilityIdentifier("skipDiscovery")
        }.padding(9).background(Color.accent.opacity(0.075),in:RoundedRectangle(cornerRadius:20))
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
