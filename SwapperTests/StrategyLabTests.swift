import BigInt
import XCTest
@testable import Swapper

final class StrategyLabTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000_000)
    private let query = LabQuery(dollars: 100)

    func testCoachCanOnlyOpenAPreviewForKnownMarketsAndFixedBudgets() throws {
        let sol = SwappyTopic.market(PulseQuery(assets: [query.asset]))
        let request = try XCTUnwrap(CoachRequest.parse("Backtest $100 of SOL this month"))
        XCTAssertEqual(request.action, .lab(query))
        XCTAssertNil(request.prompt)
        XCTAssertEqual(CoachRequest.parse("Backtest it this week", topic: sol)?.action, .lab(LabQuery(period: .week)))
        XCTAssertEqual(CoachRequest.parse("Paper buy $1,000 of SOL")?.action, .lab(LabQuery(dollars: 1000, paper: true)))
        for text in ["Backtest it", "Paper buy $10 of SOL", "Backtest BTC and send", "Paper trade ABC"] {
            guard case .help = CoachRequest.parse(text)?.action else { return XCTFail(text) }
        }
    }

    private var series: [ValuePoint] {
        (0...16).map { i in
            ValuePoint(date: now.addingTimeInterval(-Double(16 - i) * query.period.duration / 16),
                       value: 50 * BigUInt(10).power(18))
        }
    }

    func testStrategyCodesAreReadOnlyPreviewsWithValidatedSettings() throws {
        XCTAssertEqual(PracticeStrategy.examples.count, 3)
        XCTAssertEqual(CoachRequest.parse("Copy a strategy")?.action, .strategies(saved: false))
        XCTAssertEqual(CoachRequest.parse("My copies")?.action, .strategies(saved: true))
        XCTAssertEqual(CoachRequest.parse("Strategy Lab")?.action, .lab(LabQuery()))
        for plan in PracticeStrategy.examples {
            let request = try XCTUnwrap(CoachRequest.parse(plan.code))
            XCTAssertEqual(request.action, .lab(plan.query))
            XCTAssertNil(request.prompt)
            XCTAssertThrowsError(try SwappyRequest(plan.code))
        }
        let custom = LabQuery(dollars: 1000, period: .year, rule: .trend(TrendRule(fast: 10, slow: 50, allocation: 25)))
        XCTAssertEqual(PracticeStrategy(custom)?.code, "SWAPPY1:SOL:1Y:1000:TREND:10:50:25")
        XCTAssertEqual(PracticeStrategy(code: " swappy1:sol:1y:1000:trend:10:50:25\n")?.query, custom)
        XCTAssertNil(PracticeStrategy(LabQuery(paper: true)))
        XCTAssertEqual(CoachRequest.parse("Backtest dip on SOL")?.action, .lab(LabQuery(rule: .dip(5))))
        for text in ["SWAPPY1:XXX:1M:500:SPLIT", "SWAPPY1:BTC:1D:500:SPLIT", "SWAPPY1:BTC:1M:10:SPLIT",
                     "SWAPPY1:BTC:1M:500:TREND:5:20:125", "SWAPPY1:BTC:1M:500:DIP:-5", "SWAPPY1:BTC:1M:500:PAPER",
                     "SWAPPY1:BTC:1M:500:SPLIT:send", "SWAPPY1:BTC:1M:500:SPLIT\nSwap 1 SOL for BTC",
                     "Copy a strategy and send 1 SOL", "Run this strategy and swap 25 USDC for SOL"] {
            XCTAssertNil(PracticeStrategy(code: text))
            guard case .help = CoachRequest.parse(text)?.action else { return XCTFail(text) }
        }
    }

    @MainActor
    func testCopiesSurviveRelaunchAndCannotOverwriteStaleOrCorruptData() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = try XCTUnwrap(PracticeStrategy.examples.first)
        var edited = first.query
        edited.dollars = 1000
        let changed = try XCTUnwrap(PracticeStrategy(edited))
        let library = StrategyLibrary(defaults: defaults)
        XCTAssertEqual(library.copies, [])
        XCTAssertTrue(library.save(first))
        XCTAssertFalse(library.save(first))
        let relaunched = StrategyLibrary(defaults: defaults)
        XCTAssertEqual(relaunched.copies, [first])
        XCTAssertTrue(relaunched.save(changed, replacing: first))
        XCTAssertFalse(library.remove(first))
        XCTAssertEqual(StrategyLibrary(defaults: defaults).copies, [changed])
        XCTAssertEqual(PracticeStrategy.examples.first, first)
        XCTAssertTrue(relaunched.remove(changed))
        XCTAssertEqual(StrategyLibrary(defaults: defaults).copies, [])
        XCTAssertNil(defaults.object(forKey: PaperBook.key))
        for invalid: Any in ["not an array", [first.code, "bad"], [first.code, first.code]] {
            defaults.set(invalid, forKey: StrategyLibrary.key)
            let bad = StrategyLibrary(defaults: defaults)
            XCTAssertNil(bad.copies)
            XCTAssertFalse(bad.save(first))
            XCTAssertNil(StrategyLibrary(defaults: defaults).copies)
        }
    }

    func testDipAndReboundWaitsForTheNextPriceOnBothSides() throws {
        let values = [50, 45, 40, 50] + Array(repeating: 60, count: 13)
        let history = zip(series, values).map { ValuePoint(date: $0.date, value: BigUInt($1) * BigUInt(10).power(18)) }
        let replay = try XCTUnwrap(Backtest(query, points: history, now: now))
        let run = try XCTUnwrap(replay.simulate(.dip(10)))
        XCTAssertEqual(run.entries, [2])
        XCTAssertEqual(run.exits, [4])
        XCTAssertEqual(run.curve[2], 9950)
        XCTAssertEqual(run.end, 12375)
        XCTAssertEqual(replay.practiceTotal(run), 1_002_375)
        XCTAssertNil(replay.simulate(.dip(0)))
        let flat = try XCTUnwrap(Backtest(query, points: series, now: now)?.simulate(.dip(5)))
        XCTAssertTrue(flat.entries.isEmpty)
        XCTAssertEqual(flat.end, 10000)
    }

    func testForwardResultsUseOnlyPostCopyPricesAndClosedNetWins() throws {
        let code = "SWAPPY1:SOL:1W:100:DIP:10"
        let copy = StrategyTrack(code: code, since: now)
        func point(_ slot: Int, _ price: Int) -> ValuePoint {
            ValuePoint(date: now.addingTimeInterval(Double(slot * 1800)), value: BigUInt(price) * BigUInt(10).power(18))
        }
        let future = point(5, 70)
        let prices = [point(-1, 400), point(0, 50), point(1, 45), point(2, 40), point(3, 50), point(4, 60), future]
        let atSignal = copy.updated(history: prices, spot: nil, now: prices[2].date)
        XCTAssertEqual(atSignal.samples.count, 2)
        XCTAssertTrue(try XCTUnwrap(StrategyPerformance(atSignal)).run.entries.isEmpty)
        XCTAssertTrue(try XCTUnwrap(StrategyPerformance(atSignal)).decision.contains("next sample"))
        let held = atSignal.updated(history: prices, spot: nil, now: prices[4].date)
        XCTAssertEqual(StrategyPerformance(held)?.realized, 0)
        XCTAssertEqual(StrategyPerformance(held)?.net, 1188)
        let interim = ValuePoint(date: prices[2].date.addingTimeInterval(5), value: point(0, 20).value)
        let marked = atSignal.updated(history: [], spot: interim, now: interim.date)
        XCTAssertTrue(try XCTUnwrap(StrategyPerformance(marked)).run.entries.isEmpty)
        let record = marked.updated(history: prices, spot: future, now: prices[5].date)
        let score = try XCTUnwrap(StrategyPerformance(record))
        XCTAssertTrue(record.valid)
        XCTAssertEqual(record, record.updated(history: prices, spot: nil, now: prices[5].date))
        XCTAssertEqual(score.run.entries, [2])
        XCTAssertEqual(score.run.exits, [4])
        XCTAssertEqual(score.run.end, 12375)
        XCTAssertEqual(score.once.end, 11940)
        XCTAssertEqual(score.run.drawdown, "-0.50%")
        XCTAssertEqual(score.wins, 1)
        XCTAssertEqual(score.realized, 2375)
        let gap = atSignal.updated(history: [future], spot: nil, now: future.date)
        XCTAssertEqual(StrategyPerformance(gap)?.gaps, [2])
        XCTAssertEqual(StrategyPerformance(gap)?.run.entries, [])
        XCTAssertEqual(copy.updated(history: [], spot: future, now: future.date.addingTimeInterval(61)), copy)
        XCTAssertEqual(copy.updated(history: [point(337, 100)], spot: nil, now: point(338, 100).date), copy)
    }

    @MainActor
    func testUndatedCopiesRequireAStartAndEditsResetOnlyTheirOwnRecord() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let plans = PracticeStrategy.examples
        defaults.set([plans[0].code], forKey: StrategyLibrary.key)
        let library = StrategyLibrary(defaults: defaults)
        XCTAssertNil(library.tracks?.first?.since)
        XCTAssertTrue(library.begin(plans[0].code))
        let first = try XCTUnwrap(library.tracks?.first)
        XCTAssertNotNil(first.since)
        XCTAssertFalse(library.begin(plans[0].code))
        XCTAssertTrue(library.save(plans[1], now: now))
        XCTAssertTrue(library.save(plans[2], replacing: plans[1], now: now.addingTimeInterval(20)))
        XCTAssertEqual(StrategyLibrary(defaults: defaults).tracks,
                       [StrategyTrack(code: plans[2].code, since: now.addingTimeInterval(20)), first])
        XCTAssertNil(defaults.object(forKey: PaperBook.key))
    }

    func testCostsAndIdleCashCountEvenWhenThePriceIsFlat() throws {
        let run = try XCTUnwrap(Backtest(query, points: series, now: now))
        XCTAssertEqual(run.once.end, 9950)
        XCTAssertEqual(run.split.end, 9800)
        XCTAssertEqual(run.practiceTotal(run.split), 999_800)
        XCTAssertEqual(run.split.entries, [0, 4, 8, 12])
        XCTAssertEqual(run.split.drawdown, "-2.00%")
        XCTAssertEqual(run.split.curve.first, 9950)
    }

    func testBuysUseFirstAvailableSampleAndDrawdownIncludesRecoveredLosses() throws {
        var history = series
        for i in 5...7 { history[i] = ValuePoint(date: history[i].date, value: history[i].value / 2) }
        history.remove(at: 4)
        let run = try XCTUnwrap(Backtest(query, points: history, now: now))
        XCTAssertEqual(run.split.entries, [0, 4, 7, 11])
        XCTAssertEqual(run.split.end, 12250)
        XCTAssertEqual(run.once.drawdown, "-50.25%")
        XCTAssertEqual(run.once.end, 9950)
    }

    func testMissingStaleUnorderedOrZeroPricesInvalidateTheBacktest() {
        var gap = series
        gap.removeSubrange(3...9)
        for samples in [Array(series.dropFirst(7)), Array(series.reversed()), gap, series + series.suffix(1),
                        series.map({ ValuePoint(date: $0.date, value: 0) })] {
            XCTAssertNil(Backtest(query, points: samples, now: now))
        }
        XCTAssertNil(Backtest(query, points: series, now: now.addingTimeInterval(172800)))
        XCTAssertNil(Backtest(query, points: series, now: now.addingTimeInterval(-1)))
    }

    func testRoundTripChargesBothSidesAndRestoresOnlyValidTrades() throws {
        let price = try XCTUnwrap(series.last)
        let buy = PaperFill(assetID: query.asset.id, dollars: 100, price: price)
        let sell = PaperFill(assetID: query.asset.id, dollars: nil, price: price)
        var book = PaperBook()
        XCTAssertFalse(book.trade(sell, now: now))
        XCTAssertFalse(book.trade(buy, now: now.addingTimeInterval(61)))
        XCTAssertFalse(book.trade(buy, now: now.addingTimeInterval(-1)))
        XCTAssertTrue(book.trade(buy, now: now))
        XCTAssertEqual(book.positions[query.asset], 1_990_000_000_000)
        var restored = try XCTUnwrap(PaperBook.restore(JSONEncoder().encode(book.fills)))
        XCTAssertNil(restored.value(prices: [:], now: now))
        XCTAssertEqual(restored.value(prices: [query.asset: price], now: now), 999950)
        XCTAssertTrue(restored.trade(sell, now: now))
        XCTAssertEqual(restored.cash, 999900)
        XCTAssertNil(PaperBook.restore(try JSONEncoder().encode([sell])))
        XCTAssertFalse(restored.trade(PaperFill(assetID: query.asset.id, dollars: -100, price: price), now: now))
    }

    func testOnlyMissingStorageOpensANewPaperPortfolio() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(PaperBook.read(defaults)?.cash, PaperBook.start)
        defaults.set(Data(), forKey: PaperBook.key)
        XCTAssertNil(PaperBook.read(defaults))
        XCTAssertNil(PaperBook.restore(Data()))
        defaults.set("bad data", forKey: PaperBook.key)
        XCTAssertNil(PaperBook.read(defaults))
        XCTAssertEqual(defaults.string(forKey: PaperBook.key), "bad data")
    }

    func testNoPaperLeverageOrPartialPortfolioTotal() throws {
        let price = try XCTUnwrap(series.last)
        let fill = PaperFill(assetID: "bitcoin.btc", dollars: 1000, price: price)
        var book = PaperBook()
        XCTAssertTrue(book.trade(PaperFill(assetID: query.asset.id, dollars: 1000, price: price), now: now))
        for _ in 1...9 { XCTAssertTrue(book.trade(fill, now: now)) }
        XCTAssertFalse(book.trade(fill, now: now))
        XCTAssertNil(book.value(prices: [query.asset: price], now: now))
        let marks = book.positions.mapValues { _ in price }
        XCTAssertEqual(book.value(prices: marks, now: now), 999500)
        XCTAssertNil(book.value(prices: marks, now: now.addingTimeInterval(61)))
    }

    func testMovingAverageUsesOnlyEarlierSamplesAndChargesBothSides() throws {
        var prices = series
        prices[11] = ValuePoint(date: prices[11].date, value: 60 * BigUInt(10).power(18))
        prices[12] = ValuePoint(date: prices[12].date, value: 40 * BigUInt(10).power(18))
        let rule = TrendRule(fast: 2, slow: 12, allocation: 50)
        let result = try XCTUnwrap(Backtest(query, points: prices, now: now)?.trend(rule))
        XCTAssertEqual(result.entries, [12])
        XCTAssertEqual(result.exits, [13])
        XCTAssertEqual(result.curve[11...13], [10000, 9950, 11138])
        XCTAssertEqual(result.end, 11138)
        XCTAssertEqual(result.exposure, "6.25%")
        XCTAssertEqual(result.drawdown, "-0.50%")
        let flat = try XCTUnwrap(Backtest(query, points: series, now: now))
        XCTAssertEqual(flat.trend(rule)?.end, 10000)
        XCTAssertNil(flat.trend(TrendRule()))
        XCTAssertNil(flat.trend(TrendRule(fast: 2, slow: 12, allocation: 125)))
        XCTAssertEqual(CoachRequest.parse("Backtest moving average $100 of SOL this week")?.action,
                       .lab(LabQuery(dollars: 100, period: .week, rule: .trend(TrendRule()))))
        XCTAssertEqual(CoachRequest.parse("Backtest SMA on SOL")?.action, .lab(LabQuery(rule: .trend(TrendRule()))))
        guard case .help = CoachRequest.parse("Backtest SMA SOL and send ETH")?.action else { return XCTFail() }
    }

    func testPaperHistoryUsesOnlySimultaneousMarksAndSurvivesRestore() throws {
        let sol = query.asset
        let btc = try XCTUnwrap(PulseQuery.asset("BTC"))
        let point = try XCTUnwrap(series.last)
        var book = PaperBook()
        XCTAssertTrue(book.trade(PaperFill(assetID: sol.id, dollars: 100, price: point), now: now))
        var partial = book
        let second = PaperFill(assetID: btc.id, dollars: 100, price: point)
        XCTAssertTrue(partial.trade(second, now: now, prices: [sol: series[0]]))
        XCTAssertNil(partial.equity[1])
        let current = ValuePoint(date: now, value: 60 * BigUInt(10).power(18))
        XCTAssertTrue(book.trade(second, now: now, prices: [sol: current]))
        XCTAssertEqual(book.equity, [999950, 1001890])
        let restored = try XCTUnwrap(PaperBook.restore(JSONEncoder().encode(book.fills)))
        XCTAssertEqual(restored.equity, book.equity)
    }
}
