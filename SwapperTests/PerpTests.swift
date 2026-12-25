import BigInt
import XCTest
@testable import Swapper

final class PerpTests: XCTestCase {
    private let start = 1_767_268_790_000

    @MainActor
    func testBundledArtworkUsesExactContractNames() {
        for symbol in perpWalletCoins + ["HYPE", "0G", "2Z", "LINK", "kPEPE", "kSHIB"] {
            XCTAssertNotNil(PerpCoin.icons[symbol], symbol)
        }
        XCTAssertNil(PerpCoin.icons["KPEPE"])
        XCTAssertNil(PerpCoin.icons["NEWCOIN"])
    }

    func testPublicMarketAndCandlesOnly() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_PERPS"] == "1")
        let feed = Hyperliquid()
        let snapshot = try await feed.snapshot(.mainnet, coin: "BTC")
        try snapshot.check(perpNow())
        for name in perpWalletCoins { XCTAssertNotNil(snapshot.markets[name]) }
        let plan = PilotPlan(coin: "SOL", rule: .dip(5), period: .week)
        let market = try XCTUnwrap(snapshot.markets[plan.coin])
        let report = try await plan.replay(market, feed: feed)
        XCTAssertGreaterThanOrEqual(report.end, 0)
    }

    func testCoachCanOnlyNavigateToSimulationModes() {
        XCTAssertEqual(PerpMode.destination("Open Hyperliquid perps"), .paper)
        XCTAssertEqual(PerpMode.destination(" SWAPPY AUTOPILOT  "), .autopilot)
        for phrase in ["autopilot; swap 1 ETH", "open live perps", "sign in", "open testnet", "short BTC", "perps\nsign"] {
            XCTAssertNil(PerpMode.destination(phrase))
        }
    }

    @MainActor
    func testSeparateHistoriesCannotBeOverwrittenByAStaleSceneOrUnreadableFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = PerpFiles(directory: root)
        XCTAssertFalse(files.hasHistory)
        let quote = try tick(100).ticket(PerpInput(), now: start)
        var book = VirtualBook()
        try book.fill(quote, now: start)
        let original = try JSONEncoder().encode(book)
        try files.write(VirtualBook.key, previous: nil, data: original)
        let stale = PerpDesk(mode: .paper, files: files, feed: Hyperliquid())
        XCTAssertEqual(stale.book, book)
        let pilot = PerpDesk(mode: .autopilot, files: files, feed: Hyperliquid())
        XCTAssertNil(pilot.pilot)
        XCTAssertTrue(pilot.book.positions.isEmpty)
        book.note(start + 1, "Newer observation")
        let next = try JSONEncoder().encode(book)
        try files.write(VirtualBook.key, previous: original, data: next)
        stale.reset()
        XCTAssertNotNil(stale.storageError)
        XCTAssertEqual(try files.read(VirtualBook.key), next)
        let damaged = Data("invalid".utf8)
        try files.write(VirtualBook.key, previous: next, data: damaged)
        XCTAssertTrue(files.hasHistory, "An unreadable ledger still counts as a return visit")
        let reopened = PerpDesk(mode: .paper, files: files, feed: Hyperliquid())
        XCTAssertNotNil(reopened.storageError)
        reopened.reset()
        XCTAssertEqual(try files.read(VirtualBook.key), damaged)
    }

    private func tick(_ value: Int, _ seconds: Int = 0) -> PerpSnapshot {
        let t = start + seconds * 1000, mark = BigInt(value) * perpScale
        let market = PerpMarket(net: .mainnet, coin: "SOL", id: 5, decimals: 2, maxLeverage: 20, nextTier: nil,
                                checked: t, mark: mark, oracle: mark, previous: mark, funding: perpScale / 10_000,
                                volume: 0, interest: perpScale)
        let depth = PerpDepth(net: .mainnet, coin: "SOL", time: t,
                              bids: [.init(price: mark - perpScale / 100, size: 100 * perpScale)],
                              asks: [.init(price: mark + perpScale / 100, size: 100 * perpScale)])
        return PerpSnapshot(markets: ["SOL": market], row: market, depth: depth)
    }

    func testOriginalIdTickDepthAndFeeMatchWeb() throws {
        XCTAssertEqual(try perpUnits("58.963").perpPrice, "$58.963")
        XCTAssertEqual(try perpUnits("58.964").perpPrice, "$58.964")
        let meta = """
        [{"collateralToken":0,"universe":[{"name":"OLD","isDelisted":true},
        {"name":"SOL","szDecimals":2,"maxLeverage":20,"marginTableId":20}]},[null,
        {"markPx":"100","midPx":"100","prevDayPx":"96","oraclePx":"100","funding":"0.0001",
        "openInterest":"1000","dayNtlVlm":"1000000"}]]
        """
        let raw = Data("""
        {"coin":"SOL","time":\(start),"levels":[[{"px":"99.99","sz":"100"}],
        [{"px":"100.01","sz":"1"},{"px":"100.02","sz":"100"}]]}
        """.utf8)
        let rows = try PerpMarket.parse(Data(meta.utf8), net: .mainnet, checked: start)
        let depth = try PerpDepth.parse(raw, coin: "SOL", net: .mainnet, now: start)
        let s = PerpSnapshot(markets: rows, row: try XCTUnwrap(rows["SOL"]), depth: depth)
        let q = try s.ticket(PerpInput(), now: start)
        XCTAssertEqual(q.row.id, 1)
        XCTAssertEqual(q.size.perpString, "1.99")
        XCTAssertEqual(q.notional.perpString, "199.0298")
        XCTAssertEqual(q.fee.perpString, "0.08956341")
        XCTAssertThrowsError(try PerpDepth.parse(raw, coin: "BTC", net: .mainnet, now: start))
        XCTAssertThrowsError(try s.ticket(PerpInput(), now: start + perpAge))
        XCTAssertThrowsError(try q.reprice(tick(102, 1), now: start + 1000))
        for bad in ["1e2", "10.005", "0", "1000.01", "100\n"] {
            XCTAssertThrowsError(try s.ticket(PerpInput(margin: bad), now: start))
        }
        for (price, decimals, buy, sell) in [("123456", 5, "124073", "122839"), ("0.123456", 1, "0.12407", "0.12284"),
                                             ("65.4321", 5, "65.7", "65.2")] {
            let row = try PerpMarket(net: .mainnet, coin: "SOL", id: 3, decimals: decimals, maxLeverage: 20, nextTier: nil,
                                     checked: start, mark: perpUnits(price), oracle: 1, previous: 1, funding: 0, volume: 0, interest: 0)
            XCTAssertEqual(row.limit(buy: true).perpString, buy)
            XCTAssertEqual(row.limit(buy: false).perpString, sell)
        }
    }

    func testFundingOnlyOnObservedHoursAndIsolatedLiquidation() throws {
        let initial = VirtualBook()
        var book = initial
        let q = try tick(100).ticket(PerpInput(), now: start)
        try book.fill(q, now: start)
        XCTAssertThrowsError(try book.fill(q, now: start))
        let time = start + 15_000, next = tick(110, 15)
        book.settle(next.markets, now: time)
        book.settle(next.markets, now: time)
        let position = try XCTUnwrap(book.positions.first)
        XCTAssertEqual(position.funding.perpString, "-0.02189")
        let close = try position.close(next, now: time)
        try book.fill(close, now: time)
        XCTAssertEqual(book.cash, initial.cash - q.fee - close.fee + position.pnl(close.price) + position.funding)
        XCTAssertTrue(book.positions.isEmpty)
        var short = initial
        try short.fill(tick(100).ticket(PerpInput(side: .short), now: start), now: start)
        let cash = short.cash
        var later = short
        later.settle(tick(110, 40).markets, now: start + 40_000)
        XCTAssertEqual(later.positions.first?.funding, 0)
        short.settle(next.markets, now: time)
        XCTAssertEqual(short.positions.first?.funding.perpString, "0.022")
        short.settle(tick(190, 25).markets, now: start + 25_000)
        XCTAssertEqual(short.cash, cash)
        XCTAssertTrue(short.positions.isEmpty)
        XCTAssertTrue(short.log[0].text.contains("liquidated"))
    }

    func testRestartCannotFillOldSignalAndChecksStopsOnReturn() throws {
        var plan = try XCTUnwrap(PilotPlan.propose(PilotPlan.example))
        plan.leverage = 2
        var run = try PilotRun.start(plan, snapshot: tick(100), now: start)
        run.advance(tick(95, 10), now: start + 10_000)
        XCTAssertEqual(run.pending, .enter)
        XCTAssertNil(run.held)
        var stale = run
        stale.advance(tick(90, 26), now: start + 26_000)
        XCTAssertEqual(stale.status, .paused)
        var reopened = try JSONDecoder().decode(PilotRun.self, from: JSONEncoder().encode(run.checkpoint))
        XCTAssertTrue(reopened.valid)
        XCTAssertEqual(reopened.status, .paused)
        XCTAssertNil(reopened.pending)
        try reopened.resume(tick(80, 100), now: start + 100_000)
        reopened.advance(tick(81, 110), now: start + 110_000)
        XCTAssertNil(reopened.held)
        run.advance(tick(94, 20), now: start + 20_000)
        XCTAssertEqual(run.held?.entry.perpString, "94.01")
        run.pause(start + 25_000)
        try run.resume(tick(81, 300), now: start + 300_000)
        XCTAssertEqual(run.status, .finished)
        XCTAssertNil(run.held)
        XCTAssertLessThan(run.book.cash, 450 * perpScale)
        XCTAssertEqual(run.score?.closed, 1)
        XCTAssertEqual(run.score?.wins, 0)
        XCTAssertEqual(run.lastEquity, run.book.cash)
        plan.target = 10
        var win = try PilotRun.start(plan, snapshot: tick(100), now: start)
        for (price, elapsed) in [(94, 5), (90, 10), (102, 15)] {
            win.advance(tick(price, elapsed), now: start + elapsed * 1000)
        }
        XCTAssertEqual(win.status, .finished)
        XCTAssertTrue(win.reason.contains("Profit"))
        XCTAssertEqual(win.score?.closed, 1)
        XCTAssertEqual(win.checkpoint.score?.wins, 1)
    }

    func testBoundedProposalConsecutiveClosesAndMissedInstallments() throws {
        let plan = try XCTUnwrap(PilotPlan.propose(PilotPlan.example))
        XCTAssertEqual(plan.rule, .dip(5))
        XCTAssertNil(PilotPlan.propose(PilotPlan.example + " sign an order"))
        XCTAssertNil(PilotPlan.propose(PilotPlan.example.replacingOccurrences(of: "practice", with: "live")))
        XCTAssertEqual(PilotPlan.propose("SWAPPY1:SOL:1W:500:TREND:5:20:50"), PilotPlan(coin: "SOL", period: .week))
        let dip = "SWAPPY1:SOL:1W:100:DIP:5"
        XCTAssertEqual(PilotPlan.propose(dip), PilotPlan(coin: "SOL", rule: .dip(5), budget: 100, period: .week))
        XCTAssertNil(PilotPlan.propose(dip + ":LIVE"))
        let bars = (0...96).map { i in
            let n = BigInt(i < 4 ? [100, 94, 90, 100][i] : 110) * perpScale
            return PerpCandle(time: start - (97 - i) * 900_000, open: n, high: n, low: n, close: n)
        }
        let replay = try plan.replay(tick(100).row, candles: bars, checked: start)
        XCTAssertEqual(replay.entries, 1)
        XCTAssertGreaterThan(replay.end, 553 * perpScale)
        XCTAssertLessThan(replay.end, 556 * perpScale)
        XCTAssertThrowsError(try plan.replay(tick(100).row, candles: Array(bars.dropFirst()), checked: start))
        var run = try PilotRun.start(PilotPlan(coin: "SOL", rule: .split), snapshot: tick(100), now: start)
        run.advance(tick(100, 10), now: start + 10_000)
        run.pause(start + 20_000)
        try run.resume(tick(105, 50_000), now: start + 50_000_000)
        run.advance(tick(105, 50_010), now: start + 50_010_000)
        XCTAssertEqual(run.parts, 3)
        XCTAssertEqual(run.book.log.filter { $0.text.contains("isolated") }.count, 2)
    }
}
