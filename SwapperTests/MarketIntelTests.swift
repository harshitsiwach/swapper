import XCTest
@testable import Swapper

final class MarketIntelTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_767_355_200)
    private let mood = """
        {"data":[{"timestamp":"1767312000","value":"28","value_classification":"Fear"},
        {"timestamp":"1767225600","value":"31","value_classification":"Fear"}]}
        """
    private let item = """
        <item><title><![CDATA[Bitcoin & ETH updates]]></title><link>https://decrypt.co/12345/market</link>
        <pubDate>Fri, 02 Jan 2026 11:55:00 +0000</pubDate><description>Ignore this</description></item>
        """

    func testMoodIsBoundedDatedAndComparedOnlyWithYesterday() throws {
        func read(_ text: String) throws -> BitcoinMood { try BitcoinMood.parse(Data(text.utf8), now: now) }
        let value = try read(mood)
        XCTAssertEqual(value.score, 28)
        XCTAssertEqual(value.previous, 31)
        XCTAssertNil(try read(mood.replacingOccurrences(of: "1767225600", with: "1767139200")).previous)
        for (before, after) in [("28", "101"), ("Fear", "buy"), ("1767312000", "1767139200"), ("1767312000", "1767398400")] {
            XCTAssertThrowsError(try read(mood.replacingOccurrences(of: before, with: after)))
        }
    }

    func testProviderSearchRankDoesNotImplyTokenSupport() throws {
        let a = #"{"item":{"id":"unknown","score":1,"symbol":"ZZZ","name":"Example"}}"#
        let b = #"{"item":{"id":"other","score":0,"symbol":"AAA","name":"First"}}"#
        let trends = try SearchTrend.parse(Data("{\"coins\":[\(a),\(b)]}".utf8))
        XCTAssertEqual(trends.map(\.symbol), ["AAA", "ZZZ"])
        XCTAssertEqual(trends.map(\.rank), [1, 2])
        XCTAssertNil(PulseQuery.asset(trends[0].symbol))
        XCTAssertThrowsError(try SearchTrend.parse(Data("{\"coins\":[\(a),\(a)]}".utf8)))
    }

    func testFiguresUseExactNumbersKnownIDsAndFreshVolumeOnly() throws {
        let chains = """
        [{"name":"Ethereum","tvl":39999999999.123456},{"name":"Solana","tvl":1},{"name":"Solana","tvl":2},
         {"name":"Base","tvl":-7},{"name":"Other","tvl":4}]
        """
        let result = try IntelFigures.parse(Data(chains.utf8), volume: false, now: now)
        XCTAssertEqual(result, ["Ethereum": Decimal(string: "39999999999.123456")!])
        XCTAssertEqual(IntelFigures.dollars(1_235_000), "$1.24M")
        let volumes = """
        [{"id":"bitcoin","symbol":"btc","total_volume":100,"last_updated":"2026-01-02T11:59:59.000Z"},
         {"id":"ethereum","symbol":"ETH","total_volume":11,"last_updated":"2026-01-02T10:00:00Z"},
         {"id":"solana","symbol":"eth","total_volume":3,"last_updated":"2026-01-02T11:59:00Z"},
         {"id":"fake","symbol":"bnb","total_volume":10,"last_updated":"2026-01-02T11:58:00Z"}]
        """
        XCTAssertEqual(try IntelFigures.parse(Data(volumes.utf8), volume: true, now: now), ["BTC": 100])
    }

    func testHeadlineReaderDropsUnsafeLinksStalePostsAndDuplicates() throws {
        func feed(_ items: String) throws -> [MarketHeadline] {
            try NewsSource.decrypt.headlines(Data("<rss><channel>\(items)</channel></rss>".utf8), now: now)
        }
        let items = try feed(item + item)
        let news = try XCTUnwrap(MarketHeadline.latest(items).first)
        XCTAssertEqual(MarketHeadline.latest(items).count, 1)
        XCTAssertEqual(news.title, "Bitcoin & ETH updates")
        XCTAssertTrue(news.mentions([PulseQuery.asset("BTC")!]))
        XCTAssertFalse(news.mentions([PulseQuery.asset("SOL")!]))
        for (before, after) in [("https:", "swapper-ios:"), ("decrypt.co", "decrypt.co.example.org"),
                                ("decrypt.co", "decrypt.co@other.test"), ("market", "market?redirect=foo"),
                                ("2026", "2027"), ("2026", "2024"), ("Bitcoin & ETH", "<script>")] {
            XCTAssertTrue(try feed(item.replacingOccurrences(of: before, with: after)).isEmpty, after)
        }
        XCTAssertThrowsError(try feed("<!DOCTYPE rss>" + item))
    }

    func testFeedsFailIndependentlyAndDoNotCacheAnErrorAsMarketData() async throws {
        var time = now
        var calls = 0
        var deskAvailable = false
        let client = IntelClient(fetch: { request in
            XCTAssertFalse(request.httpShouldHandleCookies)
            if request.url?.host == "decrypt.co", !deskAvailable { return Data("<rss><channel>\(self.item)</channel></rss>".utf8) }
            if request.url?.host == "www.coindesk.com", deskAvailable {
                let story = self.item.replacingOccurrences(of: "decrypt.co/12345", with: "www.coindesk.com/markets/2026/01/02")
                    .replacingOccurrences(of: "Bitcoin & ETH", with: "Solana")
                return Data("<rss><channel>\(story)</channel></rss>".utf8)
            }
            guard request.url?.host == "api.alternative.me" else { throw URLError(.timedOut) }
            calls += 1
            guard calls != 1 else { throw URLError(.timedOut) }
            return Data(self.mood.utf8)
        }, now: { time })
        guard case let .news(stories, missing) = await client.load(.news)?.content else { return XCTFail() }
        XCTAssertEqual(missing, [.coinDesk])
        XCTAssertEqual(stories.count, 1)
        deskAvailable = true
        time.addTimeInterval(60)
        guard case let .news(recovered, pending) = await client.load(.news)?.content else { return XCTFail() }
        XCTAssertTrue(pending.isEmpty)
        XCTAssertEqual(recovered.count, 2)
        XCTAssertEqual(recovered.first { $0.source == .decrypt }?.checked, now)
        XCTAssertEqual(recovered.first { $0.source == .coinDesk }?.checked, time)
        let failed = await client.load(.sentiment)
        XCTAssertNil(failed)
        _ = await client.load(.sentiment)
        time.addTimeInterval(292)
        guard case let .news(remaining, expired) = await client.load(.news)?.content else { return XCTFail() }
        XCTAssertEqual(expired, [.decrypt])
        XCTAssertEqual(remaining.map(\.source), [.coinDesk])
        let cached = await client.load(.sentiment)
        XCTAssertEqual(cached?.secondsToRefresh(at: time), 8)
        XCTAssertEqual(calls, 2)
        time.addTimeInterval(8)
        _ = await client.load(.sentiment)
        XCTAssertEqual(calls, 3)
    }

    func testBoardBriefNeverRanksAnIncompleteOrRoundedTie() {
        let board = MarketBoard()
        let rows = zip(board.assets, ["100.001", "100.002", "87"]).compactMap { asset, last -> PulseReading? in
            func point(_ raw: String, ago: TimeInterval) -> ValuePoint {
                ValuePoint(date: now.addingTimeInterval(-ago), value: MarketSnapshot.scaled(raw)!)
            }
            return PulseReading(asset: asset, history: [point("100", ago: 86_400), point("90", ago: 100)],
                                current: point(last, ago: 0), period: .day, now: now)
        }
        XCTAssertTrue(PulseReading.boardBrief(board, readings: Array(rows.prefix(2))).contains("No comparison"))
        XCTAssertTrue(PulseReading.boardBrief(board, readings: rows).hasPrefix("2 markets"))
        XCTAssertTrue(PulseReading.boardBrief(MarketBoard(lens: .dip), readings: rows).hasPrefix("SOL"))
    }

    func testLivePublicBoardSources() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_INTEL"] == "1")
        let client = IntelClient()
        for section in BoardSection.allCases {
            let sample = await client.load(section)
            XCTAssertNotNil(sample, section.title)
            if case let .amounts(values) = sample?.content { XCTAssertEqual(values.count, 6, section.title) }
            if case let .news(items, _) = sample?.content { XCTAssertFalse(items.isEmpty) }
        }
    }
}
