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
        // Reuse the same library across app.launch() in a test, never across tests.
        app.launchEnvironment["SWAPPER_COPY_FIXTURE"] = UUID().uuidString
        app.launch()
        return app
    }

    @MainActor
    private func openCoach(_ app: XCUIApplication) {
        let ask = app.buttons["ask-swappy"]
        XCTAssertTrue(ask.waitForExistence(timeout: 6))
        if !ask.isHittable { app.swipeUp() }
        ask.tap()
        XCTAssertTrue(app.buttons["swappy-goal-Practice"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testToolDirectoryFillsAnExampleWithoutOpeningAnAgent() {
        let app = launch()
        openCoach(app)
        let input = app.descendants(matching: .any)["swappy-input"]
        input.tap()
        input.typeText("What can you do?")
        app.buttons["swappy-ask"].tap()
        let agent = app.buttons["swappy-tool-Agent dashboard"]
        XCTAssertTrue(agent.waitForExistence(timeout: 5))
        if !agent.isHittable { app.swipeUp() }
        agent.tap()
        let use = app.buttons["Use \"Agent dashboard\""]
        XCTAssertTrue(use.waitForExistence(timeout: 5))
        if !use.isHittable { app.swipeUp() }
        use.tap()
        XCTAssertTrue(use.waitForNonExistence(timeout: 5))
        XCTAssertEqual(input.value as? String, "Agent dashboard")
        XCTAssertTrue(app.buttons["swappy-ask"].isHittable)
        XCTAssertFalse(app.buttons["swappy-apply"].exists)
    }

    @MainActor
    func testTradingLimitsDoNotOfferAutopilotOrADraft() {
        let app = launch()
        openCoach(app)
        let input = app.descendants(matching: .any)["swappy-input"]
        let request = "Earn rent for me with a bot"
        input.tap()
        input.typeText(request)
        app.buttons["swappy-ask"].tap()
        XCTAssertTrue(app.staticTexts["Swappy's limits"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["swappy-use-hint"].exists)
        XCTAssertFalse(app.buttons["swappy-apply"].exists)
        XCTAssertFalse(app.buttons["Use a swap example"].exists)
        let edit = app.buttons["swappy-edit"]
        if !edit.isHittable { app.swipeUp() }
        edit.tap()
        XCTAssertTrue(edit.waitForNonExistence(timeout: 5))
        XCTAssertEqual(input.value as? String, request)
    }

    @MainActor
    func testVagueConfirmationOnlyOffersClarification() {
        let app = launch()
        openCoach(app)
        let input = app.descendants(matching: .any)["swappy-input"]
        input.tap()
        input.typeText("Run that order again")
        app.buttons["swappy-ask"].tap()
        XCTAssertTrue(app.staticTexts["One more detail"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["swappy-use-hint"].exists)
        XCTAssertFalse(app.buttons["swappy-apply"].exists)
        XCTAssertFalse(app.buttons["Use a swap example"].exists)
        let browse = app.buttons["Browse Swappy tools"]
        if !browse.isHittable { app.swipeUp() }
        browse.tap()
        XCTAssertTrue(app.staticTexts["Editable commands (19)"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testLaunchSuggestionNeedsAnotherTapAndReplaysWithoutTrading() {
        let app = launch()
        openCoach(app)
        let input = app.descendants(matching: .any)["swappy-input"]
        input.tap()
        input.typeText("Show me how liquidity can disappear")
        app.buttons["swappy-ask"].tap()
        let use = app.buttons["swappy-use-hint"]
        XCTAssertTrue(use.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["swappy-apply"].exists)
        use.tap()
        XCTAssertTrue(use.waitForNonExistence(timeout: 5))
        XCTAssertEqual(input.value as? String, "Launch replay")
        XCTAssertFalse(app.buttons["launch-yes"].exists)
        app.buttons["swappy-ask"].tap()
        let yes = app.buttons["launch-yes"]
        XCTAssertTrue(yes.waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["launch-estimate"].exists)
        if !yes.isHittable { app.swipeUp() }
        yes.tap()
        let estimate = app.staticTexts["launch-estimate"]
        XCTAssertTrue(estimate.waitForExistence(timeout: 5))
        XCTAssertEqual(estimate.label, "89%")
        let next = app.buttons["launch-next"]
        if !next.isHittable { app.swipeUp() }
        next.tap()
        XCTAssertTrue(app.buttons["launch-no"].waitForExistence(timeout: 5))
        XCTAssertFalse(estimate.exists)
        app.buttons["launch-close"].tap()
        XCTAssertTrue(app.buttons["swappy-ask"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["swappy-apply"].exists)
    }

    @MainActor
    func testMemeRadarChecksExactReturnWithoutChangingEditor() throws {
        let mint = "8qbHbw2BbbTHBW1sbeqakYXVKRQM8Ne7pLK7m6CVfeR"
        let usd = "EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v"
        let host = "https://api.jup.ag"
        let saved = "/tokens/v2/search?query=\(mint)"
        let rows = """
        [{"id":"\(mint)","symbol":"BEAN","name":"Test token","decimals":6,"launchpad":"pump.fun",
          "tokenProgram":"TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb","liquidity":12345.67,
          "updatedAt":"\(Date().ISO8601Format())","firstPool":{"createdAt":"\(Date(timeIntervalSinceNow: -31 * 86400).ISO8601Format())"},
          "graduatedPool":"CktRuQ2mttgRGkXJtyksdKHjUdc2C4TgDzyB98oEzy8","graduatedAt":"\(Date(timeIntervalSinceNow: -600).ISO8601Format())",
          "stats1h":{"priceChange":12.83,"numBuys":23,"numSells":15,"buyVolume":300,"sellVolume":440},
          "audit":{"mintAuthorityDisabled":true,"freezeAuthorityDisabled":false,"topHoldersPercentage":27.5},
          "usdPrice":1.6e-7,"organicScore":54.29,"holderCount":147}]
        """
        let refreshed = rows.replacingOccurrences(of: "mintAuthorityDisabled\":true", with: "mintAuthorityDisabled\":false")
            .replacingOccurrences(of: "freezeAuthorityDisabled\":false", with: "freezeAuthorityDisabled\":true")
        var replies = [host + "/tokens/v2/recent?limit=30": rows, host + saved: refreshed,
                       host + "/tokens/v2/toptraded/24h?limit=100": rows]
        replies["getAccountInfo"] = """
        {"jsonrpc":"2.0","id":"getAccountInfo","result":{"context":{"slot":441},"value":{
        "executable":false,"owner":"TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb","space":350,
        "data":{"space":350,"program":"spl-token-2022","parsed":{"type":"mint","info":{
        "isInitialized":true,"decimals":6,"supply":"10000","mintAuthority":"\(mint)","freezeAuthority":null,
        "extensions":[{"extension":"transferHook"}]}}}}}}
        """
        replies["getBlockTime"] = #"{"jsonrpc":"2.0","id":"getBlockTime","result":\#(Int(Date().timeIntervalSince1970))}"#
        for (from, to, input, output) in [(usd, mint, "25000000", "9007199254740993"), (mint, usd, "9007199254740993", "24123456")] {
            replies[host + "/swap/v2/order?inputMint=\(from)&outputMint=\(to)&amount=\(input)"] = """
            {"inputMint":"\(from)","outputMint":"\(to)","inAmount":"\(input)","outAmount":"\(output)",
             "transaction":null,"mode":"ultra","swapMode":"ExactIn","router":"metis"}
            """
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-swapper.guideSeen.v1", "YES"]
        app.launchEnvironment["SWAPPER_RADAR_TEST_ID"] = UUID().uuidString
        app.launchEnvironment["SWAPPER_RADAR_RESPONSES"] = String(decoding: try JSONEncoder().encode(replies), as: UTF8.self)
        app.launch()
        openCoach(app)
        app.buttons["swappy-goal-Markets"].tap()
        app.buttons["swappy-example"].tap()
        let input = app.descendants(matching: .any)["swappy-input"]
        let original = input.value as? String
        let radar = app.buttons["swappy-radar"]
        if !radar.isHittable { app.swipeUp() }
        radar.tap()
        let row = app.buttons["radar-row-" + mint]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        capture("Meme Radar")
        if !row.isHittable { app.swipeUp() }
        row.tap()
        let save = app.buttons["radar-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        XCTAssertTrue(save.wait(for: \.label, toEqual: "Unsave mint", timeout: 3))
        capture("Mint and evidence")
        let shield = app.buttons["shield-check"]
        for _ in 0..<4 where !shield.isHittable { app.swipeUp() }
        XCTAssertEqual(app.staticTexts["shield-status"].label, "Solana has not been checked.")
        shield.tap()
        XCTAssertTrue(app.staticTexts["shield-conflict"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["shield-status"].label.contains("Finalized slot 441"))
        XCTAssertTrue(app.staticTexts["Mint supply: 0.01 BEAN"].exists)
        XCTAssertTrue(app.staticTexts["A transfer hook can apply extra rules or block a transfer."].exists)
        capture("Swappy Shield")
        let preview = app.buttons["radar-preview"]
        XCTAssertFalse(preview.exists)
        let refresh = app.buttons["Refresh token"]
        for _ in 0..<4 where !refresh.isHittable { app.swipeDown() }
        refresh.tap()
        XCTAssertTrue(app.staticTexts["shield-status"].wait(for: \.label, toEqual: "Solana has not been checked.", timeout: 7))
        for _ in 0..<4 where !shield.isHittable { app.swipeUp() }
        shield.tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["shield-status"].label.contains("Finalized slot 441"))
        XCTAssertFalse(app.staticTexts["shield-conflict"].exists)
        for _ in 0..<4 where !preview.isHittable { app.swipeUp() }
        preview.tap()
        let result = app.staticTexts["radar-return"]
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        XCTAssertEqual(result.label, "24.123456 USDC")
        app.swipeUp()
        capture("Read only Exit Preview")
        let track = app.buttons["radar-track"]
        if !track.isHittable { app.swipeUp() }
        track.tap()
        XCTAssertTrue(app.staticTexts["radar-tracked"].waitForExistence(timeout: 4))
        app.buttons["100 USDC"].tap()
        XCTAssertFalse(result.exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let savedTab = app.buttons["Saved (1)"]
        XCTAssertTrue(savedTab.waitForExistence(timeout: 5))
        savedTab.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 7))
        app.buttons["radar-close"].tap()
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertEqual(input.value as? String, original)
        XCTAssertFalse(app.buttons["swappy-apply"].exists)

        app.terminate()
        app.launch()
        let shortcut = app.buttons["open-radar"]
        XCTAssertTrue(shortcut.waitForExistence(timeout: 6))
        let draft = app.textFields["send-amount"].value as? String
        shortcut.tap()
        XCTAssertTrue(app.buttons["Graduated"].waitForExistence(timeout: 4))
        app.buttons["Graduated"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 7))
        app.buttons["30d+ pools"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 7))
        app.buttons["Paper (1)"].tap()
        let recheck = app.buttons["radar-paper-check"]
        XCTAssertTrue(recheck.waitForExistence(timeout: 5))
        if !recheck.isHittable { app.swipeUp() }
        recheck.tap()
        let paperReturn = app.staticTexts["radar-paper-return"]
        XCTAssertTrue(paperReturn.waitForExistence(timeout: 10))
        XCTAssertEqual(paperReturn.label, "24.123456 USDC")
        capture("Paper exit watch")
        app.buttons["radar-close"].tap()
        XCTAssertTrue(shortcut.waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["send-amount"].value as? String, draft)
    }

    @MainActor
    func testBoardPersistsOnlyAfterSaveAndCanBeRemovedAfterRelaunch() throws {
        let app = launch()
        let unique = "Test " + UUID().uuidString.prefix(8)
        openCoach(app)
        let input = app.descendants(matching: .any)["swappy-input"]
        input.tap()
        input.typeText("Weekly board: SOL prices only")
        app.buttons["swappy-ask"].tap()
        let edit = app.buttons["board-edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        let name = app.textFields["board-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "SOL")
        name.tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + unique)
        XCTAssertEqual(name.value as? String, unique)
        app.buttons["board-save"].tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        let picker = app.buttons["board-picker"]
        XCTAssertTrue(picker.label.contains(unique))
        app.terminate()
        app.launch()
        openCoach(app)
        app.buttons["swappy-goal-Markets"].tap()
        app.buttons["swappy-boards"].tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertTrue(picker.label.contains(unique))
        XCTAssertTrue(app.buttons["board-1W"].isSelected)
        XCTAssertTrue(app.buttons["board-market-SOL"].exists)
        XCTAssertFalse(app.buttons["board-market-BTC"].exists)
        XCTAssertFalse(app.staticTexts["Market intel"].exists)
        edit.tap()
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, unique)
        let remove = app.buttons["Delete board"]
        if !remove.isHittable { app.swipeUp() }
        remove.tap()
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        XCTAssertFalse(picker.label.contains(unique))
        XCTAssertFalse(app.buttons["swappy-apply"].exists)
    }

    @MainActor
    func testBoardPreviewEditingAndFollowUpDoNotChangeTheSwap() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_INTEL"] == "1")
        let app = launch()
        let amount = app.textFields["send-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 6))
        let original = amount.value as? String
        openCoach(app)
        capture("Boards entry")
        let field = app.descendants(matching: .any)["swappy-input"]
        field.tap()
        field.typeText("Build a board for BTC, ETH and SOL")
        app.buttons["swappy-ask"].tap()
        let sol = app.buttons["board-market-SOL"]
        XCTAssertTrue(sol.wait(for: \.isEnabled, toEqual: true, timeout: 18))
        XCTAssertTrue(app.staticTexts["board-mood"].waitForExistence(timeout: 15))
        capture("Swappy Boards")
        app.buttons["board-edit"].tap()
        let toggle = app.buttons["board-select-SOL"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 4))
        toggle.tap()
        XCTAssertFalse(toggle.isSelected)
        app.buttons["board-select-ETH"].tap()
        app.buttons["board-select-BTC"].tap()
        XCTAssertFalse(app.buttons["board-save"].isEnabled)
        app.buttons["board-select-BNB"].tap()
        XCTAssertTrue(app.buttons["board-save"].isEnabled)
        capture("Edit board")
        app.buttons["board-cancel"].tap()
        XCTAssertTrue(toggle.waitForNonExistence(timeout: 4))
        XCTAssertFalse(app.buttons["board-market-BNB"].exists)
        app.buttons["board-1W"].tap()
        XCTAssertTrue(app.buttons["board-1W"].wait(for: \.isSelected, toEqual: true, timeout: 3))
        XCTAssertTrue(sol.wait(for: \.isEnabled, toEqual: true, timeout: 18))
        sol.tap()
        let backtest = app.buttons["board-backtest"]
        XCTAssertTrue(backtest.waitForExistence(timeout: 5))
        if !backtest.isHittable { app.swipeUp() }
        backtest.tap()
        XCTAssertTrue(app.staticTexts["lab-result"].waitForExistence(timeout: 18))
        app.buttons["lab-close"].tap()
        XCTAssertTrue(app.buttons["lab-close"].waitForNonExistence(timeout: 4))
        app.buttons["board-follow-up"].tap()
        XCTAssertTrue(app.buttons["boards-close"].waitForNonExistence(timeout: 4))
        XCTAssertEqual(field.value as? String, "What was its biggest dip?")
        app.buttons["swappy-ask"].tap()
        let summary = app.staticTexts["pulse-summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 18))
        XCTAssertTrue(summary.label.contains("SOL"))
        XCTAssertTrue(app.buttons["pulse-1W"].isSelected)
        app.buttons["pulse-close"].tap()
        XCTAssertTrue(summary.waitForNonExistence(timeout: 4))
        XCTAssertFalse(app.buttons["swappy-apply"].exists)
        app.buttons["Back to swap"].tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 4))
        XCTAssertEqual(amount.value as? String, original)
    }

    @MainActor
    func testDailyBriefOpensCitedReportWithoutChangingTheSwap() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_INTEL"] == "1")
        let app = launch()
        let amount = app.textFields["send-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 6))
        let original = amount.value as? String
        openCoach(app)
        app.buttons["swappy-goal-Markets"].tap()
        app.buttons["swappy-brief"].tap()
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'brief-research-'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        let symbol = String(first.identifier.dropFirst("brief-research-".count))
        capture("Daily brief")
        first.tap()
        XCTAssertTrue(app.buttons["research-market"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["research-market"].label.contains(symbol))
        let comparison = app.buttons["research-comparison"]
        let peer = symbol == "SOL" ? "BNB" : "SOL"
        comparison.tap()
        app.buttons[peer].firstMatch.tap()
        XCTAssertTrue(comparison.label.contains(peer))
        XCTAssertTrue(app.buttons["period-1D"].isSelected)
        app.buttons["period-1W"].tap()
        XCTAssertTrue(app.buttons["period-1W"].wait(for: \.isSelected, toEqual: true, timeout: 3))
        let export = app.buttons["research-save"]
        XCTAssertTrue(export.waitForExistence(timeout: 25))
        XCTAssertTrue(app.staticTexts["research-coverage"].exists)
        XCTAssertTrue(app.staticTexts["\(symbol) over 1W"].exists)
        XCTAssertTrue(app.staticTexts["Against \(peer)"].exists)
        XCTAssertFalse(app.buttons["swappy-apply"].exists)
        XCTAssertFalse(app.buttons["Create order"].exists)
        capture("Deep research")
        if !export.isHittable { app.swipeUp() }
        export.tap()
        let filename = app.textFields["DOCPicker.filenameTextField"]
        XCTAssertTrue(filename.waitForExistence(timeout: 8))
        XCTAssertTrue((filename.value as? String)?.hasPrefix("Swappy-\(symbol)-1W") == true)
        capture("Save report")
        let saveFile = ProcessInfo.processInfo.environment["SAVE_REPORT"] == "1"
        if saveFile {
            app.otherElements["Browse View (Picker)"].buttons["Save"].tap()
        } else if app.buttons["Cancel"].exists && app.buttons["Cancel"].isHittable {
            app.buttons["Cancel"].tap()
        } else {
            // Some versions of Files show only Back and a menu, not Cancel.
            let picker = app.otherElements["Browse View (Picker)"]
            XCTAssertTrue(picker.exists)
            picker.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.03))
                .press(forDuration: 0.1, thenDragTo: picker.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
        }
        XCTAssertTrue(filename.waitForNonExistence(timeout: 5))
        if saveFile { XCTAssertTrue(app.staticTexts["Report saved."].waitForExistence(timeout: 5)) }
        app.buttons["research-close"].tap()
        XCTAssertTrue(export.waitForNonExistence(timeout: 4))
        app.buttons["brief-close"].tap()
        XCTAssertTrue(first.waitForNonExistence(timeout: 4))
        app.buttons["Back to swap"].tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 4))
        XCTAssertEqual(amount.value as? String, original)
    }

    @MainActor
    func testCopyEditAndReopenStrategyWithoutChangingTheSwap() throws {
        let app = launch()
        let amount = app.textFields["send-amount"]
        let before = try XCTUnwrap(amount.value as? String)
        openCoach(app)
        XCTAssertTrue(app.buttons["swappy-goal-Practice"].isSelected)
        XCTAssertFalse(app.buttons["swappy-boards"].exists)
        XCTAssertTrue(app.buttons["swappy-lab"].isHittable)
        capture("Ask Swappy practice")
        app.buttons["swappy-lab"].tap()
        XCTAssertTrue(app.buttons["strategy-BTC"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["strategy-ETH"].exists)
        capture("Strategy library")
        app.buttons["strategy-SOL"].tap()
        XCTAssertTrue(app.buttons["lab-5%"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["lab-5%"].isSelected)
        app.buttons["lab-3%"].tap()
        let save = app.buttons["strategy-save"]
        XCTAssertTrue(save.isHittable)
        save.tap()
        let saved = app.descendants(matching: .any)["strategy-saved"]
        XCTAssertTrue(saved.waitForExistence(timeout: 4))
        app.buttons["lab-$500"].tap()
        XCTAssertTrue(save.waitForExistence(timeout: 4))
        XCTAssertEqual(save.label, "Save changes")
        save.tap()
        XCTAssertTrue(saved.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["strategy-share"].exists)
        XCTAssertFalse(app.buttons["paper-buy"].exists)
        XCTAssertFalse(app.buttons["swappy-apply"].exists)
        capture("Copied strategy")
        app.buttons["strategy-agents"].tap()
        XCTAssertTrue(app.staticTexts["agents-net"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["perp-wallet-sign"].exists)
        XCTAssertFalse(app.buttons["pilot-pause"].exists)
        capture("Forward record")
        app.terminate()
        app.launch()
        openCoach(app)
        app.buttons["swappy-agents"].tap()
        XCTAssertTrue(app.staticTexts["agents-net"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["agents-library"].exists)
        capture("Agent dashboard")
        app.buttons["lab-close"].tap()
        XCTAssertTrue(app.buttons["lab-close"].waitForNonExistence(timeout: 5))
        app.buttons["swappy-lab"].tap()
        app.buttons["library-My copies"].tap()
        let code = "SWAPPY1:SOL:1W:500:DIP:3"
        let copy = app.buttons["strategy-copy-\(code)"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["strategy-copy-SWAPPY1:SOL:1W:100:DIP:3"].exists)
        capture("My strategy copies")
        copy.tap()
        XCTAssertTrue(saved.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["lab-3%"].isSelected)
        XCTAssertTrue(app.buttons["lab-$500"].isSelected)
        app.navigationBars["Strategy Lab"].buttons.element(boundBy: 0).tap()
        app.buttons["strategy-remove-\(code)"].tap()
        app.alerts.buttons["Remove"].tap()
        XCTAssertTrue(copy.waitForNonExistence(timeout: 4))
        app.buttons["lab-close"].tap()
        app.buttons["Back to swap"].tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 4))
        XCTAssertEqual(amount.value as? String, before)
    }

    @MainActor
    func testSharedStrategyOpensAPreviewAndNeverSavesOnPaste() {
        let app = launch()
        openCoach(app)
        let field = app.descendants(matching: .any)["swappy-input"]
        let code = "SWAPPY1:ETH:1Y:100:TREND:2:12:25"
        field.tap()
        field.typeText(code)
        app.buttons["swappy-ask"].tap()
        XCTAssertTrue(app.buttons["strategy-save"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["lab-1Y"].isSelected)
        XCTAssertTrue(app.buttons["lab-$100"].isSelected)
        app.buttons["Adjust the trend rule"].tap()
        XCTAssertTrue(app.buttons["lab-2"].isSelected)
        XCTAssertTrue(app.buttons["lab-12"].isSelected)
        XCTAssertTrue(app.buttons["lab-25%"].isSelected)
        XCTAssertFalse(app.buttons["paper-buy"].exists)
        XCTAssertFalse(app.buttons["swappy-apply"].exists)
        capture("Shared strategy rules")
        app.buttons["lab-close"].tap()
        app.buttons["swappy-lab"].tap()
        app.buttons["library-My copies"].tap()
        XCTAssertTrue(app.buttons["library-My copies"].isSelected)
        XCTAssertFalse(app.buttons["strategy-copy-\(code)"].exists)
    }

    @MainActor
    func testStrategyLabAndPaperPreviewStaySeparateFromSwap() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_QUOTE"] == "1")
        let app = launch()
        let amount = app.textFields["send-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 6))
        let original = amount.value as? String
        openCoach(app)
        let field = app.descendants(matching: .any)["swappy-input"]
        field.tap()
        field.typeText("Backtest $500 of SOL this month")
        app.buttons["swappy-ask"].tap()
        XCTAssertTrue(app.staticTexts["lab-result"].waitForExistence(timeout: 18))
        capture("Strategy Lab")
        let total = app.staticTexts["lab-practice-total"]
        if !total.isHittable { app.swipeUp() }
        XCTAssertTrue(total.isHittable)
        XCTAssertTrue(total.label.hasPrefix("$"))
        XCTAssertFalse(app.buttons["paper-buy"].exists)
        capture("Strategy practice balance")
        if !app.buttons["lab-1W"].isHittable { app.swipeDown() }
        app.buttons["lab-1W"].tap()
        XCTAssertTrue(app.buttons["lab-1W"].wait(for: \.isSelected, toEqual: true, timeout: 4))
        XCTAssertTrue(app.staticTexts["lab-result"].waitForExistence(timeout: 18))
        app.buttons["lab-close"].tap()
        XCTAssertTrue(app.buttons["lab-close"].waitForNonExistence(timeout: 4))
        app.buttons["swappy-paper"].tap()
        let buy = app.buttons["paper-buy"]
        XCTAssertTrue(buy.waitForExistence(timeout: 16))
        let cash = app.staticTexts["paper-cash"].label
        capture("Paper desk")
        if !buy.isHittable { app.swipeUp() }
        buy.tap()
        XCTAssertTrue(app.buttons["Record paper trade"].waitForExistence(timeout: 4))
        app.buttons["Cancel"].tap()
        XCTAssertEqual(app.staticTexts["paper-cash"].label, cash)
        XCTAssertFalse(app.buttons["swappy-apply"].exists)
        app.buttons["lab-close"].tap()
        XCTAssertTrue(buy.waitForNonExistence(timeout: 4))
        app.buttons["Back to swap"].tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 4))
        XCTAssertEqual(amount.value as? String, original)
    }

    @MainActor
    func testPracticeAndAlertPreviewsDoNotTouchSwap() throws {
        let app = launch()
        let amount = app.textFields["send-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 6))
        let original = try XCTUnwrap(amount.value as? String)
        openCoach(app)
        capture("Coach home")
        app.buttons["swappy-practice"].tap()
        XCTAssertTrue(app.buttons["practice-+10%"].waitForExistence(timeout: 4))
        app.buttons["practice-+10%"].tap()
        XCTAssertTrue(app.staticTexts["practice-pnl"].wait(for: \.label, toEqual: "+$8.40", timeout: 4))
        capture("Trade lab")
        app.buttons["practice-choice-0"].tap()
        XCTAssertTrue(app.staticTexts["practice-feedback"].wait(for: \.isHittable, toEqual: true, timeout: 3))
        XCTAssertFalse(app.buttons["practice-next"].exists)
        app.buttons["practice-choice-1"].tap()
        XCTAssertTrue(app.buttons["practice-next"].wait(for: \.isHittable, toEqual: true, timeout: 3))
        XCTAssertFalse(app.buttons["swappy-apply"].exists)
        capture("Practice explanation")
        app.buttons["practice-close"].tap()
        XCTAssertTrue(app.buttons["practice-close"].waitForNonExistence(timeout: 4))
        let field = app.descendants(matching: .any)["swappy-input"]
        field.tap()
        field.typeText("What if SOL drops 10 percent?")
        app.buttons["swappy-ask"].tap()
        XCTAssertTrue(app.staticTexts["practice-pnl"].wait(for: \.label, toEqual: "-$11.40", timeout: 4))
        XCTAssertFalse(app.buttons["swappy-apply"].exists)
        app.buttons["practice-close"].tap()
        XCTAssertTrue(app.buttons["practice-close"].waitForNonExistence(timeout: 4))
        app.buttons["swappy-clear"].tap()
        field.tap()
        field.typeText("Alert me when ETH falls below $2,000")
        app.buttons["swappy-ask"].tap()
        let target = app.textFields["alert-target"]
        XCTAssertTrue(target.waitForExistence(timeout: 4))
        XCTAssertEqual(target.value as? String, "2000")
        XCTAssertTrue(app.buttons["At or below"].isSelected)
        XCTAssertFalse(app.buttons["swappy-apply"].exists)
        capture("Price preview")
        app.buttons["Done"].tap()
        XCTAssertTrue(target.waitForNonExistence(timeout: 4))
        app.buttons["swappy-clear"].tap()
        field.tap()
        field.typeText("Base gas below 0.1 gwei")
        app.buttons["swappy-ask"].tap()
        let limit = app.textFields["gas-limit"]
        XCTAssertTrue(limit.waitForExistence(timeout: 4))
        XCTAssertEqual(limit.value as? String, "0.1")
        capture("Gas preview")
        app.buttons["Done"].tap()
        XCTAssertTrue(limit.waitForNonExistence(timeout: 4))
        app.buttons["Back to swap"].tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 4))
        XCTAssertEqual(amount.value as? String, original)
    }

    @MainActor
    func testMarketFollowUpAndDraftResizeRequireSeparateQuoteTap() {
        let app = launch()
        openCoach(app)
        app.buttons["swappy-goal-Markets"].tap()
        capture("Ask Swappy markets")
        app.buttons["swappy-pulse"].tap()
        let sol = app.buttons["pulse-SOL"]
        XCTAssertTrue(sol.waitForExistence(timeout: 22))
        capture("Market pulse")
        sol.tap()
        let follow = app.buttons["pulse-follow-up"]
        XCTAssertTrue(follow.waitForExistence(timeout: 18))
        XCTAssertTrue(app.buttons["pulse-Biggest dip"].waitForExistence(timeout: 18))
        app.buttons["pulse-Biggest dip"].tap()
        XCTAssertTrue(app.buttons["pulse-Biggest dip"].wait(for: \.isSelected, toEqual: true, timeout: 3))
        capture("Market detail")
        if !follow.isHittable { app.swipeUp() }
        follow.tap()
        XCTAssertTrue(app.buttons["swappy-forget"].waitForExistence(timeout: 4))
        XCTAssertTrue(follow.waitForNonExistence(timeout: 4))
        app.buttons["swappy-example"].tap()
        app.buttons["swappy-ask"].tap()
        XCTAssertTrue(app.buttons["pulse-1W"].waitForExistence(timeout: 10))
        app.buttons["pulse-1W"].tap()
        XCTAssertTrue(app.buttons["pulse-Range"].waitForExistence(timeout: 22))
        app.buttons["pulse-Range"].tap()
        XCTAssertTrue(app.buttons["pulse-Range"].wait(for: \.isSelected, toEqual: true, timeout: 3))
        XCTAssertTrue(app.staticTexts["SOL vs BTC"].exists)
        capture("Market comparison")
        app.buttons["pulse-close"].tap()
        XCTAssertTrue(app.buttons["pulse-close"].waitForNonExistence(timeout: 4))
        app.buttons["swappy-clear"].tap()
        app.buttons["swappy-forget"].tap()
        app.buttons["swappy-goal-My swap"].tap()
        app.buttons["swappy-example"].tap()
        app.buttons["swappy-prepare"].tap()
        XCTAssertTrue(app.buttons["swappy-resize"].waitForExistence(timeout: 15))
        app.buttons["swappy-resize"].tap()
        XCTAssertTrue(app.buttons["swappy-resize"].waitForNonExistence(timeout: 4))
        app.buttons["swappy-example"].tap()
        app.buttons["swappy-ask"].tap()
        XCTAssertTrue(app.staticTexts["25 USDC"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["swappy-apply"].exists)
        XCTAssertFalse(app.buttons["Create order"].exists)
        capture("Changed amount")
    }

    @MainActor
    func testSwappyReadOnlyToolsLeaveTheDraftAlone() {
        let app = launch()
        let ask = app.buttons["ask-swappy"]
        XCTAssertTrue(ask.waitForExistence(timeout: 6))
        if !ask.isHittable { app.swipeUp() }
        ask.tap()
        XCTAssertTrue(app.buttons["swappy-voice"].waitForExistence(timeout: 5))
        app.buttons["swappy-goal-My swap"].tap()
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
        app.buttons["swappy-goal-My swap"].tap()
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
    func testAgentAndPaperShortcutsNeverStartARunOrSelectWalletMode() throws {
        let app = launch()
        let amount = app.textFields["send-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 6))
        let initial = try XCTUnwrap(amount.value as? String)
        app.open(try XCTUnwrap(URL(string: "swapper-ios://agents")))
        XCTAssertTrue(app.buttons["agents-library"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["pilot-pause"].exists)
        capture("Dashboard shortcut")
        app.buttons["lab-close"].tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        app.open(try XCTUnwrap(URL(string: "swapper-ios://perps")))
        XCTAssertTrue(app.buttons["perp-mode-Paper"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["perp-mode-Paper"].isSelected)
        XCTAssertFalse(app.buttons["perp-wallet-sign"].exists)
        app.buttons["perp-close"].tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertEqual(amount.value as? String, initial)
    }

    @MainActor
    func testPracticeWidgetBypassesIntroInPaperModeAndIgnoresAnInterruptingMarketLink() throws {
        let app = launch(firstVisit: true)
        XCTAssertTrue(app.buttons["start-guide"].waitForExistence(timeout: 6))
        app.open(try XCTUnwrap(URL(string: "swapper-ios://perps?live=1")))
        XCTAssertTrue(app.buttons["start-guide"].exists)
        app.open(try XCTUnwrap(URL(string: "swapper-ios://perps")))
        XCTAssertTrue(app.buttons["perp-mode-Paper"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["perp-mode-Paper"].isSelected)
        XCTAssertFalse(app.buttons["perp-wallet-sign"].exists)
        XCTAssertFalse(app.buttons["perp-paper-confirm"].exists)
        // XCUIApplication.open relaunches the app. Use the OS for a warm handoff.
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "swapper-ios://market/BTC")))
        XCTAssertTrue(app.buttons["perp-mode-Paper"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["perp-mode-Paper"].isSelected)
        app.buttons["perp-close"].tap()
        XCTAssertTrue(app.textFields["send-amount"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.navigationBars["Token details"].exists)
    }

    @MainActor
    func testMarketDeepLinkOpensDetailsWithoutChangingAmount() throws {
        let app = launch()
        let amount = app.textFields["send-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        app.buttons["0.1"].tap()
        XCTAssertEqual(amount.value as? String, "0.1")
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "swapper-ios://market/SOL")))
        XCTAssertTrue(app.navigationBars["Token details"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["SOL"].exists)
        capture("Widget destination")
        app.navigationBars["Token details"].buttons["Done"].tap()
        app.buttons["Swap"].tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 4))
        XCTAssertEqual(amount.value as? String, "0.1")
    }

    @MainActor
    func testLandingControlsInLandscape() {
        let app = launch(firstVisit: true)
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["start-guide"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(app.buttons["Skip intro"].isHittable)
        capture("Landscape welcome")
        app.buttons["start-guide"].tap()
        app.buttons["Skip"].tap()
        XCTAssertTrue(app.buttons["wallet-menu"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testMarketLinkBypassesUnfinishedIntro() throws {
        let app = launch(firstVisit: true)
        XCTAssertTrue(app.buttons["start-guide"].waitForExistence(timeout: 5))
        app.open(try XCTUnwrap(URL(string: "swapper-ios://market/SOL")))
        XCTAssertTrue(app.navigationBars["Token details"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["SOL"].exists)
        XCTAssertFalse(app.buttons["start-guide"].exists)

        app.navigationBars["Token details"].buttons["Done"].tap()
        app.buttons["replay-guide"].tap()
        app.buttons["start-guide"].tap()
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "swapper-ios://market/ETH")))
        XCTAssertTrue(app.navigationBars["Token details"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["ETH"].exists)
        XCTAssertFalse(app.buttons["guide-next"].exists)
    }

    @MainActor
    func testPracticeSwapAndReturn() {
        let app = launch(firstVisit: true)
        XCTAssertTrue(app.buttons["start-guide"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Hi, I'm Swappy!"].exists)
        XCTAssertFalse(app.buttons["wallet-menu"].exists)
        capture("Welcome")
        let replay = app.buttons["Replay landing animation"]
        if replay.exists { replay.tap() }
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
        app.buttons["Skip intro"].tap()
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
    func testAppearanceSurvivesRelaunchWithoutChangingTheDraft() throws {
        let app = launch()
        let amount = app.textFields["send-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 6))
        let original = amount.value as? String
        let theme = app.buttons["theme-menu"]
        XCTAssertTrue(theme.isHittable)
        let initial = try XCTUnwrap(theme.value as? String)
        theme.tap()
        XCTAssertTrue(app.buttons["Dark"].waitForExistence(timeout: 4))
        capture("Theme menu")
        app.buttons["Dark"].tap()
        XCTAssertTrue(app.buttons["Dark"].waitForNonExistence(timeout: 4))
        XCTAssertEqual(theme.value as? String, "Dark")
        XCTAssertEqual(amount.value as? String, original)
        capture("Dark swap")
        theme.tap()
        app.buttons["Light"].tap()
        XCTAssertTrue(app.buttons["Light"].waitForNonExistence(timeout: 4))
        XCTAssertEqual(theme.value as? String, "Light")
        XCTAssertEqual(amount.value as? String, original)
        capture("Light swap")
        app.terminate()
        app.launch()
        XCTAssertTrue(theme.waitForExistence(timeout: 5))
        XCTAssertEqual(theme.value as? String, "Light")
        app.buttons["settings"].tap()
        let dark = app.buttons["appearance-dark"]
        XCTAssertTrue(dark.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["appearance-light"].isSelected)
        app.buttons["appearance-system"].tap()
        XCTAssertTrue(app.buttons["appearance-system"].isSelected)
        capture("Appearance picker")
        app.buttons["Done"].tap()
        XCTAssertTrue(dark.waitForNonExistence(timeout: 4))
        XCTAssertEqual(theme.value as? String, "System")
        theme.tap()
        app.buttons[initial].tap()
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

    #if targetEnvironment(simulator)
    @MainActor
    func testMissingWalletOffersInstallOrPairingWithoutStartingLogin() {
        let app = launch()
        app.buttons["wallet-menu"].tap()
        XCTAssertTrue(app.navigationBars["Wallets"].waitForExistence(timeout: 4))
        let relay = app.buttons["WalletConnect"].exists
        let names = relay ? ["MetaMask", "Rainbow", "Phantom", "Solflare", "Backpack", "Bifrost Wallet"] :
            ["Phantom", "Solflare", "Backpack"]
        for name in names {
            let wallet = app.buttons[name].firstMatch
            if !wallet.isHittable { app.swipeUp() }
            wallet.tap()
            let alert = app.alerts.firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 4), name)
            XCTAssertTrue(alert.staticTexts["Can't open \(name)"].exists)
            XCTAssertTrue(alert.buttons["View in App Store"].isHittable)
            XCTAssertEqual(alert.buttons["Use WalletConnect QR"].exists, ["MetaMask", "Rainbow", "Bifrost Wallet"].contains(name))
            if name == "MetaMask" { capture("External wallet alternatives") }
            alert.buttons["Cancel"].tap()
            XCTAssertFalse(app.buttons["Send email code"].exists)
            XCTAssertFalse(app.buttons["Stop waiting"].exists)
        }
    }

    @MainActor
    func testWalletConnectPreviewAndCancel() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["WALLETCONNECT_PREVIEW"] == "1")
        let app = launch()
        app.buttons["wallet-menu"].tap()
        app.buttons["MetaMask"].firstMatch.tap()
        app.alerts.buttons["Use WalletConnect QR"].tap()
        let preview = app.staticTexts["Scan in WalletConnect on another device. Keep this code private."]
        XCTAssertTrue(preview.waitForExistence(timeout: 24))
        XCTAssertFalse(app.staticTexts["QR unavailable"].exists)
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        app.buttons["Stop waiting"].tap()
        XCTAssertTrue(app.buttons["WalletConnect"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["Disconnect"].exists)

        // A canceled proposal must not block a fresh read-only request after app switching.
        app.buttons["WalletConnect"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 24))
        app.buttons["Stop waiting"].tap()
        XCTAssertTrue(app.buttons["MetaMask"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["Disconnect"].exists)
    }
    #endif

    @MainActor
    func testPrivyIsDiscoverableWithoutStartingSignIn() {
        let app = launch()
        app.buttons["wallet-menu"].tap()
        let title = app.staticTexts["privy-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(title.isHittable)
        let start = app.buttons["Continue with Privy"]
        if start.exists {
            XCTAssertTrue(start.isHittable)
        } else {
            XCTAssertTrue(app.staticTexts["privy-unavailable"].isHittable)
        }
        XCTAssertFalse(app.buttons["Send email code"].exists)
        XCTAssertFalse(app.buttons["Send with Privy"].exists)
        capture("Privy wallet")
    }

    #if targetEnvironment(simulator)
    @MainActor
    func testConfiguredPrivyOpensEmailFormWithoutSendingCode() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PRIVY_FORM"] == "1",
                          "Requires a configured, signed-out simulator")
        let app = launch()
        app.buttons["wallet-menu"].tap()
        let start = app.buttons["Continue with Privy"]
        XCTAssertTrue(start.waitForExistence(timeout: 5), "Build with both public Privy IDs")
        XCTAssertFalse(app.buttons["privy-setup"].exists)
        start.tap()
        let send = app.buttons["Send email code"]
        XCTAssertTrue(send.waitForExistence(timeout: 20))
        XCTAssertFalse(send.isEnabled)
        XCTAssertFalse(app.buttons["Verify and connect"].exists)
        capture("Privy email form")
        app.buttons["Back to wallets"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["Sign out of Privy"].exists)
    }
    #endif

    @MainActor
    func testLocalPrivySetupRequiresAPublicClientAndDoesNotStartLogin() throws {
        let app = launch()
        app.buttons["wallet-menu"].tap()
        XCTAssertTrue(app.navigationBars["Wallets"].waitForExistence(timeout: 4))
        let setup = app.buttons["privy-setup"]
        try XCTSkipUnless(setup.exists, "Local build with just a public Privy App ID required")
        setup.tap()
        let input = app.textFields["privy-client-id"]
        XCTAssertTrue(input.waitForExistence(timeout: 4))
        let use = app.buttons["privy-use-client"]
        input.tap()
        input.typeText("not an id")
        XCTAssertFalse(use.isEnabled)
        input.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 9) + "client-swapper-ui-test")
        XCTAssertTrue(use.isEnabled)
        use.tap()
        XCTAssertTrue(app.buttons["Continue with Privy"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["Send email code"].exists)
        capture("Privy ready for sign-in")
        app.terminate()
        app.launch()
        app.buttons["wallet-menu"].tap()
        XCTAssertTrue(setup.waitForExistence(timeout: 4), "An unverified client must not persist")
    }

    @MainActor
    func testWalletSheetAndAssetSelection() {
        let app = launch()
        app.buttons["wallet-menu"].tap()
        XCTAssertTrue(app.navigationBars["Wallets"].waitForExistence(timeout: 4))
        capture("Wallets")
        if app.buttons["Continue with Privy"].exists {
            XCTAssertTrue(app.buttons["Continue with Privy"].isHittable)
            XCTAssertFalse(app.buttons["Send with Privy"].exists)
        }
        if app.buttons["Existing Reown Wallet"].exists {
            app.buttons["Existing Reown Wallet"].tap()
        }
        if app.buttons["WalletConnect"].exists {
            for title in ["Continue with Apple", "Continue with Google", "Continue with email", "MetaMask", "Rainbow"] {
                XCTAssertTrue(app.buttons[title].exists, "Missing option: \(title)")
            }
        }
        #if targetEnvironment(simulator)
        app.buttons["Coinbase Wallet"].firstMatch.tap()
        XCTAssertTrue(app.alerts.staticTexts["Can't open Coinbase Wallet"].waitForExistence(timeout: 4))
        app.alerts.buttons["Cancel"].tap()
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
