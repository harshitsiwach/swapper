import XCTest
@testable import Swapper

final class SwappyCoachTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func point(_ price: String, _ hoursAgo: Int) -> ValuePoint {
        ValuePoint(date: now.addingTimeInterval(TimeInterval(-hoursAgo * 3600)), value: MarketSnapshot.scaled(price)!)
    }

    func testMarketContextAndOnDeviceRoutingCannotChangeToolOrChooseAssets() async throws {
        let sol = try XCTUnwrap(PulseQuery.asset("SOL"))
        let btc = try XCTUnwrap(PulseQuery.asset("BTC"))
        let topic = SwappyTopic.market(PulseQuery(assets: [sol], period: .week))
        let request = try XCTUnwrap(CoachRequest.parse("Compare it with Bitcoin?", topic: topic))
        let comparison = PulseQuery(assets: [sol, btc], period: .week)
        XCTAssertEqual(request.action, .pulse(comparison))
        XCTAssertEqual(request.focused("dip"), .pulse(PulseQuery(assets: [sol, btc], period: .week, lens: .dip)))
        XCTAssertNil(request.focused("gas"))
        XCTAssertNil(request.focused("swap"))
        XCTAssertEqual(CoachRequest.parse("What was its range today?", topic: topic)?.action,
                       .pulse(PulseQuery(assets: [sol], lens: .range)))
        XCTAssertEqual(CoachRequest.parse("What was the biggest dip?", topic: .market(comparison))?.action,
                       .pulse(PulseQuery(assets: [sol, btc], period: .week, lens: .dip)))
        let lesson = try XCTUnwrap(CoachRequest.parse("Teach me about gas"))
        XCTAssertNil(lesson.focused("move"))
        let result = try await Swappy.coach(lesson)
        XCTAssertEqual(result.action, .practice(.gas))
        for text in ["How is DOGE doing?", "Show BTC and send 1 SOL", "Sell it", "Swap 100 USDC on Base to SOL on Solana",
                     "Explain my quote", "What is my ETH balance?", "How is SOL tomorrow?"] {
            XCTAssertNil(CoachRequest.parse(text, topic: topic), text)
        }
    }

    func testAlertsHaveExactTargetsAndNeverGoToTheModel() throws {
        let sol = try XCTUnwrap(PulseQuery.asset("SOL"))
        let eth = try XCTUnwrap(PulseQuery.asset("ETH"))
        let topic = SwappyTopic.market(PulseQuery(assets: [sol]))
        let alert = try XCTUnwrap(CoachRequest.parse("Alert me when it falls below $50.123456789012345678", topic: topic))
        XCTAssertEqual(alert.action, .price(sol, .below, "50.123456789012345678"))
        XCTAssertNil(alert.prompt)
        XCTAssertEqual(CoachRequest.parse("Notify me if Ethereum rises above $2,000.50")?.action, .price(eth, .above, "2000.5"))
        XCTAssertEqual(CoachRequest.parse("Set an alert when SOL is above 80 USD")?.action, .price(sol, .above, "80"))
        XCTAssertEqual(CoachRequest.parse("Alert me when Base gas is below 0.000000123 gwei")?.action,
                       .gas(FeeNetwork(id: "base"), "0.000000123"))
        for text in ["Alert me when it drops below $20", "Bitcoin gas below 1.5 sat/vB", "Base gas below 1 sat/vB",
                     "BTC above $1e2", "SOL above $0", "BTC below $2,50", "SOL below 3 ETH", "Ethereum gas above 1 gwei",
                     "ETH above $2 and sign", "SOL below 1.1234567890123456789", "SOL falls above 40"] {
            guard case .help = CoachRequest.parse(text)?.action else { return XCTFail(text) }
        }
    }

    func testFollowUpOnlyChangesAmountInValidatedDraft() throws {
        let draft = try SwappyRequest(SwappyRequest.example).fallback()
        let topic = SwappyTopic.draft(draft)
        XCTAssertEqual(CoachRequest.parse("Make it 25.000001", topic: topic)?.action,
                       .resize(SwapDraft(from: draft.from, to: draft.to, amount: "25.000001")))
        guard case .help = CoachRequest.parse("Make it 25.0000001", topic: topic)?.action else { return XCTFail() }
        guard case .help = CoachRequest.parse("Make it 25")?.action else { return XCTFail() }
        XCTAssertNil(CoachRequest.parse("Make it 25 and send it", topic: topic))
        let btc = try SwappyRequest("Swap 0.002 BTC on Bitcoin to SOL on Solana").fallback()
        XCTAssertEqual(SwappyTopic.draft(btc).example, "Make it 0.001")
    }

    func testExplicitPeriodAndMetricTakePrecedenceOverContextAndModel() throws {
        let sol = try XCTUnwrap(PulseQuery.asset("SOL"))
        let eth = try XCTUnwrap(PulseQuery.asset("ETH"))
        let topic = SwappyTopic.market(PulseQuery(assets: [sol], period: .week, lens: .dip))
        let query = try XCTUnwrap(CoachRequest.parse("What was its range over 24 hours?", topic: topic))
        XCTAssertEqual(query.action, .pulse(PulseQuery(assets: [sol], lens: .range)))
        XCTAssertNil(query.focused("move"))
        XCTAssertEqual(CoachRequest.parse("How much is ETH worth in USD right now?", topic: topic)?.action,
                       .pulse(PulseQuery(assets: [eth])))
        XCTAssertEqual(CoachRequest.parse("Compare SOL and ETH over 7 days")?.action,
                       .pulse(PulseQuery(assets: [sol, eth], period: .week)))
    }

    func testWhatIfOnlyOpensTheOfflineExerciseForSupportedScenarios() throws {
        let sol = SwappyTopic.market(PulseQuery(assets: [try XCTUnwrap(PulseQuery.asset("SOL"))]))
        let eth = SwappyTopic.market(PulseQuery(assets: [try XCTUnwrap(PulseQuery.asset("ETH"))]))
        let request = try XCTUnwrap(CoachRequest.parse("What if it drops 10%?", topic: sol))
        XCTAssertEqual(request.action, .practice(.costs, trade: PracticeTrade(move: -10)))
        XCTAssertNil(request.prompt)
        XCTAssertEqual(CoachRequest.parse("What happens if SOL goes up by 10 percent?")?.action, .practice(.costs, trade: PracticeTrade(move: 10)))
        XCTAssertEqual(CoachRequest.parse("Practice swapping 25 USDC on Base to SOL on Solana")?.action,
                       .practice(.costs, trade: PracticeTrade(size: 25)))
        for text in ["What if it drops 10%?", "What if ETH falls 10%?", "Practice 900 USDC", "Simulate 25 USDC then send"] {
            guard case .help = CoachRequest.parse(text, topic: eth)?.action else { return XCTFail(text) }
        }
    }

    func testPricePreviewWarnsAtAnExactTargetWithoutClaimingAnEarlierCheck() throws {
        let pair = MarketPair(fromId: "solana.sol", toId: nil)
        let prices = MarketSnapshot(rates: ["USD": "1", "SOL": "0.008"], checkedAt: now)
        let rate = try XCTUnwrap(prices.rate(pair))
        let draft = PriceAlert(id: UUID(), pair: pair, direction: .below, target: "125", createdAt: now.addingTimeInterval(1))
        XCTAssertTrue(draft.meetsTarget(rate))
        XCTAssertFalse(draft.matches(prices))
        let lower = PriceAlert(id: UUID(), pair: pair, direction: .below, target: "124.999999999999999999")
        XCTAssertFalse(lower.meetsTarget(rate))
    }

    func testPracticeIncludesRouteAndSeparateWalletFees() {
        XCTAssertEqual(PracticeTrade().netCents, -150)
        XCTAssertEqual(PracticeTrade().received, "1.98")
        XCTAssertEqual(PracticeTrade(move: -10).netCents, -1_140)
        XCTAssertEqual(PracticeTrade(size: 25, move: 10).netCents, 90)
        XCTAssertEqual(PracticeTrade().breakEven, "1.52%")
        XCTAssertEqual(PracticeTrade(size: 25).breakEven, "6.25%")
    }

    func testPulseDistinguishesRecoveryFromPeakToLaterTrough() throws {
        let asset = try XCTUnwrap(PulseQuery.asset("Solana"))
        let points = [point("100", 24), point("80", 14), point("160", 12), point("120", 1)]
        let reading = try XCTUnwrap(PulseReading(asset: asset, history: points, current: point("150", 0), period: .day, now: now))
        XCTAssertEqual(reading.value(.move), "+50.00%")
        XCTAssertEqual(reading.value(.dip), "25.00%")
        XCTAssertEqual(reading.value(.range), "80.00%")
        XCTAssertEqual(reading.low.price, "$80.00")
        XCTAssertEqual(reading.high.price, "$160.00")
        XCTAssertNil(PulseReading(asset: asset, history: points, current: point("150", 0), period: .week, now: now))
        XCTAssertNil(PulseReading(asset: asset, history: points, current: point("150", 0), period: .day, now: now.addingTimeInterval(91)))
        XCTAssertNil(PulseReading(asset: asset, history: points, current: point("150", -1), period: .day, now: now))
    }

    func testPulseDoesNotRankPartialDataOrCompareAbsolutePrices() throws {
        let query = PulseQuery(assets: [try XCTUnwrap(PulseQuery.asset("btc")), try XCTUnwrap(PulseQuery.asset("eth"))])
        let btc = try XCTUnwrap(PulseReading(asset: query.assets[0], history: [point("50000", 24), point("51000", 1)],
                                             current: point("49000", 0), period: .day, now: now))
        let eth = try XCTUnwrap(PulseReading(asset: query.assets[1], history: [point("2000", 24), point("1800", 1)],
                                             current: point("2050", 0), period: .day, now: now))
        XCTAssertTrue(PulseReading.summary(query, readings: [btc]).contains("No comparison"))
        XCTAssertEqual(PulseReading.summary(query, readings: [btc, eth]), "ETH had the higher return: +2.50% vs -2.00% for BTC.")
        for asset in PulseQuery.supported {
            let example = try XCTUnwrap(PulseQuery(assets: [asset]).example)
            XCTAssertEqual(try SwappyRequest(example).fallback().to, asset)
        }
    }
}
