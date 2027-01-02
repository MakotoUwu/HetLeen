import XCTest

@MainActor final class GuideUITests: XCTestCase {
    private let app = XCUIApplication()
    private func press(_ id: String) {
        let b = app.buttons[id].firstMatch
        if !b.exists { XCTAssertTrue(b.waitForExistence(timeout:8), id) }
        if id == "preview" {
            // The panel slides up across the tab bar after opening a route.
            // A coordinate tap too early can open Highlights instead.
            let tabBar = app.tabBars.firstMatch
            let ready = XCTNSPredicateExpectation(predicate:NSPredicate { _,_ in
                MainActor.assumeIsolated { b.isHittable && (!tabBar.exists || b.frame.maxY < tabBar.frame.minY) }
            },object:b)
            XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:6),.completed)
        }
        b.tap()
    }
    private func capture(_ name:String) {
        let a = XCTAttachment(screenshot:app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
    override func setUpWithError() throws { continueAfterFailure = false }
    func testLandmarksFromHighlightsAndMap() {
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips","-suggestRide","YES"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Highlights"].waitForExistence(timeout:15))
        app.tabBars.buttons["Highlights"].tap()
        press("alongLoop")
        press("sightRow-33243")
        press("showSight")
        let marker = app.buttons["sight-33243"].firstMatch
        XCTAssertTrue(marker.waitForExistence(timeout:12))
        marker.tap()
        XCTAssertTrue(app.staticTexts["Daasdonk 1 · Waarschoot"].waitForExistence(timeout:6))
        press("closeSheet")
        press("layers")
        func toggleSights(to target:String) {
            let matches = app.switches.matching(identifier:"heritagePins")
            let control = matches.firstMatch
            XCTAssertTrue(control.waitForExistence(timeout:6))
            if !control.isHittable { app.swipeUp() }
            let toggle = matches.allElementsBoundByIndex.min { $0.frame.width < $1.frame.width } ?? control
            toggle.coordinate(withNormalizedOffset:CGVector(dx:1,dy:0.5))
                .withOffset(CGVector(dx:toggle.frame.width > 110 ? -44 : -25,dy:0)).tap()
            let changed = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",target),object:control)
            XCTAssertEqual(XCTWaiter.wait(for:[changed],timeout:5),.completed)
            press("closeSheet")
        }
        toggleSights(to:"0")
        XCTAssertTrue(marker.waitForNonExistence(timeout:6))
        press("layers")
        toggleSights(to:"1")
        XCTAssertTrue(marker.waitForExistence(timeout:6))
        XCTAssertTrue(app.buttons["startRide"].exists)
    }
    func testRotateExploreAndResetNorth() {
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips","-suggestRide","YES","-locked","NO"]
        app.launch()
        let dial = app.buttons["resetNorth"].firstMatch
        XCTAssertTrue(dial.waitForExistence(timeout:12))
        XCTAssertEqual(dial.value as? String,"0°")
        app.rotate(.pi/3,withVelocity:2)
        let turned = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value != %@", "0°"),object:dial)
        XCTAssertEqual(XCTWaiter.wait(for:[turned],timeout:6),.completed)
        press("resetNorth")
        let north = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@", "0°"),object:dial)
        XCTAssertEqual(XCTWaiter.wait(for:[north],timeout:6),.completed)
        press("openSuggestion")
        press("preview")
        XCTAssertTrue(app.buttons["pause"].waitForExistence(timeout:6))
        XCTAssertFalse(dial.exists)
        app.rotate(-.pi/3,withVelocity:-2)
        XCTAssertTrue(dial.waitForExistence(timeout:6))
        XCTAssertTrue(app.buttons["pause"].exists)
        press("locate")
        XCTAssertTrue(dial.waitForNonExistence(timeout:6))
        XCTAssertTrue(app.buttons["pause"].exists)
        press("end")
    }
    func testLockedMapIgnoresTwist() {
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips","-locked","YES"]
        app.launch()
        let dial = app.buttons["resetNorth"].firstMatch
        XCTAssertTrue(app.buttons["unlockMap"].waitForExistence(timeout:12))
        app.rotate(.pi/3,withVelocity:2)
        XCTAssertEqual(dial.value as? String,"0°")
    }
    func testBrowseAndInspect() {
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips","-suggestRide","YES"]
        app.launch()
        XCTAssertTrue(app.buttons["openSuggestion"].waitForExistence(timeout:12))
        func checkMapOnly() {
            for name in ["pin0","rental","startRide","preview","walkMode","overview","guidance"] {
                XCTAssertFalse(app.buttons[name].exists,name)
            }
            for name in ["zoomIn","layers","locate","perspective"] {
                XCTAssertTrue(app.buttons[name].isHittable,name)
            }
        }
        checkMapOnly()
        capture("Explore")
        press("zoomIn")
        press("openSuggestion")
        XCTAssertTrue(app.buttons["pin0"].waitForExistence(timeout:5))
        XCTAssertTrue(app.buttons["pin12"].waitForExistence(timeout:5))
        XCTAssertFalse(app.buttons["pin0"].frame.intersects(app.buttons["pin12"].frame))
        XCTAssertTrue(app.buttons["startRide"].exists)
        XCTAssertFalse(app.buttons["guidance"].exists)
        capture("Route")
        press("closeRoute")
        XCTAssertTrue(app.buttons["openSuggestion"].waitForExistence(timeout:5))
        checkMapOnly()
        capture("Back to explore")
    }

    func testParkGuideShowsSavedLoopDuringFreeWalk() {
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips","-ReviewSections","walkAhead",
                               "-hapticTurns","NO","-voiceTurns","NO"]
        app.launch()
        press("quickWalk")
        XCTAssertTrue(app.buttons["findBikes"].waitForExistence(timeout:6))
        press("settings")
        XCTAssertTrue(app.buttons["closeSheet"].waitForExistence(timeout:6))
        let park = app.buttons["Park maps"].firstMatch
        for _ in 0..<5 where !park.isHittable { app.swipeUp() }
        XCTAssertTrue(park.isHittable)
        park.tap()
        press("Show walk")
        XCTAssertTrue(app.buttons["closeSheet"].waitForNonExistence(timeout:5))
        capture("Show walk from guide")
        XCTAssertTrue(app.buttons["Pond"].waitForExistence(timeout:5))
        XCTAssertTrue(app.buttons["findBikes"].exists)
        XCTAssertTrue(app.buttons["parking"].exists)
        XCTAssertTrue(app.buttons["returnToRide"].isHittable)
    }

    func testShowSavedWalkFromMapAndRoutesWhileAlreadyWalking() {
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips","-ReviewSections","walkAhead",
                               "-hapticTurns","NO","-voiceTurns","NO"]
        app.launch()
        press("quickWalk")
        XCTAssertTrue(app.buttons["showSavedWalk"].waitForExistence(timeout:6))
        capture("Free walk shortcut")
        press("showSavedWalk")
        XCTAssertTrue(app.buttons["Pond"].waitForExistence(timeout:6))
        XCTAssertTrue(app.buttons["findBikes"].isHittable)
        press("findBikes")
        XCTAssertTrue(app.buttons["Pond"].waitForNonExistence(timeout:5))
        press("walkMode")
        XCTAssertTrue(app.buttons["Pond"].waitForExistence(timeout:5))
        press("findBikes")
        XCTAssertTrue(app.buttons["Pond"].waitForNonExistence(timeout:5))
        press("tabs")
        app.tabBars.buttons["Routes"].tap()
        XCTAssertTrue(app.buttons["routeWalk-12"].waitForExistence(timeout:5))
        XCTAssertFalse(app.buttons["tripBuiltIn"].isEnabled)
        capture("Walks on this route")
        press("routeWalk-12")
        XCTAssertTrue(app.buttons["Pond"].waitForExistence(timeout:6))
        XCTAssertTrue(app.buttons["findBikes"].exists)
        XCTAssertTrue(app.buttons["parking"].exists)
        XCTAssertTrue(app.buttons["returnToRide"].isHittable)
        capture("Walking path from Routes")
    }

    func testShowOnMapFramesWalkingPathOnCustomRoute() {
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips"]
        app.launch()
        let routes = app.tabBars.buttons["Routes"]
        XCTAssertTrue(routes.waitForExistence(timeout:12))
        routes.tap()
        press("tripCustomize")
        press("tripEditorSave")
        XCTAssertTrue(app.buttons["preview"].waitForExistence(timeout:8))
        app.tabBars.buttons["Highlights"].tap()
        press("tripHighlight-12")
        press("tripStopMap")
        XCTAssertTrue(app.buttons["walkPin"].waitForExistence(timeout:6))
        XCTAssertTrue(app.buttons["guide"].isHittable)
        XCTAssertFalse(app.buttons["startRide"].exists)
        capture("Saved custom path")
        press("guide")
        press("tripStopWalk")
        XCTAssertTrue(app.buttons["walkPin"].waitForExistence(timeout:6))
        press("rideMode")
        XCTAssertTrue(app.buttons["startRide"].waitForExistence(timeout:6))
    }

    func testSavedWalkOnCyclingMap() {
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips","-ReviewSections","walkAhead",
                               "-discover","NO","-trails","NO","-hapticTurns","NO","-voiceTurns","NO"]
        app.launch()
        let card = app.buttons["walkAhead"]
        XCTAssertTrue(card.waitForExistence(timeout:15))
        XCTAssertTrue(card.label.contains("200 m"))
        XCTAssertTrue(card.label.contains("Kabouterpad"))
        XCTAssertFalse(app.buttons["startSavedWalk"].exists)
        XCTAssertTrue(app.buttons["guidance"].isHittable)
        capture("Walk ahead")
        card.tap()
        XCTAssertTrue(app.buttons["pin12"].waitForExistence(timeout:5))
        XCTAssertTrue(app.buttons["pin12"].label.contains("Kabouterpad"))
        XCTAssertTrue(app.buttons["pause"].isHittable)
        XCTAssertTrue(app.buttons["locate"].isHittable)
        XCTAssertTrue(app.buttons["quickWalk"].waitForNonExistence(timeout:4))
        XCTAssertFalse(app.buttons["parking"].exists)
        capture("Walk on cycling map")
        card.tap()
        XCTAssertTrue(app.buttons["quickWalk"].waitForExistence(timeout:4))
        press("dismissWalk")
        XCTAssertTrue(card.waitForNonExistence(timeout:4))
        press("undoRideAction")
        XCTAssertTrue(card.waitForExistence(timeout:4))
    }

    func testPerspectiveAndGuidanceStayAligned() {
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips","-ReviewSections","nearFinish",
                               "-hapticTurns","NO","-voiceTurns","NO"]
        app.launch()
        let nav = app.buttons["guidance"], tilt = app.buttons["perspective"]
        XCTAssertTrue(nav.waitForExistence(timeout:10))
        XCTAssertTrue(tilt.waitForExistence(timeout:5))
        let initial = tilt.label
        for _ in 0..<2 {
            XCTAssertTrue(tilt.isHittable)
            XCTAssertTrue(nav.isHittable)
            XCTAssertEqual(nav.frame.midY,tilt.frame.midY,accuracy:1.5)
            XCTAssertEqual(nav.frame.height,tilt.frame.height,accuracy:1.5)
            XCTAssertGreaterThanOrEqual(tilt.frame.width,44)
            capture("Guidance " + tilt.label)
            let prior = tilt.label
            press("perspective")
            XCTAssertNotEqual(tilt.label,prior)
        }
        XCTAssertEqual(tilt.label,initial)
    }

    func testFindBikeWhilePausedLeavesRecordingPaused() {
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips","-ReviewSections","walkArrival",
                               "-hapticTurns","NO","-voiceTurns","NO"]
        app.launch()
        press("startSavedWalk")
        press("pauseWalk")
        XCTAssertTrue(app.buttons["pause"].waitForExistence(timeout:6))
        XCTAssertTrue(app.buttons["pause"].label.contains("Continue walk"))
        XCTAssertFalse(app.buttons["quickWalk"].exists)
        press("checkParking")
        press("Find bikes")
        XCTAssertTrue(app.buttons["bikePin"].waitForExistence(timeout:6))
        XCTAssertTrue(app.buttons["pause"].isHittable)
        XCTAssertTrue(app.buttons["pause"].label.contains("Continue walk"))
        XCTAssertFalse(app.buttons["parking"].exists)
        capture("Bike pin while paused")
        press("bikePin")
        XCTAssertTrue(app.buttons["resumeBike"].waitForExistence(timeout:6))
        press("Find bikes")
        press("pause")
        XCTAssertTrue(app.buttons["findBikes"].waitForExistence(timeout:6))
    }

    func testStartingASavedWalkRequiresExplicitAction() {
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips","-ReviewSections","walkArrival",
                               "-hapticTurns","NO","-voiceTurns","NO"]
        app.launch()
        XCTAssertTrue(app.buttons["startSavedWalk"].waitForExistence(timeout:15))
        XCTAssertTrue(app.buttons["pause"].isHittable)
        XCTAssertFalse(app.buttons["quickWalk"].exists)
        capture("At walk stop")
        press("dismissWalk")
        XCTAssertTrue(app.buttons["startSavedWalk"].waitForNonExistence(timeout:4))
        XCTAssertFalse(app.buttons["guidance"].label.contains("Park & walk"))
        press("undoRideAction")
        press("startSavedWalk")
        XCTAssertTrue(app.buttons["parking"].waitForExistence(timeout:6))
        XCTAssertTrue(app.buttons["findBikes"].exists)
        XCTAssertTrue(app.buttons["walkAhead"].waitForNonExistence(timeout:4))
    }

    func testNearbyNamesChangeAlongRideAndLeaveGuidanceAccessible() {
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips","-ReviewSections","milestones",
                               "-hapticTurns","NO","-voiceTurns","NO","-distanceMilestones","NO"]
        app.launch()
        for name in ["Near Waarschoot","Near Eeksken"] {
            let location = app.descendants(matching:.any)
                .matching(NSPredicate(format:"identifier == %@ AND label == %@","nearbySettlement",name))
                .firstMatch
            XCTAssertTrue(location.waitForExistence(timeout:12),name)
            XCTAssertTrue(app.buttons["guidance"].isHittable)
            XCTAssertTrue(app.buttons["guidanceOptions"].isHittable)
        }
    }

    func testKeepAwakeSettingDuringRecording() {
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips","-ReviewSections","milestones",
                               "-hapticTurns","NO","-voiceTurns","NO"]
        app.launch()
        XCTAssertTrue(app.buttons["pause"].waitForExistence(timeout:15))
        func openSetting() -> XCUIElement {
            press("settings")
            XCTAssertTrue(app.buttons["closeSheet"].waitForExistence(timeout:6))
            let row = app.switches["keepScreenAwake"].firstMatch
            for _ in 0..<3 where !row.isHittable { app.swipeUp() }
            XCTAssertTrue(row.isHittable)
            return row
        }
        func toggle(_ row:XCUIElement,to value:String) {
            row.coordinate(withNormalizedOffset:CGVector(dx:1,dy:0.5))
                .withOffset(CGVector(dx:row.frame.width > 110 ? -44 : -25,dy:0)).tap()
            let updated = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",value),object:row)
            wait(for:[updated],timeout:5)
        }
        let row = openSetting()
        let initial = row.value as? String ?? ""
        XCTAssertTrue(["0","1"].contains(initial))
        let changed = initial == "1" ? "0" : "1"
        toggle(row,to:changed)
        press("closeSheet")
        XCTAssertTrue(app.buttons["pause"].isHittable)
        let reopened = openSetting()
        XCTAssertEqual(reopened.value as? String,changed)
        toggle(reopened,to:initial)
        press("closeSheet")
        XCTAssertTrue(app.buttons["pause"].isHittable)
    }

    func testMapOnlyPreference() {
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips"]
        app.launch()
        XCTAssertTrue(app.buttons["settings"].waitForExistence(timeout:12))
        let suggestion = app.buttons["openSuggestion"]
        func toggleSetting() {
            press("settings")
            let row = app.switches["suggestRide"].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout:5))
            row.coordinate(withNormalizedOffset:CGVector(dx:1,dy:0.5))
                .withOffset(CGVector(dx:row.frame.width > 110 ? -44 : -25,dy:0)).tap()
            press("closeSheet")
        }
        let originallyEnabled = suggestion.exists
        if !originallyEnabled { toggleSetting() }
        press("hideSuggestion")
        XCTAssertTrue(suggestion.waitForNonExistence(timeout:5))
        capture("Just the map")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["layers"].waitForExistence(timeout:12))
        XCTAssertFalse(suggestion.exists)
        XCTAssertFalse(app.buttons["startRide"].exists)
        if originallyEnabled {
            toggleSetting()
            XCTAssertTrue(suggestion.waitForExistence(timeout:5))
        }
        app.tabBars.buttons["Routes"].tap()
        press("tripBuiltIn")
        XCTAssertTrue(app.buttons["preview"].waitForExistence(timeout:6))
    }

    func testRideWalkRoundTripAndPreview() {
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips","-suggestRide","YES"]
        app.launch()
        press("openSuggestion")
        for _ in 0..<2 {
            press("walkMode")
            XCTAssertTrue(app.buttons["guide"].waitForExistence(timeout:5))
            XCTAssertFalse(app.buttons["startRide"].exists)
            XCTAssertFalse(app.buttons["pin0"].exists)
            press("rideMode")
            XCTAssertTrue(app.buttons["preview"].waitForExistence(timeout:5))
            XCTAssertFalse(app.buttons["guide"].exists)
        }
        press("preview")
        press("pause")
        let progress = app.sliders.firstMatch.value as? String
        XCTAssertNotNil(progress)
        press("quickWalk")
        press("returnToRide")
        XCTAssertTrue(app.buttons["pause"].waitForExistence(timeout:5))
        XCTAssertTrue(app.buttons["pause"].label.contains("Resume"))
        XCTAssertEqual(progress,app.sliders.firstMatch.value as? String)
        press("end")
        press("closeRoute")
        XCTAssertTrue(app.buttons["openSuggestion"].waitForExistence(timeout:5))
    }

    func testNearbyInWalkPreviewKeepsRide() {
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips","-suggestRide","YES"]
        app.launch()
        press("openSuggestion")
        press("preview")
        press("pause")
        let progress = app.sliders.firstMatch.value as? String
        XCTAssertNotNil(progress)
        press("quickWalk")
        press("nearby")
        XCTAssertTrue(app.navigationBars["Explore nearby"].waitForExistence(timeout:10))
        XCTAssertTrue(app.buttons["nearbyPlace-0"].waitForExistence(timeout:15))
        capture("Nearby walking estimates")
        press("nearbyPlace-0")
        XCTAssertTrue(app.buttons["closePlace"].waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["nearbyPin"].waitForExistence(timeout:8))
        capture("Selected place on the map")
        press("closePlace")
        XCTAssertTrue(app.buttons["nearbyPin"].waitForNonExistence(timeout:5))
        press("returnToRide")
        XCTAssertTrue(app.buttons["pause"].waitForExistence(timeout:8))
        XCTAssertEqual(progress,app.sliders.firstMatch.value as? String)
        XCTAssertTrue(app.buttons["pause"].label.contains("Resume"))
        press("end")
    }

    func testMapAndPlan() {
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips","-suggestRide","YES"]
        app.launch()
        press("openSuggestion")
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
        app.launchArguments = ["-AppleLanguages","(en)","-isolatedTrips","-suggestRide","YES"]
        app.launch()
        press("openSuggestion")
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
        app.launchArguments = ["-AppleLanguages", "(uk)","-AppleLocale","uk_UA","-isolatedTrips","-suggestRide","YES"]
        app.launch()
        XCTAssertTrue(app.buttons["openSuggestion"].waitForExistence(timeout:10))
        XCTAssertTrue(app.buttons["openSuggestion"].label.contains("Пропонуємо"))
        capture("Ukrainian browse")
        press("openSuggestion")
        XCTAssertTrue(app.buttons["preview"].waitForExistence(timeout:10))
        XCTAssertTrue(app.buttons["preview"].label.contains("Перегляд"))
        capture("Ukrainian")
    }
}
