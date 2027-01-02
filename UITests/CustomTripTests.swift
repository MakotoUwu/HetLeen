import XCTest

@MainActor final class CustomTripTests: XCTestCase {
    private let app = XCUIApplication()

    private func press(_ id: String) {
        let button = app.buttons[id].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout:8), id)
        button.tap()
    }

    private func capture(_ name: String) {
        let image = XCTAttachment(screenshot:app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testPersonalLoopAndSharing() {
        // The test process uses a temporary route library and draft. A failed
        // assertion therefore leaves the user's selected route untouched too.
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips"]
        app.launch()
        app.tabBars.buttons["Routes"].tap()
        XCTAssertTrue(app.buttons["tripCustomize"].waitForExistence(timeout:5))
        capture("Route library")
        press("tripCustomize")
        XCTAssertTrue(app.textFields["tripTitle"].waitForExistence(timeout:8))
        capture("Personal copy")
        press("tripEditorSave")
        XCTAssertTrue(app.buttons["preview"].waitForExistence(timeout:8))
        app.tabBars.buttons["Plan"].tap()
        XCTAssertTrue(app.buttons["tripPlanEdit"].waitForExistence(timeout:5))
        capture("Personal day plan")
        let timing = app.segmentedControls["tripTimingDisplay"]
        XCTAssertTrue(app.staticTexts["START ANYTIME"].waitForExistence(timeout:5))
        timing.buttons["Clock preview"].tap()
        XCTAssertTrue(app.staticTexts["CLOCK PREVIEW"].waitForExistence(timeout:5))
        timing.buttons["From start"].tap()
        XCTAssertTrue(app.staticTexts["START ANYTIME"].waitForExistence(timeout:5))

        press("tripPlanEdit")
        let name = app.textFields["tripTitle"]
        XCTAssertTrue(name.waitForExistence(timeout:5))
        // The field is exposed during sheet presentation, before the keyboard
        // is ready. On a cold simulator the first tap can land mid-transition.
        XCTAssertTrue(name.wait(for:\.isHittable,toEqual:true,timeout:6))
        name.coordinate(withNormalizedOffset:CGVector(dx:0.88,dy:0.5)).tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout:3) {
            name.coordinate(withNormalizedOffset:CGVector(dx:0.88,dy:0.5)).tap()
        }
        name.typeText(" Weekend")
        press("tripEditorSave")
        XCTAssertTrue(app.buttons["preview"].waitForExistence(timeout:8))
        app.tabBars.buttons["Plan"].tap()
        let edited = app.staticTexts.containing(NSPredicate(format:"label CONTAINS 'Weekend'")).firstMatch
        XCTAssertTrue(edited.waitForExistence(timeout:6))
        press("tripShare")
        XCTAssertTrue(app.buttons["tripShareFile"].waitForExistence(timeout:5))
        capture("Share options")
        press("tripShareDone")

        press("tripPlanStop-0")
        XCTAssertTrue(app.navigationBars["Stop 1"].waitForExistence(timeout:5))
        capture("Custom stop")
        press("closeSheet")
        app.tabBars.buttons["Highlights"].tap()
        press("tripHighlight-12")
        XCTAssertTrue(app.buttons["tripStopWalk"].waitForExistence(timeout:5))
        capture("Walk at Het Leen")
        press("closeSheet")
        app.tabBars.buttons["Map"].tap()
        press("trips")
        XCTAssertTrue(app.buttons["tripLibrary-0"].waitForExistence(timeout:6))
        press("tripBuiltIn")
        XCTAssertTrue(app.buttons["preview"].waitForExistence(timeout:6))
        app.tabBars.buttons["Plan"].tap()
        XCTAssertTrue(app.buttons["editTiming"].waitForExistence(timeout:5))
    }

    func testRoutesTabWalkAndDuplicate() {
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips"]
        app.launch()
        let routes = app.tabBars.buttons["Routes"]
        XCTAssertTrue(routes.waitForExistence(timeout:12))
        routes.tap()
        press("tripCustomize")
        press("tripAddWalk")
        let free = app.buttons["Free walk"].firstMatch
        XCTAssertTrue(free.waitForExistence(timeout:6))
        free.tap()
        XCTAssertTrue(app.textFields["tripStopTitle"].waitForExistence(timeout:6))
        capture("Free walk editor")
        press("tripStopSave")
        press("tripEditorSave")
        XCTAssertTrue(app.buttons["preview"].waitForExistence(timeout:8))
        routes.tap()
        XCTAssertTrue(app.buttons["tripLibrary-0"].waitForExistence(timeout:6))
        capture("Saved routes")
        press("routeOptions-0")
        let copy = app.buttons["Duplicate"].firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout:5))
        copy.tap()
        press("tripEditorSave")
        XCTAssertTrue(app.buttons["preview"].waitForExistence(timeout:8))
        routes.tap()
        XCTAssertTrue(app.buttons["tripLibrary-1"].waitForExistence(timeout:6))
        capture("Independent copies")
        press("tripLibrary-1")
        XCTAssertTrue(app.buttons["preview"].waitForExistence(timeout:8))
        app.tabBars.buttons["Plan"].tap()
        press("tripShare")
        XCTAssertTrue(app.buttons["shareMixed"].waitForExistence(timeout:6))
        capture("Mixed GPX export")
    }

    func testCompareCyclingMapChoices() {
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips"]
        app.launch()
        press("layers")
        let themes = ["explore","ride","night","atlas","blueprint","contrast"]
        let original = themes.first { app.buttons[$0].isSelected } ?? "explore"
        for choice in ["atlas","blueprint","contrast"] {
            press(choice)
            XCTAssertTrue(app.buttons[choice].isSelected)
            press("closeSheet")
            XCTAssertTrue(app.buttons["perspective"].waitForExistence(timeout:6))
            press("layers")
            XCTAssertTrue(app.buttons[choice].waitForExistence(timeout:6))
            XCTAssertTrue(app.buttons[choice].isSelected)
        }
        press(original)
        press("closeSheet")
    }

    func testAtlasKeyDistinguishesRoutesAndPaths() {
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips","-theme","atlas"]
        app.launch()
        press("layers")
        XCTAssertTrue(app.buttons["atlas"].waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["atlas"].isSelected)
        let key = app.buttons["mapKey"].firstMatch
        if !key.isHittable { app.swipeUp() }
        press("mapKey")
        XCTAssertTrue(app.navigationBars["Map key"].waitForExistence(timeout:8))
        for label in ["National or international route","Regional cycle route","Local cycle route","Cycleway"] {
            XCTAssertTrue(app.staticTexts[label].waitForExistence(timeout:4),label)
        }
        capture("Atlas map key")
    }

    func testCycleHighwaysToggle() {
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips"]
        app.launch()
        press("layers")
        let matches = app.switches.matching(identifier:"highways")
        let control = matches.firstMatch
        XCTAssertTrue(control.waitForExistence(timeout:8))
        func toggle(to target:String) {
            // SwiftUI can expose both the row and its nested UISwitch.
            let switches = matches.allElementsBoundByIndex
            let toggle = switches.min { $0.frame.width < $1.frame.width } ?? control
            let point = toggle.coordinate(withNormalizedOffset:CGVector(dx:1,dy:0.5))
                .withOffset(CGVector(dx:toggle.frame.width > 110 ? -44 : -25,dy:0))
            point.tap()
            let predicate = NSPredicate(format:"value == %@",target)
            let changed = XCTNSPredicateExpectation(predicate:predicate,object:control)
            XCTAssertEqual(XCTWaiter.wait(for:[changed],timeout:4),.completed)
        }
        let initial = control.value as? String ?? "1"
        toggle(to:initial == "1" ? "0" : "1")
        toggle(to:initial)
        capture("Cycle highways")
        press("closeSheet")
        press("perspective")
        XCTAssertTrue(app.buttons["perspective"].label.contains("2D"))
        press("perspective")
        XCTAssertTrue(app.buttons["perspective"].label.contains("3D"))
    }
}
