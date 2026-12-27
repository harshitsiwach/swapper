import BigInt
import Foundation
import SwiftUI
import UIKit
import XCTest
@testable import Swapper

final class PortfolioTests: XCTestCase {
    func testWidgetRoutesOnlyToSupportedMarkets() throws {
        let supported = Set(MarketPair.usdMarkets.compactMap(\.marketSymbol))
        XCTAssertEqual(Set(WidgetMarket.allCases.map(\.rawValue)), supported)
        for market in WidgetMarket.allCases {
            XCTAssertEqual(WidgetMarket.destination(market.url), market)
            XCTAssertNotNil(UIImage(named: "Token" + market.ticker))
        }
        for invalid in ["swapper-ios://market/OTHER", "swapper-ios://market/ETH?amount=10",
                        "swapper-ios://market/extra/BTC", "swapper-ios://activity/BTC", "https://market/BTC"] {
            XCTAssertNil(WidgetMarket.destination(try XCTUnwrap(URL(string: invalid))))
        }
        XCTAssertEqual(WidgetMarket.selection([.solana, .solana, .ether]), [.solana, .ether, .bitcoin])
        let large = WidgetMarket.selection([.jito, .ether, .solana, .ether, .bnb, .usdc], count: 6)
        XCTAssertEqual(large, [.jito, .ether, .solana, .bnb, .usdc, .bitcoin])
        for shortcut in PracticeShortcut.allCases {
            XCTAssertEqual(PracticeShortcut.destination(shortcut.url), shortcut)
            for suffix in ["?live=1", "#start", "/SOL"] {
                XCTAssertNil(PracticeShortcut.destination(try XCTUnwrap(URL(string: shortcut.url.absoluteString + suffix))))
            }
        }
    }

    @MainActor
    func testWidgetReferencePricesAndUnavailableState() throws {
        let data = Data(#"{"data":{"currency":"USD","rates":{"USD":"1","BTC":"0.00002","ETH":"0.0005","SOL":"0.02"}}}"#.utf8)
        let rates = try ReferencePrices.decode(data)
        XCTAssertThrowsError(try ReferencePrices.decode(Data(#"{"data":{"currency":"EUR","rates":{"USD":"1"}}}"#.utf8)))
        XCTAssertThrowsError(try ReferencePrices.decode(Data(#"{"data":{"currency":"USD","rates":{"USD":"10"}}}"#.utf8)))
        for invalid in ["0", "-1", "4.5abc", "NaN"] {
            XCTAssertNil(WidgetPrice(.ether, rates: ["ETH": invalid]).display)
        }
        let prices = WidgetMarket.selection([]).map { WidgetPrice($0, rates: rates) }
        XCTAssertEqual(prices.map(\.display), ["$50,000.00", "$2,000.00", "$50.00"])
        let unavailable = WidgetPrice(.solana, rates: [:])
        XCTAssertNil(unavailable.display)
        let entry = PriceEntry(date: Date(), prices: prices)
        let expired = try XCTUnwrap(entry.timeline.last)
        XCTAssertEqual(expired.date.timeIntervalSince(entry.date), 1800)
        XCTAssertTrue(expired.stale)
        XCTAssertNil(expired.checkedAt)
        XCTAssertTrue(expired.prices.allSatisfy { $0.display == nil })
        XCTAssertEqual(expired.prices.map(\.market.url), entry.prices.map(\.market.url))
        XCTAssertEqual(PriceEntry(date: Date(), prices: [unavailable]).timeline.count, 1)
        let extra = [WidgetMarket.usdc, .bnb, .hype].map { WidgetPrice($0, rates: ["USDC": "1", "BNB": "0.002", "HYPE": "0.02"]) }
        for scheme in [ColorScheme.light, .dark] {
            let tile = RoundedRectangle(cornerRadius: 22)
            let sample = VStack(spacing: 12) {
                HStack(spacing: 12) {
                    MarketTile(prices: prices, checkedAt: entry.date, small: true).frame(width: 155, height: 155)
                        .background(Palette.card, in: tile)
                    MarketTile(prices: [unavailable], checkedAt: nil, small: true, stale: true).frame(width: 155, height: 155)
                        .background(Palette.card, in: tile)
                }
                MarketTile(prices: prices, checkedAt: entry.date, small: false).frame(width: 322, height: 155)
                    .background(Palette.card, in: tile)
                MarketTile(prices: prices + extra, checkedAt: entry.date, small: false).frame(width: 322, height: 338)
                    .background(Palette.card, in: tile)
                PracticeTile(small: false).frame(width: 322, height: 155).background(Palette.card, in: tile)
                HStack(spacing: 12) {
                    PracticeTile(small: true).frame(width: 155, height: 155).background(Palette.card, in: tile)
                    LockMarketTile(price: prices[2], checkedAt: entry.date, inline: false).frame(width: 155, height: 72)
                }
            }
            .padding(14).background(Palette.cream).environment(\.colorScheme, scheme)
            let renderer = ImageRenderer(content: sample)
            renderer.scale = 3
            let capture = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
            capture.name = "Widgets \(scheme)"
            capture.lifetime = .keepAlways
            add(capture)
        }
    }

    @MainActor
    func testPrivateSummaryDoesNotRevealTotalOrValueCurve() throws {
        let now = Date()
        func render(_ values: [BigUInt], hidden: Bool) throws -> UIImage {
            let points = values.enumerated().map { index, value in
                ValuePoint(date: now.addingTimeInterval(TimeInterval(index - values.count + 1) * 21_600),
                           value: value * 1_000_000)
            }
            let card = PortfolioSummary(micros: points.last?.value, partial: false, checkedAt: now, hidden: hidden,
                                        history: points, historyError: false)
                .padding(16).brutalCard(fill: Palette.mint, radius: 22, shadow: 4)
                .padding(20).frame(width: 375).background(Palette.cream).foregroundStyle(Palette.ink)
            let renderer = ImageRenderer(content: card)
            renderer.scale = 2
            return try XCTUnwrap(renderer.uiImage)
        }
        let sample: [BigUInt] = [2200, 2150, 2175, 2084, 2290, 2280, 2412, 2405, 2360, 2350, 2454]
        let visible = try render(sample, hidden: false)
        let hidden = try render(sample, hidden: true)
        let other = try render([400_000, 100, 0], hidden: true)
        XCTAssertEqual(try XCTUnwrap(hidden.pngData()), try XCTUnwrap(other.pngData()))
        XCTAssertGreaterThan(visible.size.height, hidden.size.height)
        for (label, image) in [("Simulated history", visible), ("Hidden history", hidden)] {
            let capture = XCTAttachment(image: image)
            capture.name = label
            capture.lifetime = .keepAlways
            add(capture)
        }
    }

    func testWalletHistoryIsScopedAndIncompleteReadNeverLooksLikeALoss() throws {
        let btc = try XCTUnwrap(AssetRegistry.asset(id: "bitcoin.btc"))
        let pol = try XCTUnwrap(AssetRegistry.asset(id: "polygon.pol"))
        let accounts = [WalletAccount(native: btc, address: "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4"),
                        WalletAccount(native: pol, address: "0x1111111111111111111111111111111111111111")]
        let scope = PortfolioScope(accounts: accounts, bitcoin: nil)
        let all = scope.key(network: nil)
        let bitcoin = scope.key(network: "bitcoin")
        XCTAssertEqual(all, PortfolioScope(accounts: accounts.reversed(), bitcoin: nil).key(network: nil))
        XCTAssertNotEqual(bitcoin, all)
        let extras = try BitcoinAddresses(account: accounts[0].address, entries: [
            .init(address: accounts[0].address), .init(address: "1BoatSLRHtKNngkdXEeobR76b53LETtpyT")])
        let expanded = PortfolioScope(accounts: accounts, bitcoin: extras)
        XCTAssertNotEqual(expanded.key(network: nil), all)
        XCTAssertEqual(expanded.key(network: "polygon"), scope.key(network: "polygon"))

        let start = Date(timeIntervalSince1970: 1_770_000_000)
        var history = PortfolioHistory()
        let rates = ["USD": "1", "BTC": "0.00002", "POL": "2"]
        let rows = AssetRegistry.all.filter { ["bitcoin", "polygon"].contains($0.chain) && $0.walletSupported }
            .map { asset in
                Holding(asset: asset, balance: WalletBalance(units: asset.isNative ? 1 : 0, decimals: 0))
            }
        func record(_ sample: [Holding], minutes: Int, age: TimeInterval = 0) {
            let at = start.addingTimeInterval(TimeInterval(minutes * 60))
            let prices = MarketSnapshot(rates: rates, checkedAt: at.addingTimeInterval(-age))
            history.record(sample, scope: scope, prices: prices, checkedAt: at, now: at)
        }
        record(rows, minutes: 0)
        record(rows, minutes: 0)
        record(rows, minutes: 1, age: 91)
        record(rows.map { $0.id == pol.id ? Holding(asset: pol, balance: nil) : $0 }, minutes: 10)
        record(rows.filter { $0.id != "polygon.usdc" }, minutes: 20)
        XCTAssertEqual(history.series[all]?.map(\.value), [50_000_500_000])
        XCTAssertEqual(history.series[bitcoin]?.count, 3)
        record(rows, minutes: 30)
        XCTAssertEqual(history.series[all]?.count, 2)
        record(rows, minutes: 366 * 24 * 60)
        XCTAssertEqual(history.series[all]?.count, 1)
    }

    func testPortfolioArchiveRestoresExactValuesWithoutAddressesAndClears() async throws {
        let asset = try XCTUnwrap(AssetRegistry.asset(id: "bitcoin.btc"))
        let account = WalletAccount(native: asset, address: "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4")
        let scope = PortfolioScope(accounts: [account], bitcoin: nil)
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let rows = [Holding(asset: asset, balance: WalletBalance(units: 123_456_789, decimals: 8))]
        let prices = MarketSnapshot(rates: ["USD": "1", "BTC": "0.00002"], checkedAt: Date())
        let archive = PortfolioArchive(url: url)
        _ = try await archive.snapshot(scope: scope, rows: rows, prices: prices, checkedAt: Date())
        let stored = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(stored.contains(account.address))
        XCTAssertFalse(stored.contains(asset.id))
        XCTAssertEqual(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        let reopened = PortfolioArchive(url: url)
        let history = try await reopened.snapshot(scope: scope, rows: [], prices: nil, checkedAt: nil)
        XCTAssertEqual(history.series[scope.key(network: nil)]?.first?.value, 61_728_394_500)
        try await reopened.clear()
        let cleared = try await archive.snapshot(scope: scope, rows: [], prices: nil, checkedAt: nil)
        XCTAssertTrue(cleared.series.isEmpty)
    }

    func testSmallBalanceFilterPreservesUnknownValuesAndOneDollarBoundary() throws {
        let usdc = try XCTUnwrap(AssetRegistry.asset(id: "base.usdc"))
        let snapshot = MarketSnapshot(rates: ["USD": "1", "USDC": "1"], checkedAt: Date())
        let small = Holding(asset: usdc, balance: WalletBalance(units: 999_999, decimals: 6))
        let dollar = Holding(asset: usdc, balance: WalletBalance(units: 1_000_000, decimals: 6))
        let failed = Holding(asset: usdc, balance: nil)
        XCTAssertFalse(small.visible(showZero: false, hideSmall: true, prices: snapshot))
        XCTAssertTrue(small.visible(showZero: false, hideSmall: true, prices: nil))
        XCTAssertTrue(failed.visible(showZero: false, hideSmall: true, prices: snapshot))
        XCTAssertTrue(dollar.visible(showZero: false, hideSmall: true, prices: snapshot))
        XCTAssertEqual(Holding.totals([small, dollar], on: nil, prices: snapshot).micros, 1_999_999)
        let almost = Holding(asset: try XCTUnwrap(AssetRegistry.asset(id: "ethereum.eth")),
                             balance: WalletBalance(units: 999_999_999_999_999_999, decimals: 18))
        XCTAssertFalse(almost.visible(showZero: false, hideSmall: true,
                                      prices: MarketSnapshot(rates: ["USD": "1", "ETH": "1"], checkedAt: Date())))
    }

    func testBitcoinPortfolioScopesAddressesAndRejectsDuplicateOrMissingOutputs() async throws {
        let account = "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4"
        let other = "1BoatSLRHtKNngkdXEeobR76b53LETtpyT"
        func group(_ values: [String]) throws -> BitcoinAddresses {
            try BitcoinAddresses(account: account, entries: values.map(BitcoinAddresses.Entry.init))
        }
        XCTAssertThrowsError(try group([other]))
        XCTAssertThrowsError(try group([account, other.lowercased()]))
        XCTAssertThrowsError(try group(Array(repeating: account, count: 51)))
        let scope = try group([account.uppercased(), account, other])
        XCTAssertEqual(scope.addresses, [other, account])
        let id = String(repeating: "b", count: 64)
        @Sendable func outputs(_ vout: Int) -> Data {
            Data(#"[{"txid":"\#(id)","vout":\#(vout),"value":21,"status":{"confirmed":true}},{"txid":"\#(id)","vout":3,"value":199,"status":{"confirmed":false}}]"#.utf8)
        }
        let client = BitcoinRPC { request in
            XCTAssertEqual(request.httpMethod, "GET")
            let path = try XCTUnwrap(request.url?.path)
            XCTAssertTrue(scope.addresses.contains { path == "/api/address/\($0)/utxo" })
            return outputs(path.contains(account) ? 1 : 2)
        }
        let amount = try await client.portfolio(scope)
        XCTAssertEqual(amount.amount, "0.00000042")
        let single = try await client.coins(account)
        XCTAssertEqual(single, [21])
        for fail in [false, true] {
            let invalid = BitcoinRPC { request in
                if fail && request.url?.path.contains(other) == true { throw WalletError.rpc }
                return outputs(1)
            }
            do { _ = try await invalid.portfolio(scope); XCTFail("Counted partial or duplicate funds") }
            catch WalletError.rpc {}
        }
    }

    func testPriceHistoryNormalizesBucketsAndRejectsUnrelatedOrStaleData() async throws {
        let btc = try XCTUnwrap(AssetRegistry.asset(id: "bitcoin.btc"))
        let now = Date(timeIntervalSince1970: 200_000)
        let response = """
        {"data":{"base":"BTC","currency":"USD","prices":[
        {"time":"200000","price":"9007199254740993.005"},
        {"time":"113600","price":"4503599627370496.5025"},
        {"time":"113600","price":"4503599627370496.5025"},
        {"time":"110000","price":"0.01"}]}}
        """
        let history = PriceHistory { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.coinbase.com/v2/prices/BTC-USD/historic?period=day")
            return Data(response.utf8)
        }
        let points = try await history.series(for: btc, period: .day, now: now)
        XCTAssertEqual(points.count, 2)
        XCTAssertEqual(points.last?.price, "$9,007,199,254,740,993.01")
        XCTAssertEqual(points[1].change(from: points[0]), "+100.00%")
        XCTAssertNil(points[1].change(from: ValuePoint(date: points[0].date, value: 0)))
        for (original, invalid) in [("BTC", "BTCB"), ("USD", "EUR"), ("200000", "200001"),
                                    ("200000", "120000"), ("110000", "113600"), ("0.01", "-1")] {
            let bad = response.replacingOccurrences(of: original, with: invalid)
            let client = PriceHistory { _ in Data(bad.utf8) }
            do {
                _ = try await client.series(for: btc, period: .day, now: now)
                XCTFail("Accepted \(invalid)")
            } catch is URLError {}
        }
    }

    @MainActor
    func testWatchlistIsPerMarketAndRemembersAnEmptyList() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let store = MarketStore(defaults: defaults)
        let base = try XCTUnwrap(AssetRegistry.asset(id: "base.eth"))
        XCTAssertTrue(store.watches(base))
        var custom = base
        custom.custom = true
        store.toggleWatch(custom)
        XCTAssertEqual(store.watchlist.count, 3)
        for asset in store.watchlist { store.toggleWatch(asset) }
        XCTAssertTrue(MarketStore(defaults: defaults).watchlist.isEmpty)
        store.toggleWatch(base)
        XCTAssertEqual(MarketStore(defaults: defaults).watchlist.map(\.ticker), ["ETH"])
    }

    func testLivePriceWindows() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_QUOTE"] == "1")
        let sol = try XCTUnwrap(AssetRegistry.asset(id: "solana.sol"))
        for period in HistoryPeriod.allCases {
            let points = try await PriceHistory.shared.series(for: sol, period: period)
            XCTAssertGreaterThan(points.count, 20)
            XCTAssertNotNil(points.last?.change(from: try XCTUnwrap(points.first)))
        }
    }
}
