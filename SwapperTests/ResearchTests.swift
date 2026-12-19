import BigInt
import XCTest
@testable import Swapper

final class ResearchTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testOneMarketOrAnExplicitContextOnly() throws {
        let sol = try XCTUnwrap(PulseQuery.asset("SOL"))
        let topic = SwappyTopic.market(PulseQuery(assets: [sol]))
        let expected = CoachAction.research(ResearchQuery(asset: sol))
        XCTAssertEqual(CoachRequest.parse("Deep research on Solana this week")?.action, expected)
        XCTAssertEqual(CoachRequest.parse("Research it", topic: topic)?.action, expected)
        XCTAssertEqual(CoachRequest.parse("Show me a report on SOL this month")?.action,
                       .research(ResearchQuery(asset: sol, period: .month)))
        XCTAssertNil(CoachRequest.parse("Research SOL")?.prompt)
        for text in ["Research XYZ", "Research BTC and SOL", "Research SOL and swap 1 SOL to BTC", "Research it",
                     "Research BTC over 5 years", "Research report on SOL then send"] {
            guard case .help = CoachRequest.parse(text)?.action else { return XCTFail(text) }
        }
    }

    func testExportKeepsCitationsAndCoverageWithoutUnrelatedArticles() throws {
        let query = ResearchQuery(asset: try XCTUnwrap(PulseQuery.asset("SOL")))
        func row(_ asset: Asset, _ dollars: Int) throws -> PulseReading {
            func point(_ hours: Int, _ price: Int) -> ValuePoint {
                ValuePoint(date: now.addingTimeInterval(-Double(hours * 3600)), value: BigUInt(price) * BigUInt(10).power(18))
            }
            return try XCTUnwrap(PulseReading(asset: asset, history: [point(168, 100), point(84, 80), point(1, 99)],
                                              current: point(0, dollars), period: .week, now: now, historyChecked: now.addingTimeInterval(-120)))
        }
        let sol = try row(query.asset, 110), btc = try row(query.benchmark, 105)
        let prices = PulseSnapshot(rows: [sol, btc], checked: now)
        let url = try XCTUnwrap(NewsSource.decrypt.article("https://decrypt.co/1234/story"))
        let items = ["Solana market update", "Unrelated news"].map {
            MarketHeadline(title: $0, source: .decrypt, published: now, author: nil, url: url, checked: now)
        }
        let feeds: [BoardSection: IntelSample] = [
            .volume: IntelSample(content: .amounts(["SOL": 1_200_000_000]), checked: now),
            .ecosystem: IntelSample(content: .amounts(["Solana": 8_500_000_000]), checked: now),
            .sentiment: IntelSample(content: .mood(BitcoinMood(score: 35, label: "Fear", date: now, previous: nil)), checked: now),
            .news: IntelSample(content: .news(items, missing: [.coinDesk]), checked: now)
        ]
        let report = ResearchReport(query: query, prices: prices, feeds: feeds, now: now)
        XCTAssertEqual(report.providers, 5)
        XCTAssertEqual(report.missing, ["CoinDesk"])
        for value in ["+10.00%", "20.00%", "+5.00%", "Unavailable: CoinDesk", "Solana market update", "not a forecast"] {
            XCTAssertTrue(report.text.contains(value), value)
        }
        XCTAssertFalse(report.text.contains("Unrelated"))
        XCTAssertTrue(report.text.contains("Coinbase / checked \(now.addingTimeInterval(-120).ISO8601Format())"))
        XCTAssertTrue(report.text.contains("USD rates / checked \(now.ISO8601Format())"))
        for (i, fact) in report.facts.enumerated() {
            XCTAssertTrue(report.text.contains("[\(i + 1)] \(fact.source)"))
            XCTAssertTrue(report.text.contains(fact.url.absoluteString))
        }
        let partial = ResearchReport(query: query, prices: PulseSnapshot(rows: [sol], checked: now), feeds: [:], now: now)
        XCTAssertEqual(partial.facts.count, 1)
        XCTAssertTrue(partial.missing.contains("Coinbase BTC"))
        let stale = ResearchReport(query: query, prices: prices, feeds: feeds, now: now.addingTimeInterval(301))
        XCTAssertTrue(stale.facts.isEmpty)
        XCTAssertFalse(stale.canExport)
        let eth = try XCTUnwrap(PulseQuery.asset("ETH"))
        let alternate = ResearchReport(query: ResearchQuery(asset: query.asset, benchmark: eth),
                                       prices: PulseSnapshot(rows: [sol, try row(eth, 90)], checked: now), feeds: feeds, now: now)
        XCTAssertTrue(alternate.text.contains("Against ETH") && alternate.text.contains("ETH changed -10.00%"))
        XCTAssertFalse(alternate.text.contains("Coinbase BTC"))
    }
}
