import SwiftUI
import MapKit

struct ParkingView: View {
    @Environment(Ride.self) var ride
    @State private var camera: MapCameraPosition = .automatic
    @State private var selected: Geo?
    @State private var gpsPin: (point:Geo, accuracy:Double)?
    @State private var confirm = false
    var fallback: Geo {
        if ride.trip == nil && ride.walkStopID == 12 { return ParkData.pois[4].point }
        return ride.walkTrack?.points.first ?? ride.walkPoint ?? ride.track.at(ride.progress)
    }
    private func choose(_ point:Geo, accuracy:Double? = nil) {
        gpsPin = accuracy.map { (point,$0) }
        selected = point
        camera = .region(.init(center:point.cl,latitudinalMeters:380,longitudinalMeters:380))
    }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                Label(ride.bike == nil ? t("Confirm where you parked","Уточніть місце стоянки") : t("Bike location saved","Місце велосипеда збережено"),systemImage:"bicycle")
                    .font(.title2.bold())
                Text(ride.canSaveBike ? "GPS ±"+distanceText(ride.accuracy) :
                    t("No recent precise fix. Drag the map under the pin or try GPS again.","Немає свіжих точних даних. Посуньте карту під позначкою або оновіть GPS."))
                    .foregroundStyle(.secondary).font(.subheadline)
                Map(position:$camera,interactionModes:[.pan,.zoom]) {
                    if let track = ride.walkTrack {
                        ForEach(track.segments.indices,id:\.self) { i in
                            MapPolyline(coordinates:track.segments[i].map(\.cl)).stroke(Color.violet,lineWidth:4)
                        }
                    }
                    let lines = ride.walkSegments
                    ForEach(lines.indices,id:\.self) { i in
                        if lines[i].count > 1 {
                            MapPolyline(coordinates:lines[i].map(\.cl)).stroke(Color.accent,lineWidth:4)
                        }
                    }
                    if let bike = ride.bike { Marker(t("Saved","Збережено"),systemImage:"bicycle",coordinate:bike.cl).tint(.blue) }
                    if let p = ride.position, ride.canSaveBike {
                        Marker("GPS",coordinate:p.cl).tint(.green)
                    }
                }.mapControls { MapScaleView() }
                .onMapCameraChange(frequency:.continuous) { change in
                    let c = change.region.center
                    selected = Geo(c.latitude,c.longitude)
                }
                .overlay {
                    Image(systemName:"mappin.circle.fill").font(.largeTitle).foregroundStyle(.white,Color.pine)
                        .shadow(radius:2).offset(y:-17).allowsHitTesting(false)
                }.frame(height:255).clipShape(RoundedRectangle(cornerRadius:20))
                .accessibilityIdentifier("parkingMap")
                if let p = selected { Text(String(format:"%.5f, %.5f",p.lat,p.lon)).font(.footnote.monospaced()) }
                Button {
                    if let selected {
                        // MapKit rounds the centre slightly. Moving the pin
                        // by hand replaces the GPS fix with a manual target.
                        let accuracy = gpsPin.flatMap { $0.point.meters(to:selected) <= 1 ? $0.accuracy : nil }
                        ride.setParking(selected,uncertainty:accuracy)
                        ride.findBike()
                    }
                } label: { Label(t("Save parking pin","Зберегти позначку"),systemImage:"mappin.and.ellipse") }
                    .buttonStyle(Primary()).disabled(selected == nil || ride.previewing).accessibilityIdentifier("confirmParking")
                HStack {
                    Button {
                        if ride.canSaveBike, let pos = ride.position { choose(pos,accuracy:ride.accuracy) }
                        else { ride.locate() }
                    } label: { Label(ride.canSaveBike ? t("Use GPS","За GPS") : t("Retry GPS","Оновити GPS"),systemImage:"location") }
                    Spacer()
                    if ride.bike != nil { Button(t("Find bikes","Знайти велосипеди")) { ride.findBike() } }
                }.font(.subheadline.bold())
                if ride.mode == .walking || ride.restoredWalking {
                    if let distance = ride.bikeDistance {
                        Label(t("Bike · ","До велосипеда · ") + distanceText(distance) + t(" in a straight line"," по прямій"),systemImage:"location")
                            .font(.subheadline.weight(.medium))
                    }
                    if ride.mode == .walking, ride.bike != nil, ride.walkDistance > 0 {
                        Button { ride.retrace() } label: {
                            Label(t("Retrace walk","Повернутися своїм шляхом"),systemImage:"arrow.uturn.backward")
                        }.buttonStyle(Primary(secondary:true)).accessibilityIdentifier("retraceFromParking")
                    }
                    Button { confirm = true } label: { Label(t("Resume cycling","Далі велосипедом"),systemImage:"bicycle") }
                        .buttonStyle(Primary(secondary:true)).accessibilityIdentifier("resumeBike")
                }
                Text(t("Apple Maps may need data. Your saved bike location stays available offline.","Для Карт Apple може знадобитися інтернет. Позначка велосипеда доступна офлайн."))
                    .font(.footnote).foregroundStyle(.secondary)
            }.padding()
        }.navigationTitle(t("Bike parking","Велопарковка"))
        .onAppear {
            if let bike = ride.bike { choose(bike,accuracy:ride.workout.parkingAccuracy) }
            else if ride.canSaveBike, let p = ride.position { choose(p,accuracy:ride.accuracy) }
            else { choose(fallback) }
        }
        .onChange(of:ride.canSaveBike) { _,valid in
            if valid, ride.bike == nil, !camera.positionedByUser, let p = ride.position { choose(p,accuracy:ride.accuracy) }
        }
        .confirmationDialog(t("Back at the bikes? Resuming clears this parking pin.","Ви біля велосипедів? Позначку буде видалено."),isPresented:$confirm,titleVisibility:.visible) {
            Button(t("Resume cycling","Далі велосипедом")) { ride.panel = nil; ride.resumeCycling() }
        }
    }
}
