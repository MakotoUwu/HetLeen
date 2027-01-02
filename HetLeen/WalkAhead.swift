import SwiftUI

/// A planned walking stop can exist without any mapped path.
struct PlannedWalk {
    let stop: Checkpoint
    let path: Track?
    let name: String
    let minutes: Int

    var subtitle: String {
        let detail = path.map { km($0.length) } ?? (minutes > 0 ? duration(minutes) : t("Free walk","Вільна прогулянка"))
        return name + " · " + detail
    }
}

struct WalkApproach {
    let walk: PlannedWalk
    let meters: Double
    let atStop: Bool

    var title: String {
        if atStop { return t("Walk stop","Місце прогулянки") }
        return t("Walk in ","Прогулянка через ") + distanceText(meters)
    }
}

extension Ride {
    var includesParkWalk: Bool { trip == nil && plan.walkMinutes > 0 }

    func plannedWalk(at id:Int, includingSkipped:Bool = false) -> PlannedWalk? {
        guard track.stops.indices.contains(id) else { return nil }
        let stop = track.stops[id]
        if let trip {
            let item = trip.stops[id]
            guard item.isWalk else { return nil }
            return PlannedWalk(stop:stop,path:item.walk,name:item.title,minutes:item.minutes)
        }
        guard id == 12, includesParkWalk || includingSkipped else { return nil }
        return PlannedWalk(stop:stop,path:ParkData.walk,name:"Kabouterpad",minutes:plan.walkMinutes)
    }

    var plannedWalks: [PlannedWalk] {
        track.stops.indices.compactMap { plannedWalk(at:$0) }
    }

    // Explicitly viewing the guide still works if its scheduled break is disabled.
    var inspectingParkWalk: Bool { trip == nil && inspectedWalkID == 12 }

    var visibleWalks: [PlannedWalk] {
        if inspectingParkWalk, !includesParkWalk, let guide = plannedWalk(at:12, includingSkipped:true) {
            return [guide]
        }
        return plannedWalks
    }

    var mappedWalks: [PlannedWalk] {
        plannedWalks.filter { $0.path != nil }
    }

    var showingSavedWalkAction: Bool {
        guard undoLabel == nil, let approach = walkAhead else { return false }
        return approach.atStop || (!follow && inspectedWalkID == approach.walk.stop.id)
    }

    /// Use the cycling distance to the saved stop, not a straight line to the
    /// trail. In particular, two sides of a GPX recording gap can share a km.
    var walkAhead: WalkApproach? {
        guard (previewing || (mode == .live && canSaveBike)), !walkMap, !offRoute,
              !stale, accessDistance == nil, let here = actualPosition else { return nil }
        let route = track, distance = progress
        for stop in route.stops {
            let delta = stop.meters - distance
            if delta > 200 { break }
            guard delta >= -35, !navigator.dismissed.contains(stop.id),
                  let walk = plannedWalk(at:stop.id) else { continue }
            if !previewing {
                if workout.startedWalks?.contains(stop.id) == true { continue }
                if visited.contains(stop.id) && (workout.arrived[stop.id] == nil || delta > 35) { continue }
            }
            let start = min(distance,stop.meters), end = max(distance,stop.meters)
            guard !route.segmentStarts.dropFirst().contains(where:{
                route.chain[$0] > start && route.chain[$0] <= end
            }) else { continue }
            let atStop = abs(delta) <= 35 && here.meters(to:stop.point) <= 35
            guard delta > 0 || atStop else { continue }
            return WalkApproach(walk:walk,meters:max(0,delta),atStop:atStop)
        }
        return nil
    }

    func inspectWalk(_ id:Int) {
        guard !walkMap, let walk = plannedWalk(at:id) else { return }
        // The same cycling map can frame the entire path. Do not save a
        // parking pin or touch the active riding session until Start walk.
        if previewing { playing = false }
        frame(walk.stop.point)
        inspectedWalkID = id
    }

    func recenterRide() {
        inspectedWalkID = nil
        focusPoint = nil
        nearbyDestination = nil
        follow = true
        resetMap = UUID()
    }
}

private extension Color {
    static var walkInk: Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(red:0.81,green:0.72,blue:1,alpha:1)
                : UIColor(red:0.34,green:0.18,blue:0.64,alpha:1)
        })
    }
}

struct SavedWalkPicker: View {
    @Environment(Ride.self) private var ride
    let walks: [PlannedWalk]

    var body: some View {
        if let first = walks.first {
            if walks.count == 1 {
                Button { ride.showWalkRoute(at:first.stop.id) } label: {
                    label(first.subtitle)
                }.buttonStyle(.plain).accessibilityIdentifier("showSavedWalk")
            } else {
                Menu {
                    ForEach(walks,id:\.stop.id) { walk in
                        Button(walk.subtitle) { ride.showWalkRoute(at:walk.stop.id) }
                    }
                } label: {
                    label(t("Choose a walk","Виберіть прогулянку"))
                }.accessibilityIdentifier("chooseSavedWalk")
            }
        }
    }

    private func label(_ title:String) -> some View {
        HStack(spacing:8) {
            Image(systemName:"figure.walk")
            Text(title).foregroundStyle(Color.primary).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength:0)
            if walks.count == 1 {
                Text(t("Show walk","На карті")).fixedSize()
            }
            Image(systemName:walks.count == 1 ? "map.fill" : "chevron.up.chevron.down")
        }
        .font(.subheadline.weight(.semibold)).foregroundStyle(Color.walkInk)
        .padding(.horizontal,14).frame(minHeight:46)
        .background(Color.violet.opacity(0.12),in:RoundedRectangle(cornerRadius:16))
    }
}

struct WalkAheadCard: View {
    @Environment(Ride.self) private var ride
    let approach: WalkApproach
    var body: some View {
        let walk = approach.walk
        let inspecting = ride.inspectedWalkID == walk.stop.id && !ride.follow
        HStack(spacing:4) {
            Button {
                if inspecting { ride.recenterRide() }
                else { ride.inspectWalk(walk.stop.id) }
            } label: {
                HStack(spacing:10) {
                    Image(systemName:"figure.walk").font(.title3.bold())
                        .frame(width:36,height:36).foregroundStyle(.white).background(Color.violet,in:.circle)
                    VStack(alignment:.leading,spacing:2) {
                        Text(approach.title).font(.system(.headline,design:.rounded,weight:.bold))
                            .monospacedDigit().foregroundStyle(Color.walkInk)
                        Text(walk.subtitle).font(.caption.weight(.medium)).foregroundStyle(.primary)
                    }.lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength:0)
                    if !approach.atStop {
                        Image(systemName:inspecting ? "location.fill" : "map.fill").foregroundStyle(Color.walkInk)
                    }
                }.frame(minHeight:48).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(inspecting ? t("Follow the ride again.","Знову стежити за поїздкою.") :
                t("Show this stop and its path on the cycling map.","Показати зупинку та стежку на велокарті."))
            .accessibilityIdentifier("walkAhead")
            if approach.atStop {
                Button {
                    guard let current = ride.walkAhead, current.atStop, current.walk.stop.id == walk.stop.id else { return }
                    ride.walk(stopID:walk.stop.id)
                } label: {
                    Text(ride.previewing ? t("Preview","Перегляд") : t("Start walk","Почати"))
                        .font(.subheadline.bold()).foregroundStyle(.white)
                        .padding(.horizontal,12).frame(minHeight:44).background(Color.violet,in:.capsule)
                }.buttonStyle(.plain).accessibilityIdentifier("startSavedWalk")
            }
            Button { ride.skipDiscovery(walk.stop.id) } label: {
                Image(systemName:"xmark").font(.subheadline.bold()).foregroundStyle(.secondary)
                    .frame(width:44,height:44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("dismissWalk")
                .accessibilityLabel(t("Dismiss walk reminder","Закрити нагадування про прогулянку"))
        }.padding(.leading,10).padding(.vertical,5)
            .background(Color.violet.opacity(0.12),in:RoundedRectangle(cornerRadius:18))
    }
}
