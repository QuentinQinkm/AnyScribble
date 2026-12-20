import XCTest

final class PracticeTests: XCTestCase {
    @MainActor func testPractice() throws {
        let app = XCUIApplication()
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["Focus"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Pair Mac"].exists)
        XCTAssertFalse(app.buttons["Undo"].isEnabled)
        func at(_ x: Double,_ y: Double) -> XCUICoordinate {
            app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
        }
        app.buttons["Arrow"].tap()
        at(0.53,0.45).press(forDuration: 0.15, thenDragTo: at(0.69,0.33))
        XCTAssertTrue(app.buttons["Undo"].isEnabled)
        app.buttons["Highlight"].tap()
        at(0.345,0.382).press(forDuration: 0.15, thenDragTo: at(0.409,0.382))
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "PracticeInk"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["Focus"].tap()
        XCTAssertFalse(app.staticTexts["100%"].exists)
        app.buttons["Fit"].tap()
        XCTAssertTrue(app.staticTexts["100%"].exists)
        app.buttons["Undo"].tap()
        XCTAssertTrue(app.buttons["Clear"].isEnabled)
        app.buttons["Clear"].tap()
        XCTAssertTrue(app.buttons["Undo"].isEnabled) // Clear is reversible.
        app.buttons["Pair Mac"].tap()
        XCTAssertTrue(app.buttons["Connect"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Connect"].isEnabled)
        app.buttons["Cancel"].tap()
    }
}

extension PracticeTests {
    @MainActor func testRecordCanvas() throws {
        #if targetEnvironment(simulator)
        let app = XCUIApplication()
        app.launchArguments = ["--test-tone"]
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        let record = app.buttons["Record"]
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        record.tap()
        let stop = app.buttons["Stop"]
        guard stop.waitForExistence(timeout: 6) else {
            XCTFail(app.debugDescription)
            return
        }
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.44, dy: 0.51))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.67, dy: 0.32))
        start.press(forDuration: 0.12, thenDragTo: end)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Recording"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["Focus"].tap()
        app.buttons["Undo"].tap()
        stop.tap()
        XCTAssertTrue(app.buttons["Share latest take"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(record.exists)
        #else
        throw XCTSkip("Uses simulator-only generated audio.")
        #endif
    }
}

extension PracticeTests {
    @MainActor func testRecordBeforeFirstFrame() throws {
        #if targetEnvironment(simulator)
        let app = XCUIApplication()
        app.launchArguments = ["--test-tone", "--paired-test"]
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.staticTexts["Paired · Practice"].waitForExistence(timeout: 6))
        let record = app.buttons["Record"]
        XCTAssertTrue(record.isEnabled)
        record.tap()
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 5))
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Paired recording"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["Send Test Frame"].tap()
        XCTAssertTrue(app.buttons["Live"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Stop"].isEnabled)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.55))
            .press(forDuration: 0.18, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.61, dy: 0.46)))
        app.pinch(withScale: 2.2, velocity: 2)
        let zoomed = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        zoomed.name = "Zoomed mirror ink"
        zoomed.lifetime = .keepAlways
        add(zoomed)
        XCTAssertTrue(app.buttons["Undo"].isEnabled)
        app.buttons["Fit"].tap()
        app.buttons["Stop"].tap()
        XCTAssertTrue(app.buttons["Share latest take"].waitForExistence(timeout: 6))
        XCTAssertTrue(record.isEnabled)
        record.tap()
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 6))
        app.buttons["Stop"].tap()
        XCTAssertTrue(app.buttons["Share latest take"].waitForExistence(timeout: 6))
        #else
        throw XCTSkip("Requires simulated source and audio.")
        #endif
    }
}

extension PracticeTests {
    #if targetEnvironment(simulator)
    @MainActor func testMirrorGestures() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--test-tone", "--paired-test", "--finger-navigation"]
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["Send Test Frame"].waitForExistence(timeout: 6))
        app.buttons["Send Test Frame"].tap()
        let live = app.buttons["Live"]
        XCTAssertTrue(live.waitForExistence(timeout: 3))
        for name in ["Live", "Pointer", "Lecture", "Pen", "Eraser", "Arrow", "Highlight", "Clear", "Undo", "Record", "Fit", "Focus"] {
            let frame = app.buttons[name].frame
            XCTAssertLessThan(frame.midX, 90)
            XCTAssertGreaterThanOrEqual(frame.height, 44)
        }
        app.buttons["Record"].tap()
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 6))
        let canvas = app
        let desktop = try XCTUnwrap(app.images.allElementsBoundByIndex.first { $0.frame.width > 400 })
        let initial = desktop.frame
        canvas.pinch(withScale: 2.4, velocity: 2)
        let enlarged = desktop.frame
        XCTAssertGreaterThan(enlarged.width, initial.width * 1.5)
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: -250, dy: 80)))
        XCTAssertLessThan(desktop.frame.minX, enlarged.minX - 150)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Mirror pan"
        shot.lifetime = .keepAlways
        add(shot)
        canvas.pinch(withScale: 0.4, velocity: -2)
        XCTAssertLessThan(desktop.frame.width, enlarged.width * 0.8)
        XCTAssertFalse(app.buttons["Undo"].isEnabled)
        app.buttons["Fit"].tap()
        XCTAssertEqual(desktop.frame.width, initial.width, accuracy: 1)
        app.buttons["Stop"].tap()
        XCTAssertTrue(app.buttons["Share latest take"].waitForExistence(timeout: 6))
    }
    #endif
}

extension PracticeTests {
    @MainActor func testLectureSwitchAndErase() throws {
        #if targetEnvironment(simulator)
        let app = XCUIApplication()
        app.launchArguments = ["--test-tone"]
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["Record"].waitForExistence(timeout: 5))
        app.buttons["Record"].tap()
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 5))
        func drag() {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.52,dy: 0.55)).press(forDuration: 0.12,
                thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.68, dy: 0.38)))
        }
        app.buttons["Arrow"].tap()
        drag()
        XCTAssertTrue(app.buttons["Clear"].isEnabled)
        for label in ["Lecture", "Pointer"] {
            app.buttons[label].tap()
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = label
            shot.lifetime = .keepAlways
            add(shot)
        }
        XCTAssertFalse(app.buttons["Clear"].exists)
        drag()
        app.buttons["Lecture"].tap()
        XCTAssertTrue(app.buttons["Clear"].isEnabled)
        app.buttons["Eraser"].tap()
        drag()
        XCTAssertFalse(app.buttons["Clear"].isEnabled)
        app.buttons["Undo"].tap()
        XCTAssertTrue(app.buttons["Clear"].isEnabled)
        app.buttons["Clear"].tap()
        XCTAssertFalse(app.buttons["Clear"].isEnabled)
        app.buttons["Undo"].tap()
        XCTAssertTrue(app.buttons["Clear"].isEnabled)
        app.buttons["Stop"].tap()
        XCTAssertTrue(app.buttons["Share latest take"].waitForExistence(timeout: 5))
        #else
        throw XCTSkip("Requires test audio.")
        #endif
    }
}

extension PracticeTests {
    #if targetEnvironment(simulator)
    @MainActor func testRetrySavedDesktopTake() {
        let app = XCUIApplication()
        app.launchArguments = ["--agent-test", "--retry-test"]
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        let retry = app.buttons["Retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Saved on Mac. Couldn’t prepare the recording."].exists)
        XCTAssertTrue(app.buttons["Keep local only"].isEnabled)
        XCTAssertFalse(app.buttons["Record"].isEnabled)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Retry saved recording"
        shot.lifetime = .keepAlways
        add(shot)
        retry.tap()
        XCTAssertTrue(app.staticTexts["Simulated retry accepted"].waitForExistence(timeout: 4))
        XCTAssertFalse(retry.exists)
        XCTAssertTrue(app.buttons["Record"].isEnabled)
    }

    @MainActor func testSessionPicker() {
        let app = XCUIApplication()
        app.launchArguments = ["--test-tone", "--agent-test"]
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        let selector = app.buttons["Chat destination"]
        XCTAssertTrue(selector.waitForExistence(timeout: 6))
        XCTAssertEqual(selector.value as? String, "Camera gestures")
        selector.tap()
        let next = app.buttons["Mirror performance"]
        XCTAssertTrue(next.waitForExistence(timeout: 4), app.debugDescription)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Recent chats"
        shot.lifetime = .keepAlways
        add(shot)
        next.tap()
        XCTAssertEqual(selector.value as? String, "Mirror performance")
        app.buttons["Record"].tap()
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 5))
        XCTAssertFalse(selector.isEnabled)
        app.buttons["Stop"].tap()
        XCTAssertTrue(app.buttons["Keep local only"].waitForExistence(timeout: 6))
        XCTAssertFalse(selector.isEnabled)
        app.buttons["Keep local only"].tap()
        selector.tap()
        app.buttons["Save only"].tap()
        XCTAssertEqual(selector.value as? String, "Save only")
        app.buttons["Record"].tap()
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Send All"].exists)
        app.buttons["Stop"].tap()
    }

    @MainActor func testSendAll() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--test-tone", "--agent-test"]
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["Record"].waitForExistence(timeout: 6))
        app.buttons["Record"].tap()
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 6))
        let send = app.buttons["Send All"]
        XCTAssertTrue(send.waitForExistence(timeout: 4))
        XCTAssertLessThan(send.frame.midX, 90)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.43, dy: 0.45))
            .press(forDuration: 0.2, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.55)))
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Recording with Send All"
        shot.lifetime = .keepAlways
        add(shot)
        send.tap()
        XCTAssertTrue(app.staticTexts["Simulated audio and frame sent"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(send.exists)
        XCTAssertTrue(app.buttons["Record"].isEnabled)
        app.buttons["Record"].tap()
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 6))
        app.buttons["Stop"].tap()
        XCTAssertTrue(app.buttons["Keep local only"].waitForExistence(timeout: 7))
        XCTAssertTrue(send.isEnabled)
        XCTAssertFalse(app.buttons["Record"].isEnabled)
        app.buttons["Keep local only"].tap()
        XCTAssertTrue(app.buttons["Record"].isEnabled)
        XCTAssertFalse(send.exists)
    }
    #endif
}

extension PracticeTests {
    @MainActor func testStrokeSize() throws {
        let app = XCUIApplication()
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        let size = app.buttons["Stroke size"]
        XCTAssertTrue(size.waitForExistence(timeout: 6))
        XCTAssertLessThan(size.frame.midX, 90)
        app.buttons["Focus"].tap()
        size.tap()
        XCTAssertTrue(app.buttons["1 pt"].waitForExistence(timeout: 3))
        let popover = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        popover.name = "Stroke sizes"
        popover.lifetime = .keepAlways
        add(popover)
        for (index, width) in [1, 2, 3, 5].enumerated() {
            if index > 0 { size.tap() }
            app.buttons["\(width) pt"].tap()
            XCTAssertEqual(size.value as? String, "\(width) pt")
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.4 + Double(index) * 0.05))
            start.press(forDuration: 0.10, thenDragTo: start.withOffset(CGVector(dx: 200, dy: 0)))
        }
        let ink = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        ink.name = "Zoomed widths"
        ink.lifetime = .keepAlways
        add(ink)
        app.terminate()
        app.launch()
        XCTAssertTrue(size.waitForExistence(timeout: 6))
        XCTAssertEqual(size.value as? String, "5 pt")
        size.tap()
        app.buttons["2 pt"].tap()
    }
}
