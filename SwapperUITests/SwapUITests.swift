import XCTest

final class SwapUITests: XCTestCase {
    private func capture(_ label: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = label
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func launch(firstVisit: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-swapper.guideSeen.v1", firstVisit ? "NO" : "YES"]
        app.launch()
        return app
    }

    @MainActor
    func testSwappyReadOnlyToolsLeaveTheDraftAlone() {
        let app = launch()
        let ask = app.buttons["ask-swappy"]
        XCTAssertTrue(ask.waitForExistence(timeout: 6))
        if !ask.isHittable { app.swipeUp() }
        ask.tap()
        XCTAssertTrue(app.buttons["swappy-voice"].waitForExistence(timeout: 5))
        capture("Swappy tools")
        app.buttons["swappy-example"].tap()
        app.buttons["swappy-voice"].tap()
        XCTAssertTrue(app.buttons["voice-close"].waitForExistence(timeout: 4))
        capture("Voice input")
        app.buttons["voice-close"].tap()
        app.buttons["swappy-portfolio"].tap()
        XCTAssertTrue(app.buttons["swappy-done"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["swappy-apply"].exists)
        capture("Swappy balances")
        app.buttons["swappy-done"].tap()
        app.buttons["swappy-explain"].tap()
        XCTAssertTrue(app.buttons["swappy-done"].waitForExistence(timeout: 4))
        capture("Swappy explanation")
        app.buttons["swappy-done"].tap()
        let field = app.descendants(matching: .any)["swappy-input"]
        XCTAssertEqual(field.value as? String, "Swap 100 USDC on Base to SOL on Solana")
        app.buttons["swappy-clear"].tap()
        field.tap()
        field.typeText("Explain fees")
        app.buttons["swappy-ask"].tap()
        XCTAssertTrue(app.buttons["swappy-done"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["swappy-apply"].exists)
    }

    @MainActor
    func testSwappyDraftAndGasTools() throws {
        let app = launch()
        let ask = app.buttons["ask-swappy"]
        XCTAssertTrue(ask.waitForExistence(timeout: 6))
        if !ask.isHittable { app.swipeUp() }
        ask.tap()
        XCTAssertTrue(app.buttons["swappy-example"].waitForExistence(timeout: 5))
        capture("Swappy page")
        app.buttons["swappy-about"].tap()
        XCTAssertTrue(app.staticTexts["How I work"].waitForExistence(timeout: 4))
        app.buttons["Got it"].tap()
        XCTAssertTrue(app.staticTexts["How I work"].waitForNonExistence(timeout: 4))
        app.buttons["swappy-more"].tap()
        let pick = app.buttons["swappy-pick-0"]
        XCTAssertTrue(pick.wait(for: \.label, toEqual: "Swap 25 USDC on Base to ETH on Ethereum", timeout: 4))
        pick.tap()
        app.buttons["swappy-prepare"].tap()
        XCTAssertTrue(app.buttons["swappy-edit"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["25 USDC"].exists)
        app.buttons["swappy-edit"].tap()
        app.buttons["swappy-clear"].tap()
        let field = app.descendants(matching: .any)["swappy-input"]
        field.tap()
        field.typeText("Swap 1 ETH to SOL")
        capture("Swappy typing")
        app.buttons["swappy-prepare"].tap()
        XCTAssertTrue(app.staticTexts["One more detail"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["swappy-apply"].exists)
        capture("Swappy correction")
        app.buttons["swappy-edit"].tap()
        app.buttons["swappy-clear"].tap()
        app.buttons["swappy-example"].tap()
        app.buttons["swappy-prepare"].tap()
        let apply = app.buttons["swappy-apply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["Create order"].exists)
        capture("Swappy draft")
        apply.tap()
        XCTAssertTrue(app.textFields["send-amount"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.textFields["send-amount"].value as? String, "100")
        XCTAssertTrue(app.buttons["pick-send"].label.contains("Base"))
        XCTAssertTrue(app.buttons["pick-receive"].label.contains("Solana"))
        let gas = app.buttons["gas-tracker"]
        if !gas.isHittable { app.swipeUp() }
        gas.tap()
        XCTAssertTrue(app.buttons["gas-base"].waitForExistence(timeout: 4))
        app.buttons["gas-base"].tap()
        XCTAssertTrue(app.textFields["gas-limit"].waitForExistence(timeout: 4))
        capture("Gas targets")
        app.buttons["Done"].tap()
    }

    @MainActor
    func testMarketDeepLinkOpensDetailsWithoutChangingAmount() throws {
        let app = launch()
        let amount = app.textFields["send-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        let original = try XCTUnwrap(amount.value as? String)
        app.open(try XCTUnwrap(URL(string: "swapper-ios://market/SOL")))
        XCTAssertTrue(app.navigationBars["Token details"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["SOL"].exists)
        capture("Widget destination")
        app.navigationBars["Token details"].buttons["Done"].tap()
        app.buttons["Swap"].tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 4))
        XCTAssertEqual(amount.value as? String, original)
    }

    @MainActor
    func testPracticeSwapAndReturn() {
        let app = launch(firstVisit: true)
        XCTAssertTrue(app.buttons["start-guide"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["wallet-menu"].exists)
        capture("Welcome")
        app.buttons["start-guide"].tap()
        app.buttons["practice-0.1"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '150 USDC'")).firstMatch.exists)
        capture("Sample quote")
        app.buttons["guide-next"].tap()
        app.buttons["practice-ethereum"].tap()
        XCTAssertFalse(app.buttons["Continue"].isEnabled)
        app.buttons["Back"].tap()
        XCTAssertTrue(app.buttons["practice-0.1"].isSelected)
        app.buttons["guide-next"].tap()
        app.buttons["practice-base"].tap()
        capture("Network check")
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.staticTexts["Send only once"].waitForExistence(timeout: 3))
        capture("Deposit tips")
        app.buttons["finish-guide"].tap()
        XCTAssertTrue(app.buttons["wallet-menu"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.textFields["send-amount"].value as? String, "0.05")

        app.terminate()
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(app.buttons["wallet-menu"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSkipAndReplayPreservesCurrentTab() {
        let app = launch(firstVisit: true)
        app.buttons["Skip to live quotes"].tap()
        XCTAssertTrue(app.buttons["wallet-menu"].waitForExistence(timeout: 5))
        app.terminate()
        app.launchArguments = []
        app.launch()
        app.buttons["Activity"].tap()
        app.buttons["replay-guide"].tap()
        app.buttons["start-guide"].tap()
        app.buttons["Close"].tap()
        XCTAssertTrue(app.staticTexts["Activity"].waitForExistence(timeout: 4))
    }

    @MainActor
    func testPortfolioAndLiveMarketAlert() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_QUOTE"] == "1")
        let app = launch()
        app.buttons["Portfolio"].tap()
        XCTAssertTrue(app.buttons["watch-BTC"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["watch-SOL"].exists)
        let price = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS '$'"), object: app.buttons["watch-BTC"])
        XCTAssertEqual(XCTWaiter.wait(for: [price], timeout: 16), .completed)
        capture("Portfolio")
        app.buttons["watch-BTC"].tap()
        let chart = app.descendants(matching: .any)["history-chart"]
        XCTAssertTrue(chart.waitForExistence(timeout: 15))
        capture("Bitcoin price")
        app.buttons["period-1Y"].tap()
        XCTAssertTrue(app.buttons["period-1Y"].isSelected)
        XCTAssertTrue(chart.waitForExistence(timeout: 15))
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.55)).tap()
        XCTAssertTrue(app.buttons["Clear selection"].waitForExistence(timeout: 3))
        capture("Year selection")
        app.buttons["Clear selection"].tap()
        app.buttons["token-alert"].tap()
        XCTAssertTrue(app.staticTexts["market-rate"].waitForExistence(timeout: 5))
        let save = app.buttons["save-alert"]
        XCTAssertFalse(save.isEnabled)
        let input = app.textFields["alert-target"]
        input.tap()
        let threshold = String(Int.random(in: 100_000_000...999_999_999))
        input.typeText(threshold)
        XCTAssertTrue(save.isEnabled)
        save.tap()
        let remove = app.buttons["Remove BTC / USD at or above \(threshold)"]
        XCTAssertTrue(remove.waitForExistence(timeout: 4))
        capture("Price alerts")
        remove.tap()
        XCTAssertFalse(remove.exists)
        app.navigationBars["Price alerts"].buttons["Done"].tap()
        app.navigationBars["Token details"].buttons["Done"].tap()
        app.buttons["Swap"].tap()
        XCTAssertEqual(app.textFields["send-amount"].value as? String, "0.05")
    }

    @MainActor
    func testWatchlistSurvivesRelaunchAndStartsBlankSwap() {
        let app = launch()
        app.buttons["Portfolio"].tap()
        let edit = app.buttons["edit-watchlist"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        let usdc = app.buttons["follow-USDC"]
        XCTAssertTrue(usdc.waitForExistence(timeout: 5))
        let saved = usdc.isSelected
        if !saved { usdc.tap() }
        XCTAssertTrue(usdc.isSelected)
        capture("Edit watchlist")
        app.navigationBars["Edit watchlist"].buttons["Done"].tap()
        app.terminate()
        app.launch()
        app.buttons["Portfolio"].tap()
        let row = app.buttons["watch-USDC"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let star = app.buttons["toggle-watch"]
        XCTAssertTrue(star.waitForExistence(timeout: 4))
        if !saved { star.tap() }
        app.buttons["token-swap"].tap()
        let amount = app.textFields["send-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 4))
        XCTAssertTrue(amount.label.contains("USDC"))
        XCTAssertNotEqual(amount.value as? String, "0.05")
    }

    @MainActor
    func testSavedPairShortcut() {
        let app = launch()
        let star = app.buttons["save-pair"]
        XCTAssertTrue(star.waitForExistence(timeout: 5))
        let wasSaved = star.label == "Remove saved pair"
        if !wasSaved { star.tap() }
        app.buttons["open-pairs"].tap()
        XCTAssertTrue(app.navigationBars["Swap pairs"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["SAVED"].exists)
        capture("Saved pairs")
        app.buttons["pair-ethereum.eth-solana.sol"].tap()
        XCTAssertTrue(app.buttons["pick-receive"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["pick-receive"].label.contains("Solana"))
        app.buttons["open-pairs"].tap()
        app.buttons["pair-ethereum.eth-base.usdc"].tap()
        XCTAssertTrue(star.waitForExistence(timeout: 4))
        XCTAssertEqual(star.label, "Remove saved pair")
        if !wasSaved { star.tap() }
    }

    @MainActor
    func testFindSwapAndInvalidReference() {
        let app = launch()
        app.buttons["Activity"].tap()
        app.buttons["recover-swap"].tap()
        let field = app.textViews["recovery-input"]
        let input = field.waitForExistence(timeout: 2) ? field : app.textFields["recovery-input"]
        input.tap()
        input.typeText("not-an-order")
        app.buttons["find-swap"].tap()
        XCTAssertTrue(app.staticTexts["recovery-message"].waitForExistence(timeout: 3))
        capture("Recovery")
        app.buttons["Help with a swap"].tap()
        XCTAssertTrue(app.navigationBars["Help & support"].waitForExistence(timeout: 3))
        capture("Support")
    }

    @MainActor
    func testSettingsAndFavoriteShortcut() {
        let app = launch()
        app.buttons["settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 4))
        capture("Settings")
        app.buttons["address-book"].tap()
        app.buttons["new-contact"].tap()
        XCTAssertTrue(app.textFields["contact-name"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["Review address"].isEnabled)
        capture("Contact")
        app.buttons["Cancel"].tap()
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Done"].tap()
        app.buttons["pick-send"].tap()
        let star = app.buttons["favorite-ethereum.eth"]
        XCTAssertTrue(star.waitForExistence(timeout: 4))
        let original = star.isSelected
        if !original { star.tap() }
        XCTAssertTrue(app.buttons["quick-ethereum.eth"].waitForExistence(timeout: 3))
        app.buttons["favorites-filter"].tap()
        XCTAssertTrue(star.isSelected)
        capture("Favorites")
        app.buttons["favorites-filter"].tap()
        app.buttons["quick-ethereum.eth"].tap()
        XCTAssertTrue(app.buttons["pick-send"].waitForExistence(timeout: 3))
        if !original {
            app.buttons["pick-send"].tap()
            star.tap()
            XCTAssertFalse(app.buttons["quick-ethereum.eth"].exists)
        }
    }

    @MainActor
    func testAdditionalWalletOptions() {
        let app = launch()
        app.buttons["wallet-menu"].tap()
        XCTAssertTrue(app.navigationBars["Wallets"].waitForExistence(timeout: 4))
        app.swipeUp()
        for name in ["Phantom", "Solflare", "Backpack"] {
            XCTAssertTrue(app.buttons[name].exists)
        }
        if app.buttons["WalletConnect"].exists {
            XCTAssertTrue(app.buttons["Bifrost Wallet"].exists)
            XCTAssertTrue(app.buttons["Bitcoin WalletConnect"].exists)
        }
        capture("More wallets")
    }

    @MainActor
    func testWalletSheetAndAssetSelection() {
        let app = launch()
        app.buttons["wallet-menu"].tap()
        XCTAssertTrue(app.navigationBars["Wallets"].waitForExistence(timeout: 4))
        capture("Wallets")
        if app.buttons["WalletConnect"].exists {
            for title in ["Continue with Apple", "Continue with Google", "Continue with email", "MetaMask", "Rainbow"] {
                XCTAssertTrue(app.buttons[title].exists, "Missing option: \(title)")
            }
        }
        #if targetEnvironment(simulator)
        app.buttons["Coinbase Wallet"].firstMatch.tap()
        let unavailable = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Wallet not found'")).firstMatch
        XCTAssertTrue(unavailable.waitForExistence(timeout: 4))
        #endif
        app.buttons["Done"].tap()
        app.buttons["pick-send"].tap()
        let search = app.textFields["asset-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 4))
        search.tap()
        search.typeText("solana.sol")
        capture("Token picker")
        app.buttons["asset-solana.sol"].tap()
        XCTAssertTrue(app.textFields["send-amount"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["pick-send"].label.contains("SOL"))
        app.buttons["Activity"].tap()
        XCTAssertTrue(app.staticTexts["Activity"].waitForExistence(timeout: 4))
        capture("Activity")
    }

    // Never submits an order. Network-dependent assertions are opt-in.
    @MainActor
    func testLiveQuoteToReview() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_QUOTE"] == "1")
        let app = launch()
        let review = app.buttons["review-swap"]
        XCTAssertTrue(review.waitForExistence(timeout: 35))
        let estimates = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Coinbase reference:'"))
        XCTAssertTrue(estimates.firstMatch.waitForExistence(timeout: 12))
        XCTAssertEqual(estimates.count, 2)
        capture("Live quote")
        let route = app.buttons["route-details"]
        XCTAssertTrue(route.exists)
        XCTAssertFalse((route.value as? String ?? "").isEmpty)
        route.tap()
        XCTAssertTrue(app.staticTexts["route-delivery"].waitForExistence(timeout: 3))
        app.swipeUp()
        capture("Expanded route")
        route.tap()
        review.tap()
        XCTAssertTrue(app.navigationBars["Review swap"].waitForExistence(timeout: 5))
        let create = app.buttons["Create order"]
        XCTAssertTrue(create.waitForExistence(timeout: 35))
        XCTAssertFalse(create.isEnabled)
        XCTAssertTrue(route.exists)
        XCTAssertTrue(app.staticTexts["included-costs"].exists)
        capture("Optimal review")
        app.buttons["Explain this quote"].tap()
        XCTAssertTrue(app.staticTexts["Your route"].waitForExistence(timeout: 5))
        app.buttons["swappy-done"].tap()
        XCTAssertTrue(app.staticTexts["Your route"].waitForNonExistence(timeout: 4))
        XCTAssertFalse(create.isEnabled)
        let compare = app.buttons["compare-routes"]
        if compare.exists {
            compare.tap()
            app.swipeUp()
            capture("Route comparison")
            compare.tap()
        }
        app.buttons["scan-receive"].tap()
        XCTAssertTrue(app.navigationBars["Scan wallet"].waitForExistence(timeout: 4))
        app.buttons["Cancel"].tap()
        app.buttons["book-receive"].tap()
        XCTAssertTrue(app.staticTexts["Base only"].waitForExistence(timeout: 4))
        app.buttons["Close"].tap()
        app.buttons["book-refund"].tap()
        XCTAssertTrue(app.staticTexts["Ethereum only"].waitForExistence(timeout: 4))
        app.buttons["Close"].tap()
        XCTAssertFalse(create.isEnabled)
        app.buttons["Back"].tap()
        XCTAssertTrue(review.waitForExistence(timeout: 5))
    }
}
