import SwiftUI
import ActivityKit

extension Ride {
    var bannerState: RideActivity.ContentState {
        let foot = mode == .walking || restoredWalking || (previewing && walkMap)
        let needsFix = stale && !previewing
        let point = next
        let metres = distanceText(max(0, point.meters-progress))
        let time = clock(eta(point))
        let target = foot ? t("Parked bikes","Велосипеди") : point.title
        let direct = bike.flatMap { b in actualPosition.map { distanceText($0.meters(to:b)) } }
        let detail = paused ? t("Open to resume","Відкрийте, щоб продовжити") :
            needsFix ? t("Waiting for GPS","Очікуємо GPS") :
            foot ? (bike == nil ? t("Set a parking pin","Позначте парковку") : t("Straight-line distance","Відстань по прямій")) :
            (offRoute ? t("Off route","Поза маршрутом") : time + "  ·  " + km(remaining) + t(" left"," залишилось"))
        return .init(mode: paused ? t("Paused","Пауза") : foot ? t("Walking","Пішки") : t("Cycling","На велосипеді"),
                     icon: paused ? "pause.fill" : foot ? "figure.walk" : "bicycle",
                     destination:target, distance:needsFix || paused ? "—" : foot ? (direct ?? "—") : metres,
                     detail:detail, paused:paused)
    }
}

/// GPS fixes and explicit mode changes drive the activity even while the scene is inactive.
@MainActor final class RideStatus {
    static let shared = RideStatus()
    private var lastUpdate = Date.distantPast
    private var previous: RideActivity.ContentState?
    private var update: Task<Void,Never>?
    private var enabled: Bool { UserDefaults.standard.bool(forKey:"liveActivity") }
    func sync(_ ride: Ride, force: Bool = false) {
        let running = enabled && ride.active && !ride.previewing && ActivityAuthorizationInfo().areActivitiesEnabled
        if !running {
            if !force && previous == nil { return }
            update?.cancel()
            previous = nil
            let ids = Set(Activity<RideActivity>.activities.map(\.id))
            Task.detached {
                for item in Activity<RideActivity>.activities where ids.contains(item.id) {
                    await item.end(nil,dismissalPolicy:.immediate)
                }
            }
            return
        }
        let now = Date()
        let interval = now.timeIntervalSince(lastUpdate)
        // Mode changes call sync(force:true). For normal GPS updates, skip
        // all ETA, formatting and ActivityKit work inside the debounce window.
        guard force || previous == nil || interval > 10 else { return }
        let state = ride.bannerState
        guard force || previous?.mode != state.mode || interval >= 60 || (state != previous && interval > 10) else { return }
        lastUpdate = now
        previous = state
        let content = ActivityContent(state:state, staleDate:now.addingTimeInterval(120))
        if let activity = Activity<RideActivity>.activities.first {
            update?.cancel()
            let id = activity.id
            update = Task.detached {
                guard !Task.isCancelled else { return }
                await Activity<RideActivity>.activities.first(where:{ $0.id == id })?.update(content)
            }
        } else if UIApplication.shared.applicationState == .active {
            do { _ = try Activity.request(attributes: RideActivity(), content: content, pushType:nil) }
            catch { if force { ride.message = error.localizedDescription } }
        }
    }
}

struct LiveSettings: View {
    @Environment(Ride.self) var ride
    @AppStorage("liveActivity") private var enabled = false
    var body: some View {
        Section {
            Toggle(t("Live Activity","Дії наживо"),isOn:$enabled).accessibilityIdentifier("liveActivity")
                .onChange(of:enabled) { RideStatus.shared.sync(ride,force:true) }
            RideBanner(state: ride.bannerState).clipShape(RoundedRectangle(cornerRadius:20))
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            Text(t("Preview of your Lock Screen. During recording, your next stop and distance also appear in the Dynamic Island on supported iPhones. These can be seen while locked.","Попередній перегляд. Під час запису зупинка й відстань видимі на екрані блокування та в Dynamic Island сумісних iPhone."))
                .font(.footnote).foregroundStyle(.secondary)
            if !ActivityAuthorizationInfo().areActivitiesEnabled {
                ActionLink(t("Allow Live Activities in Settings","Дозволити дії наживо в Параметрах"),UIApplication.openSettingsURLString)
            }
        } header: { Text(t("Lock Screen","Екран блокування")) }
    }
}
