import XCTest

/// Opens every tab in Arabic and English, light and dark, with and without a PC address,
/// checks the app keeps running and that each screen shows something, and keeps a screenshot of each.
final class FlowTests: XCTestCase {

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(lang: String, look: String, host: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest", "-lang", lang, "-appearance", look, "-host", host]
        app.launch()
        return app
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func walkTabs(_ app: XCUIApplication, tag: String) {
        let tabs = app.tabBars.firstMatch
        XCTAssertTrue(tabs.waitForExistence(timeout: 10), "tab bar missing")
        XCTAssertEqual(tabs.buttons.count, 4)
        let names = ["1-stats", "2-scan", "3-reports", "4-settings"]
        for i in 0..<4 {
            tabs.buttons.element(boundBy: i).tap()
            sleep(2)                                   // let loading / empty states settle
            // a sheet (the PC address form) may open on Scan when no address is set: picture it, then close it
            if i == 1 {
                for label in ["Done", "تم"] where app.buttons[label].exists {
                    shot(app, "\(tag)-\(names[i])-sheet")
                    app.buttons[label].tap()
                    sleep(1)
                }
            }
            XCTAssertEqual(app.state, .runningForeground, "app stopped on tab \(i)")
            XCTAssertGreaterThan(app.staticTexts.count, 0, "nothing shown on tab \(i)")
            shot(app, "\(tag)-\(names[i])")
        }
    }

    func testEnglishLightNoPC() { walkTabs(launch(lang: "en", look: "light", host: ""), tag: "en-light-nopc") }
    func testEnglishDarkOffline() { walkTabs(launch(lang: "en", look: "dark", host: "127.0.0.1"), tag: "en-dark-offline") }
    func testArabicLightOffline() { walkTabs(launch(lang: "ar", look: "light", host: "127.0.0.1"), tag: "ar-light-offline") }
    func testArabicDarkNoPC() { walkTabs(launch(lang: "ar", look: "dark", host: ""), tag: "ar-dark-nopc") }

    /// Settings: the connection test reports a clear failure when the PC can't be reached.
    func testConnectionTestShowsFailure() {
        let app = launch(lang: "en", look: "light", host: "127.0.0.1")
        app.tabBars.firstMatch.buttons.element(boundBy: 3).tap()
        let button = app.buttons["Test connection"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
        let fail = app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "Can't connect")).firstMatch
        XCTAssertTrue(fail.waitForExistence(timeout: 15), "no failure message after the connection test")
        shot(app, "settings-connection-failed")
    }

    /// Settings: the new scanning options are there and can be switched.
    func testScanningOptions() {
        let app = launch(lang: "en", look: "light", host: "")
        app.tabBars.firstMatch.buttons.element(boundBy: 3).tap()
        let two = app.switches["Two photos per bin (shake the bin between them)"]
        if !two.waitForExistence(timeout: 5) { app.swipeUp() }
        XCTAssertTrue(two.waitForExistence(timeout: 5), "two photos option missing")
        XCTAssertTrue(app.switches["Spirit level (wait until the phone is flat)"].exists)
        XCTAssertTrue(app.switches["Guide the bin into the frame"].exists)
        let before = two.value as? String
        // iOS 17+ nests the real switch inside the row; tap it, else tap the row's end
        let knob = two.switches.firstMatch
        if knob.exists { knob.tap() } else { two.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
        if (two.value as? String) == before { two.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap() }
        XCTAssertNotEqual(two.value as? String, before, "the option didn't switch")
        shot(app, "settings-scanning-options")
    }
}
