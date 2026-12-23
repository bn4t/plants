import XCTest

@MainActor
final class Flows: XCTestCase {
    let app = XCUIApplication()

    private func launch() {
        continueAfterFailure = false
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Garden"].waitForExistence(timeout: 12))
    }

    private func tap(_ label: String) {
        let button = app.buttons[label].firstMatch
        if !button.waitForExistence(timeout: 6) {
            print(app.debugDescription)
            XCTFail("Missing button \(label)")
            return
        }
        button.tap()
    }

    private func named(_ prefix: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    private func create(_ name: String) {
        launch()
        app.tabBars.buttons["Garden"].tap()
        tap("Add plant")
        tap("Enter details without a photo")
        let field = app.textFields["Common name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Save"].isEnabled)
        field.tap()
        field.typeText(name)
        tap("Save")
        if app.buttons["Not now"].waitForExistence(timeout: 2) { tap("Not now") }
        XCTAssertTrue(named(name + ",").waitForExistence(timeout: 6))
    }

    private func open(_ name: String) {
        let row = named(name + ",")
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        row.tap()
        XCTAssertTrue(app.buttons["Check Soil"].waitForExistence(timeout: 5))
    }

    func testCreateEditRelaunchDelete() {
        create("Fern")
        open("Fern")
        tap("Plant options")
        tap("Edit plant")
        let field = app.textFields["Common name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(" Garden")
        tap("Save")
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        app.terminate()
        launch()
        app.tabBars.buttons["Garden"].tap()
        open("Fern Garden")
        tap("Plant options")
        tap("Delete plant")
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(app.buttons["Add plant"].waitForExistence(timeout: 5))
        XCTAssertFalse(named("Fern Garden,").exists)
    }

    func testCheckSoilOutcomesAndHistory() {
        create("Basil")
        open("Basil")
        for action in ["Still damp", "Remind tomorrow", "Dry, watered"] {
            tap("Check Soil")
            tap(action)
            XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 6))
            if action != "Dry, watered" {
                tap("Undo")
                XCTAssertTrue(app.buttons["Undo"].waitForNonExistence(timeout: 4))
                XCTAssertTrue(named("Water when the potting mix").exists)
            }
        }
        for _ in 0..<4 where !named("Watered,").exists { app.swipeUp() }
        XCTAssertTrue(named("Watered,").exists)
        XCTAssertFalse(named("Soil still damp,").exists)
    }

    func testManualCareAndFeedingProtection() {
        create("Rose")
        open("Rose")
        tap("Log Care")
        tap("Fertilized")
        XCTAssertFalse(app.buttons["Save"].isEnabled)
        app.swipeUp()
        let toggle = app.switches["Potting mix was moist"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 4))
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        tap("Save")
        tap("Undo")
        XCTAssertTrue(app.buttons["Undo"].waitForNonExistence(timeout: 4))
    }

    func testSettingsAndReminderStatus() {
        launch()
        tap("Settings")
        XCTAssertTrue(named("Reminder time").waitForExistence(timeout: 6))
        for _ in 0..<4 where !app.buttons["Rebuild Reminders"].isHittable { app.swipeUp() }
        tap("Rebuild Reminders")
        XCTAssertTrue(app.alerts["Reminders Off"].waitForExistence(timeout: 6))
        tap("OK")
        tap("Done")
    }

    func testGardenSearchSortAndDiscard() {
        create("Lavender")
        tap("Add plant")
        tap("Enter details without a photo")
        tap("Cancel")
        tap("Discard Plant")
        tap("Sort plants")
        tap("Name")
        let search = app.searchFields.firstMatch
        if !search.isHittable { app.swipeDown() }
        XCTAssertTrue(search.waitForExistence(timeout: 4))
        search.tap()
        search.typeText("lavend")
        XCTAssertTrue(named("Lavender,").waitForExistence(timeout: 4))
        search.typeText("zzz")
        XCTAssertTrue(named("Lavender,").waitForNonExistence(timeout: 4))
    }
}
