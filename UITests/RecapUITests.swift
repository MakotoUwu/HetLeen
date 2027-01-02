import XCTest

@MainActor final class RecapUITests: XCTestCase {
    func testSaveOpensRecapAndReopensFromHistory() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips","-ReviewSections","recapTest"]
        app.launch()
        func tap(_ id:String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout:10),id)
            button.tap()
        }
        tap("end")
        tap("Save to rides")
        tap("recapPlay")
        XCTAssertTrue(app.staticTexts["Total time"].waitForExistence(timeout:5))
        app.swipeUp()
        XCTAssertTrue(app.buttons["recapAddPhoto-0"].waitForExistence(timeout:6))
        tap("recapMoment-0")
        tap("recapDone")
        tap("rideMemory")
        XCTAssertTrue(app.buttons["recapPlay"].waitForExistence(timeout:10))
        tap("recapDone")
    }
}
