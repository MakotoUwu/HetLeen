import XCTest

@MainActor final class MilestoneUITests: XCTestCase {
    func testCelebrationsLeaveControlsInPlaceAndClearOnTheirOwn() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips","-ReviewSections","milestones",
                               "-distanceMilestones","YES","-hapticTurns","NO","-voiceTurns","NO"]
        app.launch()
        let badge = app.descendants(matching:.any)["cyclingMilestone"].firstMatch
        for km in [5,10] {
            XCTAssertTrue(badge.waitForExistence(timeout:12))
            XCTAssertEqual(badge.label,"\(km) kilometres cycled")
            let image = XCTAttachment(screenshot:app.screenshot())
            image.name = "Milestone-\(km)"
            image.lifetime = .keepAlways
            add(image)
            XCTAssertTrue(app.buttons["pause"].isHittable)
            XCTAssertTrue(app.buttons["end"].isHittable)
            XCTAssertTrue(badge.waitForNonExistence(timeout:5))
        }
    }
}
