import XCTest

@MainActor final class RecapUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws { continueAfterFailure = false }

    private func tap(_ id:String) {
        let button = app.buttons[id].firstMatch
        if !button.exists { XCTAssertTrue(button.waitForExistence(timeout:10),id) }
        if !button.isHittable { XCTAssertTrue(button.wait(for:\.isHittable,toEqual:true,timeout:5),id) }
        button.tap()
    }

    private func capture(_ name:String) {
        let attachment = XCTAttachment(screenshot:app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func openRecap() {
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips","-ReviewSections","recapTest"]
        app.launch()
        tap("end")
        tap("Save to rides")
        XCTAssertTrue(app.buttons["recapPlay"].waitForExistence(timeout:10))
    }

    func testShareRideCardOpensImageActions() {
        openRecap()
        tap("memoryShare")
        XCTAssertTrue(app.buttons["shareRideImage"].waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["copyRideImage"].isHittable)
        capture("Ride preview")
        let sheet = app.otherElements["ShareSheet.RemoteContainerView"].firstMatch
        let copy = sheet.descendants(matching:.cell).matching(NSPredicate(format:"label == 'Copy' OR label == 'Save Image'")).firstMatch
        tap("shareRideImage")
        XCTAssertTrue(copy.waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["Close"].wait(for:\.isHittable,toEqual:true,timeout:4))
        capture("Image options")
        tap("Close")
        XCTAssertTrue(sheet.waitForNonExistence(timeout:6))
        tap("shareRideImage")
        XCTAssertTrue(copy.waitForExistence(timeout:8))
    }

    func testShareRideMotion() {
        openRecap()
        tap("memoryShare")
        let format = app.segmentedControls["cardFormat"]
        XCTAssertTrue(format.waitForExistence(timeout:6))
        format.buttons["Motion"].tap()
        let button = app.buttons["shareRideVideo"]
        XCTAssertTrue(button.waitForExistence(timeout:6))
        XCTAssertTrue(button.wait(for:\.isEnabled,toEqual:true,timeout:30))
        XCTAssertTrue(app.buttons["saveRideVideo"].isHittable)
        capture("Video preview")
        tap("shareRideVideo")
        XCTAssertTrue(app.otherElements["ShareSheet.RemoteContainerView"].waitForExistence(timeout:7))
        capture("Video options")
        tap("Close")
        XCTAssertTrue(format.waitForExistence(timeout:6))
        format.buttons["Still"].tap()
        XCTAssertTrue(app.buttons["shareRideImage"].waitForExistence(timeout:4))
        XCTAssertTrue(app.buttons["copyRideImage"].isHittable)
    }

    func testShareMapRideMotionAndReturnToIllustration() {
        openRecap()
        tap("memoryShare")
        let background = app.segmentedControls["cardBackground"]
        let format = app.segmentedControls["cardFormat"]
        let notice = app.staticTexts["cardMapNotice"]
        let image = app.buttons["shareRideImage"]
        XCTAssertTrue(background.waitForExistence(timeout:8))
        background.buttons["Map"].tap()
        XCTAssertTrue(notice.waitForExistence(timeout:15))
        XCTAssertTrue(image.wait(for:\.isHittable,toEqual:true,timeout:5))
        XCTAssertTrue(image.isEnabled)
        capture("Map still preview")

        format.buttons["Motion"].tap()
        let video = app.buttons["shareRideVideo"]
        XCTAssertTrue(video.waitForExistence(timeout:8))
        XCTAssertTrue(video.wait(for:\.isEnabled,toEqual:true,timeout:30))
        XCTAssertTrue(background.buttons["Map"].isSelected)
        capture("Map motion preview")
        tap("shareRideVideo")
        let sheet = app.otherElements["ShareSheet.RemoteContainerView"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["Close"].wait(for:\.isHittable,toEqual:true,timeout:6))
        capture("Map video options")
        tap("Close")
        XCTAssertTrue(sheet.waitForNonExistence(timeout:6))

        format.buttons["Still"].tap()
        XCTAssertTrue(notice.waitForExistence(timeout:8))
        background.buttons["Illustration"].tap()
        XCTAssertTrue(notice.waitForNonExistence(timeout:5))
        XCTAssertTrue(image.wait(for:\.isHittable,toEqual:true,timeout:5))
        XCTAssertTrue(image.isEnabled)
        capture("Back to illustration")
    }

    func testSaveOpensRecapAndReopensFromHistory() {
        openRecap()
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
