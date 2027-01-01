import XCTest

@MainActor final class ReviewUITests: XCTestCase {
    func testMeetupBuilderAndPower() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips","-suggestRide","YES"]
        app.launch()
        func press(_ id:String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout:15),id)
            button.tap()
        }
        XCTAssertTrue(app.tabBars.buttons["Plan"].waitForExistence(timeout:20))
        app.tabBars.buttons["Plan"].tap()
        press("meetupPlan")
        press("createMeetup")
        XCTAssertTrue(app.buttons["Share invitation"].waitForExistence(timeout:10))
        press("End meetup")
        app.tabBars.buttons["Routes"].tap()
        press("tripBuild")
        XCTAssertTrue(app.navigationBars["Build a route"].waitForExistence(timeout:10))
        press("builderClose")
        app.tabBars.buttons["Map"].tap()
        press("openSuggestion")
        press("preview")
        press("guidanceOptions")
        let controls = app.switches.matching(identifier:"energySaver")
        let energy = controls.firstMatch
        XCTAssertTrue(energy.waitForExistence(timeout:10))
        func toggle(to target:String) {
            // SwiftUI sometimes exposes the whole row as well as its UISwitch.
            let toggle = controls.allElementsBoundByIndex.min { $0.frame.width < $1.frame.width } ?? energy
            let trailing = toggle.coordinate(withNormalizedOffset:CGVector(dx:1,dy:0.5))
            trailing.withOffset(CGVector(dx:toggle.frame.width > 110 ? -44 : -25,dy:0)).tap()
            let changed = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",target),object:energy)
            wait(for:[changed],timeout:8)
            let detail = app.staticTexts["Reduced map frame rate"]
            if target == "1" {
                XCTAssertTrue(detail.waitForExistence(timeout:5))
            } else {
                XCTAssertTrue(detail.waitForNonExistence(timeout:5))
            }
        }
        let original = energy.value as? String ?? "0"
        toggle(to:original == "0" ? "1" : "0")
        toggle(to:original)
        press("closeSheet")
        press("end")
    }
}
