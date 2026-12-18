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

    func testCostsAndIdleCashCountEvenWhenThePriceIsFlat() throws {
        let run = try XCTUnwrap(Backtest(query, points: series, now: now))
        XCTAssertEqual(run.once.end, 9950)
        XCTAssertEqual(run.split.end, 9800)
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
}
