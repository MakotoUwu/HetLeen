import SwiftData
import SwiftUI
import XCTest
@testable import HetLeen

@MainActor final class RideScreenTests: XCTestCase {
    @Observable final class Scene {
        var phase = ScenePhase.active
    }

    private struct Host: View {
        let scene: Scene
        var body: some View {
            Home().environment(\.scenePhase,scene.phase)
        }
    }

    // Exercise the real foreground view and UIKit flag without changing the
    // phone's Auto-Lock settings, using GPS or waiting for the display to sleep.
    func testScreenFollowsRecordingAndForeground() async throws {
        let application = UIApplication.shared
        let original = application.isIdleTimerDisabled
        let savedPower = UserDefaults.standard.object(forKey:"rideSaver")
        let windowScene = try XCTUnwrap(application.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let scene = Scene()
        let suite = "RideScreenTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let ride = Ride(testFile:file)
        let store = try ModelContainer(for:SavedRide.self,configurations:ModelConfiguration(isStoredInMemoryOnly:true))
        let window = UIWindow(windowScene:windowScene)
        defer {
            window.isHidden = true
            window.rootViewController = nil
            application.isIdleTimerDisabled = original
            UserDefaults.standard.set(savedPower,forKey:"rideSaver")
            defaults.removePersistentDomain(forName:suite)
            try? FileManager.default.removeItem(at:file)
        }
        window.rootViewController = UIHostingController(rootView:Host(scene:scene)
            .environment(ride).modelContainer(store).defaultAppStorage(defaults))
        window.isHidden = false
        func check(_ awake:Bool,_ reason:String,line:UInt = #line) async throws {
            // Let SwiftUI process the transition, including negative cases.
            try await Task.sleep(for:.milliseconds(100))
            for _ in 0..<30 where application.isIdleTimerDisabled != awake {
                try await Task.sleep(for:.milliseconds(50))
            }
            XCTAssertEqual(application.isIdleTimerDisabled,awake,reason,line:line)
        }

        try await check(false,"Browsing")
        ride.start()
        try await check(true,"A new installation defaults to awake")
        ride.autoStopped = true
        ride.navigator.saver = true
        ride.applyPower()
        try await check(true,"Stationary and saving power")
        ride.pause()
        try await check(false,"Manual pause")
        ride.resume()
        try await check(true,"Resume")
        scene.phase = .inactive
        try await check(false,"Interrupted")
        scene.phase = .background
        ride.applyPower()
        try await check(false,"Background GPS updates")
        scene.phase = .active
        try await check(true,"Back to the ride")
        defaults.set(false,forKey:"awake")
        try await check(false,"Opt out during the ride")
        ride.pause()
        ride.resume()
        try await check(false,"Remember the opt-out")
        defaults.set(true,forKey:"awake")
        try await check(true,"Opt back in")
        ride.parkAndExplore()
        try await check(false,"Walking")
        ride.resumeCycling()
        try await check(true,"Back on the bike")
        ride.finish(context:store.mainContext,save:false)
        try await check(false,"Finish")
        ride.preview()
        try await check(false,"Preview")
        ride.finish(context:store.mainContext,save:false)
    }
}
