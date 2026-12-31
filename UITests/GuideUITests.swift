import XCTest

@MainActor final class GuideUITests: XCTestCase {
    private let app = XCUIApplication()
    private func press(_ id: String) {
        let b = app.buttons[id].firstMatch
        if !b.exists { XCTAssertTrue(b.waitForExistence(timeout:8), id) }
        b.tap()
    }
    private func capture(_ name:String) {
        let a = XCTAttachment(screenshot:app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
    override func setUpWithError() throws { continueAfterFailure = false }
    func testMapAndPlan() {
        app.launchArguments = ["-AppleLanguages", "(en)"]
        app.launch()
        XCTAssertTrue(app.buttons["preview"].waitForExistence(timeout:15))
        capture("Map")
        press("pin7")
        XCTAssertTrue(app.buttons["visit"].waitForExistence(timeout:5))
        capture("Bridge")
        press("closeSheet")
        press("zoomIn")
        press("overview")
        press("perspective")
        press("perspective")
        press("cover")
        XCTAssertTrue(app.buttons["walkHere"].waitForExistence(timeout:5))
        capture("Stop")
        press("walkHere")
        capture("Walking")
        press("guide")
        capture("WalkGuide")
        press("closeSheet")
        press("rideMode")
        XCTAssertTrue(app.buttons["preview"].waitForExistence(timeout:4))
        app.tabBars.buttons["Plan"].tap()
        capture("Plan")
        press("editTiming")
        capture("Timing")
        press("closeSheet")
        app.tabBars.buttons["Highlights"].tap()
        XCTAssertTrue(app.buttons["high3"].waitForExistence(timeout:8))
        capture("Highlights")
        app.tabBars.buttons["Map"].tap()
        capture("BackOnMap")
        press("preview")
        XCTAssertTrue(app.buttons["pause"].waitForExistence(timeout:4))
        capture("Preview")
        press("pause")
        XCTAssertTrue(app.buttons["pause"].label.contains("Resume"))
        press("pause")
        press("end")
        XCTAssertTrue(app.buttons["preview"].waitForExistence(timeout:6))
    }
    func testRideToLunchAndPark() {
        app.launchArguments = ["-AppleLanguages", "(en)"]
        app.launch()
        press("preview")
        press("Ride stats")
        press("Walk at 57")
        press("Pond")
        XCTAssertTrue(app.navigationBars["Pond"].waitForExistence(timeout:5))
        capture("Pond")
        press("closeSheet")
        press("Arboretum")
        XCTAssertTrue(app.navigationBars["Arboretum"].waitForExistence(timeout:5))
        capture("Arboretum")
        // Confirm both resources are offered without leaving the app for the browser.
        for id in ["walkSheetLink", "parkMapLink"] {
            XCTAssertTrue(app.descendants(matching: .any)[id].firstMatch.waitForExistence(timeout: 5), id)
        }
        press("closeSheet")
        press("Lunch")
        press("showLunch")
        press("returnToRide")
        XCTAssertTrue(app.buttons["pause"].label.contains("Resume"))
        press("pause")
        press("end")
        XCTAssertTrue(app.buttons["preview"].waitForExistence(timeout:6))
    }
    func testUkrainian() {
        app.launchArguments = ["-AppleLanguages", "(uk)","-AppleLocale","uk_UA"]
        app.launch()
        XCTAssertTrue(app.buttons["preview"].waitForExistence(timeout:10))
        XCTAssertTrue(app.buttons["preview"].label.contains("Перегляд"))
        capture("Ukrainian")
    }
}
