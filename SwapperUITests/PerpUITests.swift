import XCTest

#if targetEnvironment(simulator)
@MainActor
final class PerpUITests: XCTestCase {
    private func launch(samplePrices: Bool = true) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-swapper.guideSeen.v1", "YES"]
        if samplePrices { app.launchEnvironment["SWAPPER_PERP_FIXTURE"] = UUID().uuidString }
        app.launch()
        return app
    }

    private func reach(_ item: XCUIElement, in app: XCUIApplication, line: UInt = #line) {
        XCTAssertTrue(item.waitForExistence(timeout: 6), "Missing \(item)", line: line)
        for _ in 0..<5 {
            if item.isHittable { return }
            if item.frame.midY < app.frame.midY { app.swipeDown(velocity: .slow) }
            else { app.swipeUp(velocity: .slow) }
        }
        XCTAssertTrue(item.isHittable, "Can't reach \(item)", line: line)
    }

    private func tap(_ name: String, in app: XCUIApplication, line: UInt = #line) {
        let button = app.buttons[name]
        reach(button, in: app, line: line)
        XCTAssertTrue(button.wait(for: \.isEnabled, toEqual: true, timeout: 5), line: line)
        button.tap()
    }

    private func capture(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    func testPublicContractSearchKeepsTheExactTickerOnTheTicket() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_PERPS"] == "1")
        let app = launch(samplePrices: false)
        tap("Perps", in: app)
        XCTAssertTrue(app.staticTexts["perp-mark"].waitForExistence(timeout: 12))
        tap("perp-coin", in: app)
        let search = app.searchFields.firstMatch
        if !search.waitForExistence(timeout: 2) || !search.isHittable { app.swipeDown() }
        reach(search, in: app)
        capture("Perps - public markets")
        search.tap()
        search.typeText("pepe")
        try XCTSkipUnless(app.buttons["perp-choose-kPEPE"].waitForExistence(timeout: 4), "kPEPE not listed")
        tap("perp-choose-kPEPE", in: app)
        XCTAssertTrue(app.staticTexts["perp-mark"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["perp-coin"].label.contains("kPEPE-PERP"))
        XCTAssertTrue(app.staticTexts["kPEPE order ticket"].exists)
        XCTAssertFalse(app.buttons["perp-paper-confirm"].exists)
        capture("Perps - selected contract")
    }

    func testTestnetOffersPrivyWithoutRequestingLoginOrAnOrder() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PRIVY_FORM"] == "1",
                          "Requires a configured, signed-out simulator")
        let app = launch(samplePrices: false)
        tap("Perps", in: app)
        tap("perp-mode-Testnet", in: app)
        let connect = app.buttons["perp-privy"]
        reach(connect, in: app)
        XCTAssertEqual(app.staticTexts["perp-wallet-title"].label, "Hyperliquid testnet")
        XCTAssertEqual(connect.label, "Connect with Privy")
        XCTAssertFalse(app.buttons["perp-account-check"].exists)
        capture("Perps - testnet access")
        connect.tap()
        XCTAssertTrue(app.buttons["Continue with Privy"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Send email code"].exists)
        tap("Done", in: app)
        XCTAssertTrue(connect.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["perp-wallet-sign"].exists)
        XCTAssertFalse(app.staticTexts["perp-paper-cash"].exists)
    }

    func testBackgroundDropsLongReviewUntilUserReviewsAgain() {
        let app = launch()
        tap("Perps", in: app)
        tap("perp-coin", in: app)
        tap("perp-choose-SOL", in: app)
        let cash = app.staticTexts["perp-paper-cash"]
        XCTAssertTrue(cash.waitForExistence(timeout: 4))
        let initial = cash.label
        tap("perp-paper-review", in: app)
        XCTAssertTrue(app.staticTexts["Open SOL Long"].waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(cash.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["perp-paper-confirm"].exists)
        XCTAssertEqual(cash.label, initial)
        XCTAssertFalse(app.staticTexts["perp-note-0"].exists)
        tap("perp-paper-review", in: app)
        tap("perp-paper-confirm", in: app)
        XCTAssertTrue(app.staticTexts["SOL Long"].waitForExistence(timeout: 6))
        XCTAssertNotEqual(cash.label, initial)
        XCTAssertFalse(app.buttons["perp-privy"].exists)
    }

    func testPaperCancelFillRestartAndCloseStaySeparateFromWallet() throws {
        let app = launch()
        let amount = app.textFields["send-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 6))
        let before = try XCTUnwrap(amount.value as? String)
        tap("Perps", in: app)
        XCTAssertTrue(app.staticTexts["perp-mark"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["perp-mode-Paper"].isSelected)
        XCTAssertFalse(app.buttons["perp-privy"].exists)
        capture("Perps - paper market")
        let cash = app.staticTexts["perp-paper-cash"]
        let initial = cash.label
        tap("perp-side-Short", in: app)
        tap("perp-paper-review", in: app)
        XCTAssertTrue(app.buttons["perp-paper-confirm"].waitForExistence(timeout: 4))
        capture("Perps - review short")
        tap("perp-cancel", in: app)
        XCTAssertTrue(app.buttons["perp-paper-confirm"].waitForNonExistence(timeout: 4))
        XCTAssertEqual(cash.label, initial)
        tap("perp-paper-review", in: app)
        tap("perp-paper-confirm", in: app)
        let holding = app.staticTexts["BTC Short"]
        XCTAssertTrue(holding.waitForExistence(timeout: 6))
        XCTAssertNotEqual(cash.label, initial)
        let held = cash.label
        tap("perp-mode-Live", in: app)
        XCTAssertTrue(app.staticTexts["perp-locked"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["perp-wallet-sign"].exists)
        tap("perp-try-testnet", in: app)
        XCTAssertTrue(app.staticTexts["perp-sample-only"].waitForExistence(timeout: 4))
        XCTAssertFalse(cash.exists)
        tap("perp-close", in: app)
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertEqual(amount.value as? String, before)
        app.terminate()
        app.launch()
        tap("Perps", in: app)
        XCTAssertTrue(holding.waitForExistence(timeout: 5))
        XCTAssertEqual(cash.label, held)
        tap("perp-paper-review", in: app)
        tap("perp-paper-confirm", in: app)
        XCTAssertTrue(app.buttons["perp-side-Long"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["perp-note-0"].label.contains("Closed BTC Short"))
        XCTAssertNotEqual(cash.label, initial)
    }

    func testSharedStrategyOnlyPreviewsPaperSettings() {
        let app = launch()
        tap("Perps", in: app)
        tap("perp-mode-Autopilot", in: app)
        tap("pilot-leverage-3x", in: app)
        tap("pilot-copies", in: app)
        tap("5% dip / SOL / $100 / 1 week", in: app)
        tap("pilot-preview", in: app)
        XCTAssertTrue(app.buttons["pilot-rule-Dip"].wait(for: \.isSelected, toEqual: true, timeout: 4))
        tap("pilot-review", in: app)
        let terms = app.staticTexts["pilot-review-terms"]
        XCTAssertTrue(terms.waitForExistence(timeout: 4))
        XCTAssertTrue(terms.label.contains("SOL long / 1x isolated / 1W."))
        XCTAssertTrue(terms.label.contains("$100 virtual budget. Stop at $10 loss."))
        XCTAssertFalse(app.buttons["pilot-pause"].exists)
        XCTAssertFalse(app.buttons["perp-wallet-sign"].exists)
    }

    func testAskSwappyPreviewReplayAndForegroundOnlyAutopilot() throws {
        let app = launch()
        tap("ask-swappy", in: app)
        tap("swappy-autopilot", in: app)
        XCTAssertTrue(app.buttons["perp-mode-Autopilot"].waitForExistence(timeout: 4))
        tap("pilot-preview", in: app)
        XCTAssertTrue(app.buttons["pilot-rule-Dip"].wait(for: \.isSelected, toEqual: true, timeout: 4))
        XCTAssertTrue(app.buttons["perp-coin"].label.contains("SOL"))
        XCTAssertFalse(app.buttons["pilot-pause"].exists)
        capture("Autopilot - rule preview")
        tap("pilot-period-1W", in: app)
        tap("pilot-replay", in: app)
        XCTAssertTrue(app.staticTexts["pilot-result"].waitForExistence(timeout: 8))
        reach(app.buttons["pilot-review"], in: app)
        capture("Autopilot - historical replay")
        tap("pilot-review", in: app)
        XCTAssertTrue(app.staticTexts["pilot-review-terms"].label.contains("SOL"))
        tap("pilot-confirm", in: app)
        XCTAssertTrue(app.buttons["pilot-pause"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["perp-wallet-sign"].exists)
        capture("Autopilot - watching")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["pilot-resume"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["pilot-pause"].exists)
        tap("pilot-resume", in: app)
        tap("pilot-confirm", in: app)
        XCTAssertTrue(app.buttons["pilot-pause"].waitForExistence(timeout: 4))
        tap("pilot-pause", in: app)
        tap("pilot-resume", in: app)
        tap("pilot-confirm", in: app)
        XCTAssertTrue(app.buttons["pilot-pause"].waitForExistence(timeout: 4))
        app.terminate()
        app.launch()
        tap("Perps", in: app)
        tap("perp-mode-Autopilot", in: app)
        XCTAssertTrue(app.buttons["pilot-resume"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["pilot-pause"].exists)
        tap("pilot-stop", in: app)
        tap("pilot-confirm", in: app)
        XCTAssertTrue(app.buttons["pilot-clear"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["pilot-resume"].exists)
        tap("pilot-clear", in: app)
        tap("pilot-confirm", in: app)
        XCTAssertTrue(app.buttons["pilot-preview"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["perp-note-0"].exists)
        tap("perp-mode-Paper", in: app)
        XCTAssertTrue(app.staticTexts["perp-paper-cash"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["perp-note-0"].exists)
    }
}
#endif
