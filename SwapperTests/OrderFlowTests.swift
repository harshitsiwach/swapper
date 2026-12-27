import ActivityKit
import SwiftUI
import XCTest
@testable import Swapper

private let recipient = "0x1111111111111111111111111111111111111111"
private let deposit = "0x2222222222222222222222222222222222222222"
private let quoteID = "019a3c7e-5b1a-7c3e-9a51-6f3d2b8e4a10"
private let orderID = "019a3c7e-6d2f-7b41-8c3e-2a9f4d5e6b70"
private let vaultID = "019a3c7e-6d2f-7b41-8c3e-2a9f4d5e6b71"

private final class TestRouter: RiftServing {
    var created = 0
    var quotes = 0
    var checks = 0
    var status = "awaiting_deposit"
    var expiry = Date().addingTimeInterval(600)
    var deadline = Date().addingTimeInterval(86400)
    var format: String? = "formatted"
    var orderAmount = "0.05"
    var orderVault = vaultID
    var createdAt = Date().ISO8601Format(.init(includingFractionalSeconds: true))
    var fundingHash = "0x" + String(repeating: "a", count: 64)
    var payoutHash: String? = "0x" + String(repeating: "b", count: 64)
    var amendQuote: (String) -> String = { $0 }
    var delayed = false
    var lastTx = ""

    func createQuote(_ request: QuoteRequest) async throws -> QuoteResponse {
        quotes += 1
        if delayed { try await Task.sleep(for: .milliseconds(70)) }
        let json = """
        {"id":"\(quoteID)","from":"\(request.from)","to":"\(request.to)","amount_in":"\(request.amountIn)",
         "estimated_amount_out":"123.45","estimated_execution_cost":"0.05","expires_at":"\(expiry.ISO8601Format())",
         "route":[{"type":"venue","venue":"across","from":"\(request.from)","to":"base.eth",
                   "amount_in":"\(request.amountIn)","amount_out":"0.049"},
                  {"type":"venue","venue":"nordstern","from":"base.eth","to":"\(request.to)",
                   "amount_in":"0.0490","amount_out":"123.5"},
                  {"type":"delivery","amount_in":"123.50","execution_cost":"0.050","integrator_fee":"0","amount_out":"123.45"}]}
        """
        var quote = try JSONDecoder().decode(QuoteResponse.self, from: Data(amendQuote(json).utf8))
        quote.format = format
        return quote
    }

    func createOrder(_ payload: CreateOrderRequest) async throws -> OrderResponse {
        created += 1
        XCTAssertEqual(payload.quoteId, quoteID)
        XCTAssertEqual(payload.toAddress, recipient)
        return try await getOrder(id: orderID)
    }

    func getOrder(id: String) async throws -> OrderResponse {
        checks += 1
        let settled = status == "delivered" || status == "refunded"
        return OrderResponse(id: id, quoteId: quoteID, from: "ethereum.eth", to: "base.usdc",
                      amountIn: orderAmount, amountOut: settled ? "123.4" : nil, payoutTx: settled ? payoutHash : nil,
                      depositAddress: deposit, depositTx: status == "awaiting_deposit" ? nil : fundingHash,
                      toAddress: recipient, refundAddress: nil, status: status,
                      depositDeadline: deadline.ISO8601Format(), createdAt: createdAt, format: format, vaultId: orderVault)
    }

    func findOrdersByDeposit(_ tx: String) async throws -> [OrderResponse] { lastTx = tx; return [] }
}

@MainActor
final class OrderFlowTests: XCTestCase {
    private func model(_ router: TestRouter) -> SwapViewModel {
        SwapViewModel(store: GameStore(defaults: UserDefaults(suiteName: UUID().uuidString)!), client: router)
    }

    func testRepeatRequiresDeliveredNonRecoveredAndInvalidatesIdenticalQuote() async throws {
        let router = TestRouter()
        let vm = model(router)
        await vm.fetchQuote(mode: "optimal")
        var order = try await vm.createOrder(reviewedID: quoteID, toAddress: recipient, refundAddress: nil)
        XCTAssertFalse(vm.repeatDelivered(order))
        order.status = "delivered"
        order.trackingOnly = true
        XCTAssertFalse(vm.repeatDelivered(order))
        order.trackingOnly = false
        await vm.fetchQuote(mode: "optimal")
        XCTAssertNotNil(vm.quote)
        XCTAssertTrue(vm.repeatDelivered(order))
        XCTAssertNil(vm.quote)
        XCTAssertEqual(vm.quoteInput?.amountIn, order.amountIn)
        XCTAssertEqual(vm.quoteInput?.from, order.fromId)
        XCTAssertEqual(vm.quoteInput?.to, order.toId)
        XCTAssertEqual(router.created, 1)
    }

    func testLiveActivityReflectsConfirmedStateAndHidesSensitiveData() async throws {
        let vm = model(TestRouter())
        await vm.fetchQuote(mode: "optimal")
        var order = try await vm.createOrder(reviewedID: quoteID, toAddress: recipient, refundAddress: nil)
        let url = try XCTUnwrap(URL(string: "swapper-ios://activity/\(order.id)"))
        XCTAssertEqual(LiveSwap.destination(url), order.id)
        let attributes = LiveSwap.attributes(order, from: try XCTUnwrap(vm.fromAsset), to: try XCTUnwrap(vm.toAsset))
        XCTAssertEqual(attributes.url, url)
        for suffix in ["/", "?approve=true", "#pay", "/deposit"] {
            XCTAssertNil(LiveSwap.destination(try XCTUnwrap(URL(string: url.absoluteString + suffix))))
        }
        let custom = Asset(id: "private", chain: recipient, riftSymbol: "private", ticker: deposit,
                           name: "private", kind: .token, decimals: nil, address: recipient, custom: true)
        let safe = LiveSwap.attributes(order, from: custom, to: try XCTUnwrap(vm.toAsset))
        XCTAssertEqual(safe.pair, "Custom → USDC")
        XCTAssertEqual(safe.route, "Custom → Base")
        let payload = String(decoding: try JSONEncoder().encode(safe), as: UTF8.self)
        for privateText in [recipient, deposit, orderID, quoteID, "private"] {
            XCTAssertFalse(payload.contains(privateText))
        }
        XCTAssertNil(LiveSwap.destination(URL(string: "swapper-ios://phantom/\(order.id)")!))
        XCTAssertNil(LiveSwap.destination(URL(string: "swapper-ios://activity/not-an-id")!))
        let time = Date()
        order.depositDeadline = time.addingTimeInterval(30).ISO8601Format()
        let waiting = LiveSwap.content(order, now: time)
        XCTAssertEqual(waiting.staleDate, ISO8601Parser.date(order.depositDeadline))
        XCTAssertEqual(waiting.state.title, "Waiting for deposit")
        let encoded = try JSONEncoder().encode(waiting.state)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["status", "checkedAt"])
        order.walletPending = true
        XCTAssertEqual(LiveSwap.content(order).state.title, "Confirming deposit")
        XCTAssertEqual(LiveSwap.content(order, now: time).staleDate, waiting.staleDate)
        order.status = "executing"
        let executing = LiveSwap.content(order, now: time)
        XCTAssertEqual(executing.staleDate, time.addingTimeInterval(90))
        XCTAssertEqual(executing.state.stage, 3)
        let glance = SwapGlance(state: executing.state, stale: false)
        let stale = SwapGlance(state: executing.state, stale: true)
        XCTAssertEqual(glance.compact, "Swap")
        XCTAssertEqual(stale.title, "Open Swapper for the latest status")
        XCTAssertEqual(stale.compact, "Open")
        XCTAssertEqual(stale.stage, 0)
        for state in ["delivered", "expired", "underfunded", "frozen", "refunded"] {
            order.status = state
            XCTAssertNil(LiveSwap.content(order).staleDate)
            XCTAssertEqual(LiveSwap.content(order).state.stage == 4, state == "delivered")
        }
        let sample = VStack(spacing: 16) {
            LiveTile(attributes: attributes, glance: glance).padding(16)
                .background(Palette.black, in: RoundedRectangle(cornerRadius: 24))
            LiveTile(attributes: attributes, glance: stale).padding(16)
                .background(Palette.black, in: RoundedRectangle(cornerRadius: 24))
            HStack(spacing: 14) {
                ForEach(["awaiting_deposit", "pending", "funded", "executing", "delivered", "frozen"], id: \.self) { status in
                    SwapIndicator(glance: SwapGlance(state: .init(status: status, checkedAt: time), stale: false))
                }
            }.padding(10).background(Color.black, in: Capsule())
        }.frame(width: 342).padding(14).background(Palette.cream)
        let renderer = ImageRenderer(content: sample)
        renderer.scale = 3
        let capture = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
        capture.name = "Live Activity previews"
        capture.lifetime = .keepAlways
        add(capture)
    }

    func testReceiptOnlyUsesPublicPairAndConfirmedDelivery() async throws {
        let vm = model(TestRouter())
        await vm.fetchQuote(mode: "optimal")
        var order = try await vm.createOrder(reviewedID: quoteID, toAddress: recipient, refundAddress: nil)
        for state in ["awaiting_deposit", "executing", "funded", "refunded", "underfunded", "expired", "frozen", "unknown"] {
            order.status = state
            XCTAssertNil(SwapReceipt(order: order))
        }
        order.status = "delivered"
        let png = try XCTUnwrap(SwapReceipt(order: order)?.render())
        order.amountIn = "987654.321"
        order.amountOut = "12345.67"
        order.toAddress = "private recipient"
        order.refundAddress = "private refund"
        order.payoutTx = "private payout"
        order.depositTx = "private deposit"
        order.quotedVenues = ["private route"]
        order.createdAt = .distantPast
        let other = try XCTUnwrap(SwapReceipt(order: order)?.render())
        XCTAssertEqual(other, png)
        let image = try XCTUnwrap(UIImage(data: png))
        XCTAssertEqual(image.size.width, 1080)
        let capture = XCTAttachment(image: image)
        capture.name = "Private receipt"
        capture.lifetime = .keepAlways
        add(capture)
    }

    func testJourneyReflectsOnlyConfirmedStages() throws {
        let statuses = ["pending", "funded", "executing", "delivered", "refunded"]
        let states = statuses.map { SwapAttributes.ContentState(status: $0, checkedAt: Date()) }
        XCTAssertEqual(states.map(\.stage), [1, 2, 3, 4, 0])
        let journey = VStack(spacing: 12) {
            ForEach(states, id: \.status) { state in
                SwapJourney(state: state).padding(16)
                    .brutalCard(fill: state.status == "delivered" ? Palette.mint : .white, shadow: 3)
            }
        }.padding(20).frame(width: 375).background(Palette.cream)
            .foregroundStyle(Palette.ink)
        let renderer = ImageRenderer(content: journey)
        renderer.scale = 2
        let capture = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
        capture.name = "Journey states"
        capture.lifetime = .keepAlways
        add(capture)
    }

    #if targetEnvironment(simulator)
    func testSimulatorLiveActivityLifecycle() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_ACTIVITY"] == "1" &&
            ActivityAuthorizationInfo().areActivitiesEnabled)
        let vm = model(TestRouter())
        await vm.fetchQuote(mode: "optimal")
        var order = try await vm.createOrder(reviewedID: quoteID, toAddress: recipient, refundAddress: nil)
        let from = try XCTUnwrap(vm.fromAsset)
        let to = try XCTUnwrap(vm.toAsset)
        try LiveSwap.start(order, from: from, to: to)
        try LiveSwap.start(order, from: from, to: to)
        let active = Activity<SwapAttributes>.activities.filter { $0.attributes.localId == order.id }
        XCTAssertEqual(active.count, 1)
        order.status = "executing"
        await LiveSwap.sync(order)
        // ActivityKit publishes the new snapshot asynchronously after update returns.
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            active.first?.content.state.status == "executing"
        }, object: nil)
        await fulfillment(of: [changed], timeout: 5)
        await LiveSwap.stop(order.id)
        XCTAssertFalse(LiveSwap.trackedIDs.contains(order.id))
    }
    #endif

    func testOneTimeAlertsUseExactCrossRatesAndSurviveRestart() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let store = MarketStore(defaults: defaults)
        let pair = MarketPair(fromId: "bitcoin.btc", toId: "solana.sol")
        let alert = PriceAlert(id: UUID(), pair: pair, direction: .above, target: "500")
        XCTAssertTrue(store.add(alert))
        XCTAssertFalse(store.add(alert))
        let rates = ["BTC": "0.00002", "SOL": "0.01", "USD": "1.0"]
        XCTAssertTrue(store.check(.init(rates: rates, checkedAt: alert.createdAt.addingTimeInterval(-1))).isEmpty)
        XCTAssertTrue(store.check(.init(rates: ["BTC": "0.00002"], checkedAt: Date())).isEmpty)
        let justBelow = MarketSnapshot(rates: ["BTC": "0.00002", "SOL": "0.009999999999999999"], checkedAt: Date())
        XCTAssertEqual(justBelow.rate(pair)?.display, "500")
        XCTAssertTrue(store.check(justBelow).isEmpty)
        let reloaded = MarketStore(defaults: defaults)
        let atTarget = MarketSnapshot(rates: rates, checkedAt: Date())
        XCTAssertEqual(reloaded.check(atTarget).map(\.id), [alert.id])
        XCTAssertFalse(reloaded.hasActiveAlerts)
        XCTAssertTrue(MarketStore(defaults: defaults).check(atTarget).isEmpty)
        let lower = PriceAlert(id: UUID(), pair: pair, direction: .below, target: "500")
        XCTAssertTrue(reloaded.add(lower))
        XCTAssertEqual(reloaded.check(.init(rates: rates, checkedAt: Date())).map(\.id), [lower.id])
        reloaded.remove(lower)
        XCTAssertEqual(MarketStore(defaults: defaults).alerts.map(\.id), [alert.id])
    }

    func testHoldingsExcludeUnknownPricesMissingRPCAndCurrencyCollisions() async throws {
        let snapshot = MarketSnapshot(rates: ["USD": "1", "SOL": "0.01", "MNT": "3607.25"], checkedAt: Date())
        let sol = try XCTUnwrap(AssetRegistry.asset(id: "solana.sol"))
        let balance = WalletBalance(units: 12_345_678_901, decimals: 9)
        let value = try XCTUnwrap(Holding(asset: sol, balance: balance).dollarMicros(snapshot))
        XCTAssertEqual(MarketRate.dollars(micros: value), "$1,234.57")
        XCTAssertNil(Holding(asset: sol, balance: nil).dollarMicros(snapshot))
        let mantle = try XCTUnwrap(AssetRegistry.asset(id: "mantle.mnt"))
        XCTAssertNil(Holding(asset: mantle, balance: balance).dollarMicros(snapshot))
        XCTAssertFalse(MarketPair(fromId: "base.usdc", toId: "solana.usdc").supported)
        XCTAssertFalse(MarketPair(fromId: "bitcoin.btc", toId: "other.sol").supported)
        XCTAssertNil(MarketSnapshot.scaled("1e30"))
        XCTAssertNil(MarketSnapshot.scaled("0.0000000000000000001"))
        XCTAssertNil(MarketSnapshot.scaled("0"))
        XCTAssertTrue(sol.walletSupported)
        XCTAssertTrue(try XCTUnwrap(AssetRegistry.asset(id: "bitcoin.btc")).walletSupported)
    }

    func testOptInPushUsesMinimalPayloadAndOneBannerPath() throws {
        XCTAssertNil(RemoteUpdates.endpoint("http://example.org"))
        XCTAssertNil(RemoteUpdates.endpoint("https://example.org/push?wallet=anything"))
        XCTAssertNotNil(RemoteUpdates.endpoint("https://example.org/push"))
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let store = MarketStore(defaults: defaults)
        let alert = PriceAlert(id: UUID(), pair: .featured[0], direction: .below, target: "50000.000000000000000001")
        XCTAssertTrue(store.add(alert))
        let item = try XCTUnwrap(PushWatch(alert))
        XCTAssertEqual(item.base, "BTC")
        XCTAssertEqual(item.counter, "USD")
        XCTAssertEqual(item.target, "50000.000000000000000001")
        let prices = MarketSnapshot(rates: ["BTC": "0.00002", "USD": "1"], checkedAt: Date())
        store.serverManaged = [item.id]
        XCTAssertTrue(store.check(prices, background: true).isEmpty)
        store.acknowledge(item.id, at: prices.checkedAt)
        store.acknowledge(item.id, at: prices.checkedAt.addingTimeInterval(30))
        XCTAssertNil(store.alerts.first.flatMap(PushWatch.init))
        XCTAssertTrue(store.check(prices).isEmpty)
        let restored = MarketStore(defaults: defaults)
        XCTAssertEqual(restored.alerts.first?.triggeredAt, prices.checkedAt)

        var order = LocalOrder(localId: UUID().uuidString, orderId: UUID().uuidString, quoteId: "private",
                               fromId: "bitcoin.btc", toId: "base.usdc", fromKind: nil, toKind: nil,
                               amountIn: "1", hopCount: 1, status: "awaiting_deposit", depositAddress: "private",
                               toAddress: "private", createdAt: Date(), walletPending: true)
        let token = Data(repeating: 15, count: 32)
        let watch = try XCTUnwrap(PushActivity(order, token: token))
        XCTAssertTrue(watch.pending)
        XCTAssertEqual(watch.token, String(repeating: "0f", count: 32))
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(watch)) as? [String: Any])
        XCTAssertEqual(Set(body.keys), ["token", "orderId", "pending"])
        order.status = "delivered"
        XCTAssertNil(PushActivity(order, token: token))
        let example = Data(#"{"status":"executing","checkedAt":821692800}"#.utf8)
        let state = try JSONDecoder().decode(SwapAttributes.ContentState.self, from: example)
        XCTAssertEqual(state.checkedAt.timeIntervalSince1970, 1_800_000_000)
        XCTAssertEqual(state.title, "Swapping")
    }

    func testSwapUSDUsesFullPrecisionAndOnlyFreshRegisteredPrices() throws {
        let now = Date()
        let prices = MarketSnapshot(rates: ["ETH": "0.0005", "USD": "1", "USDC": "1"], checkedAt: now)
        let eth = try XCTUnwrap(AssetRegistry.asset(id: "ethereum.eth"))
        let usdc = try XCTUnwrap(AssetRegistry.asset(id: "base.usdc"))
        XCTAssertEqual(prices.dollarEstimate(eth, amount: "0.05", now: now), "$100.00")
        XCTAssertEqual(prices.dollarEstimate(eth, amount: "0.000000000000000001", now: now), "<$0.01")
        XCTAssertEqual(prices.dollarEstimate(usdc, amount: "9007199254740993.004999", now: now), "$9,007,199,254,740,993.00")
        XCTAssertEqual(prices.dollarEstimate(usdc, amount: "0.005", now: now), "$0.01")
        XCTAssertNil(prices.dollarEstimate(usdc, amount: "1", now: now.addingTimeInterval(91)))
        XCTAssertNil(prices.dollarEstimate(eth, amount: "1", now: now.addingTimeInterval(-1)))
        XCTAssertNil(prices.dollarEstimate(eth, amount: "1e5", now: now))
        XCTAssertNil(prices.dollarEstimate(try XCTUnwrap(AssetRegistry.asset(id: "solana.sol")), amount: "1", now: now))
        var copy = usdc
        copy.custom = true
        XCTAssertNil(prices.dollarEstimate(copy, amount: "100", now: now))
    }

    func testNetworkFilterChangesBothRowsAndTotals() async throws {
        let snapshot = MarketSnapshot(rates: ["USD": "1", "SOL": "0.01", "USDC": "1"], checkedAt: Date())
        let rows = [
            Holding(asset: try XCTUnwrap(AssetRegistry.asset(id: "solana.sol")),
                    balance: WalletBalance(units: 500_000_000, decimals: 9)),
            Holding(asset: try XCTUnwrap(AssetRegistry.asset(id: "base.usdc")),
                    balance: WalletBalance(units: 2_500_000, decimals: 6)),
            Holding(asset: try XCTUnwrap(AssetRegistry.asset(id: "ethereum.eth")), balance: nil)
        ]
        let all = Holding.totals(rows, on: nil, prices: snapshot)
        XCTAssertTrue(all.partial)
        XCTAssertEqual(all.micros, 52_500_000)
        let solana = Holding.totals(rows, on: "solana", prices: snapshot)
        XCTAssertEqual(solana.rows.map(\.id), ["solana.sol"])
        XCTAssertFalse(solana.partial)
        XCTAssertEqual(solana.micros, 50_000_000)
        XCTAssertNil(Holding.totals(rows, on: "ethereum", prices: snapshot).micros)
        XCTAssertNil(Holding.totals(rows, on: "base", prices: nil).micros)
    }

    func testLiveBitcoinAndSolanaQuotesOnly() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_QUOTE"] == "1")
        for (source, amount) in [("bitcoin.btc", "0.005"), ("solana.sol", "1")] {
            let request = QuoteRequest(from: source, to: "base.usdc", amountIn: amount)
            let quote = try await RiftClient.shared.createQuote(request)
            XCTAssertEqual(quote.from, source)
            XCTAssertEqual(quote.to, request.to)
            XCTAssertTrue(Amounts.isValid(quote.estimatedAmountOut))
            XCTAssertGreaterThan(try XCTUnwrap(quote.expiresDate), Date())
        }
    }

    func testInputChangeInvalidatesInFlightResult() async {
        let router = TestRouter()
        let vm = model(router)
        router.delayed = true
        let task = Task { await vm.fetchQuote(mode: "fast") }
        while !vm.quoteLoading { await Task.yield() }
        vm.amount = ""
        await task.value
        XCTAssertNil(vm.quote)
        XCTAssertFalse(vm.quoteLoading)
    }

    func testSwappyPausesQuotesAndOrderChecksWithoutDiscardingAFreshEstimate() async throws {
        let router = TestRouter()
        let vm = model(router)
        await vm.fetchQuote(mode: "optimal")
        _ = try await vm.createOrder(reviewedID: quoteID, toAddress: recipient, refundAddress: nil)
        let checks = router.checks
        vm.showingSwappy = true
        router.status = "funded"
        await vm.pollActiveOrders()
        await vm.fetchQuote(mode: "fast")
        XCTAssertEqual(router.checks, checks)
        XCTAssertEqual(router.quotes, 1)
        XCTAssertEqual(vm.quoteMode, "optimal")
        XCTAssertEqual(vm.store.activeOrder?.status, "awaiting_deposit")
        vm.showingSwappy = false
        vm.showingPerps = true
        await vm.pollActiveOrders()
        await vm.fetchQuote(mode: "optimal")
        XCTAssertEqual(router.checks, checks)
        XCTAssertEqual(router.quotes, 1)
        XCTAssertEqual(vm.quote?.id, quoteID)
        vm.showingPerps = false
        vm.reviewing = true
        await vm.pollActiveOrders()
        await vm.fetchQuote(mode: "fast")
        XCTAssertEqual(router.checks, checks)
        XCTAssertEqual(router.quotes, 1)
        XCTAssertEqual(vm.quote?.id, quoteID)
        vm.reviewing = false
        await vm.pollActiveOrders()
        XCTAssertEqual(vm.store.activeOrder?.status, "funded")
        router.delayed = true
        let late = Task { await vm.fetchQuote(mode: "fast") }
        while !vm.quoteLoading { await Task.yield() }
        vm.showingSwappy = true
        await late.value
        XCTAssertNil(vm.quote)
        XCTAssertFalse(vm.quoteLoading)
    }

    func testQueuedOrderCannotEncodeAfterExpiryOrSendLocalMetadata() throws {
        func body(_ expiry: Date) throws -> Data {
            try JSONEncoder().encode(CreateOrderRequest(quoteId: "quote", toAddress: recipient,
                                                        refundAddress: nil, quoteExpiresAt: expiry))
        }
        let data = try body(.distantFuture)
        XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: data),
                       ["quote_id": "quote", "to_address": recipient])
        XCTAssertThrowsError(try body(.distantPast)) { XCTAssertEqual(($0 as? RiftError)?.status, 410) }
    }

    func testOrderReadsRejectMissingFormatAndChangedDeadlines() async throws {
        let router = TestRouter()
        let vm = model(router)
        router.format = nil
        await vm.fetchQuote(mode: "optimal")
        XCTAssertNil(vm.quote)
        router.format = "formatted"
        await vm.fetchQuote(mode: "optimal")
        router.format = "raw"
        do {
            _ = try await vm.createOrder(reviewedID: quoteID, toAddress: recipient, refundAddress: nil)
            XCTFail("Unexpected order format")
        } catch {}
        XCTAssertTrue(vm.store.orders.isEmpty)
        router.format = "formatted"
        let local = try await vm.createOrder(reviewedID: quoteID, toAddress: recipient, refundAddress: nil)
        router.deadline.addTimeInterval(1800)
        let updated = await vm.pollOrder(orderId: local.orderId)
        XCTAssertNil(updated)
        XCTAssertEqual(vm.store.activeOrder?.depositDeadline, local.depositDeadline)
        XCTAssertNotNil(vm.pollErrors[local.orderId])
        XCTAssertFalse(local.acceptsDeposit(at: router.deadline.addingTimeInterval(-1810)))
    }

    func testEquivalentInputPreservesQuoteButInvalidPrecisionDoesNot() async throws {
        let vm = model(TestRouter())
        await vm.fetchQuote(mode: "fast")
        let initial = try XCTUnwrap(vm.quoteInput)
        let quote = try XCTUnwrap(vm.quote)
        vm.amount = "00.0500"
        XCTAssertEqual(vm.quoteInput, initial)
        XCTAssertEqual(vm.quote, quote)
        vm.amount = "0.05" + String(repeating: "0", count: 17)
        XCTAssertNil(vm.quoteInput)
        XCTAssertNil(vm.quote)
        vm.amount = "0.05"
        XCTAssertEqual(vm.quoteInput, initial)
        XCTAssertNil(vm.quote)
    }

    func testSavedPairRestoresDirectionAndNeverReusesAnotherAssetsAmount() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let store = GameStore(defaults: defaults)
        let vm = SwapViewModel(store: store, client: TestRouter())
        let original = vm.pair
        store.togglePair(original)
        let other = SwapPair(fromId: "base.usdc", toId: "ethereum.eth")
        vm.selectPair(other)
        vm.amount = "500"
        await vm.fetchQuote(mode: "optimal")
        XCTAssertNotNil(vm.quote)
        let restored = GameStore(defaults: defaults)
        XCTAssertEqual(restored.savedPairs, [original])
        vm.selectPair(try XCTUnwrap(restored.savedPairs.first))
        XCTAssertEqual(vm.fromId, "ethereum.eth")
        XCTAssertEqual(vm.toId, "base.usdc")
        XCTAssertTrue(vm.amount.isEmpty)
        XCTAssertNil(vm.quote)
        restored.togglePair(original)
        XCTAssertTrue(GameStore(defaults: defaults).savedPairs.isEmpty)
    }

    func testOnlyReviewedOptimalQuoteCanCreateOrder() async throws {
        let router = TestRouter()
        let vm = model(router)
        await vm.fetchQuote(mode: "fast")
        do {
            _ = try await vm.createOrder(reviewedID: quoteID, toAddress: recipient, refundAddress: nil)
            XCTFail("Fast quote was accepted")
        } catch {}
        router.expiry = Date().addingTimeInterval(-1)
        await vm.fetchQuote(mode: "optimal")
        XCTAssertNil(vm.quote)
        XCTAssertEqual(router.created, 0)
        router.expiry = Date().addingTimeInterval(600)
        await vm.fetchQuote(mode: "optimal")
        router.orderAmount = "50"
        do {
            _ = try await vm.createOrder(reviewedID: quoteID, toAddress: recipient, refundAddress: nil)
            XCTFail("Order changed the deposit amount")
        } catch {}
        XCTAssertTrue(vm.store.orders.isEmpty)
    }

    func testPaymentReservationCommitsBeforeHandoffAndRefusesDuplicatesOrFailedWrites() async throws {
        let router = TestRouter()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let vm = SwapViewModel(store: GameStore(defaults: defaults), client: router)
        await vm.fetchQuote(mode: "optimal")
        let invoice = try await vm.createOrder(reviewedID: quoteID, toAddress: recipient, refundAddress: nil)
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        let migrated = GameStore(defaults: defaults, ordersURL: file)
        let restored = try XCTUnwrap(migrated.activeOrder)
        XCTAssertEqual(restored.orderId, invoice.orderId)
        let locked = try migrated.reservePayment(restored)
        XCTAssertThrowsError(try migrated.reservePayment(restored))
        XCTAssertTrue(try XCTUnwrap(GameStore(defaults: defaults, ordersURL: file).activeOrder).walletPending == true)
        XCTAssertFalse(locked.acceptsDeposit())

        // A file cannot also be a parent directory. The failed write must not publish an in-memory reservation.
        XCTAssertTrue(vm.store.updateOrder(localId: invoice.id) { $0.walletPending = false })
        let blocked = GameStore(defaults: defaults, ordersURL: file.appending(path: "unwritable.json"))
        let original = try XCTUnwrap(blocked.activeOrder)
        XCTAssertThrowsError(try blocked.reservePayment(original)) { XCTAssertEqual($0 as? WalletError, .storage) }
        XCTAssertEqual(blocked.activeOrder, original)
        try Data("not a ledger".utf8).write(to: file)
        let damaged = GameStore(defaults: defaults, ordersURL: file)
        XCTAssertFalse(damaged.ordersReadable)
        XCTAssertFalse(damaged.addOrder(original))

        defaults.set("unreadable", forKey: "swapper.orders.v1")
        let legacy = GameStore(defaults: defaults)
        XCTAssertFalse(legacy.ordersReadable)
        XCTAssertFalse(legacy.addOrder(original))
        XCTAssertEqual(defaults.string(forKey: "swapper.orders.v1"), "unreadable")
    }

    func testTimestampsRejectCalendarRolloverAndTrailingJunk() {
        XCTAssertNil(ISO8601Parser.date("2026-02-31T00:00:00Z"))
        XCTAssertNil(ISO8601Parser.date("2026-02-28T00:00:00Z!"))
        XCTAssertEqual(ISO8601Parser.date("2026-02-28T01:00:00+01:00"), ISO8601Parser.date("2026-02-28T00:00:00Z"))
    }

    func testReviewRejectsBrokenRouteWrongModeAndUnexpectedFees() async {
        let router = TestRouter()
        let vm = model(router)
        for (before, after) in [
            (quoteID, "not-a-uuid"), ("\"route\":", "\"quote_mode\":\"fast\",\"route\":"),
            ("\"route\":", "\"integrator_fee_bps\":5,\"route\":"),
            ("\"from\":\"base.eth\"", "\"from\":\"ethereum.eth\""), ("0.0490", "0.0491"),
            ("\"delivery\"", "\"venue\""), ("\"across\"", "\"\""), ("123.50", "123.51"),
            ("123.5", "123.6"), ("0.050", "0.051"), ("\"integrator_fee\":\"0\"", "\"integrator_fee\":\"1\""),
            ("\"amount_out\":\"123.45\"", "\"amount_out\":\"123.46\"")
        ] {
            router.amendQuote = { $0.replacingOccurrences(of: before, with: after) }
            await vm.fetchQuote(mode: "optimal")
            XCTAssertNil(vm.quote, before)
        }
        XCTAssertEqual(router.created, 0)
    }

    func testChangedInvoiceOrInvalidSettlementCannotReplaceTheLastVerifiedOrder() async throws {
        let router = TestRouter()
        let vm = model(router)
        await vm.fetchQuote(mode: "optimal")
        let local = try await vm.createOrder(reviewedID: quoteID, toAddress: recipient, refundAddress: nil)
        let creation = router.createdAt
        for change in [
            { router.orderVault = orderID },
            { router.orderVault = vaultID; router.createdAt = Date().addingTimeInterval(-10).ISO8601Format() },
            { router.createdAt = creation; router.status = "unexpected" },
            { router.status = "funded"; router.fundingHash = "not-a-hash" },
            { router.fundingHash = "0x" + String(repeating: "a", count: 64); router.status = "delivered"; router.payoutHash = nil }
        ] {
            change()
            await vm.pollActiveOrders()
            XCTAssertEqual(vm.store.activeOrder, local)
            XCTAssertNotNil(vm.pollErrors[orderID])
        }
        router.status = "funded"
        await vm.pollActiveOrders()
        let accepted = vm.store.activeOrder
        XCTAssertEqual(accepted?.status, "funded")
        router.fundingHash = "0x" + String(repeating: "f", count: 64)
        await vm.pollActiveOrders()
        XCTAssertEqual(vm.store.activeOrder, accepted)
    }

    func testPendingStateSurvivesRestartAndDeliveryAwardsOnce() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let router = TestRouter()
        let vm = SwapViewModel(store: GameStore(defaults: defaults), client: router)
        await vm.fetchQuote(mode: "optimal")
        let local = try await vm.createOrder(reviewedID: quoteID, toAddress: recipient, refundAddress: nil)
        XCTAssertTrue(local.acceptsDeposit())
        XCTAssertFalse(local.acceptsDeposit(at: Date().addingTimeInterval(90000)))
        vm.store.updateOrder(localId: local.id) { $0.walletPending = true }
        let restored = SwapViewModel(store: GameStore(defaults: defaults), client: router)
        XCTAssertFalse(try XCTUnwrap(restored.store.activeOrder).acceptsDeposit())
        XCTAssertEqual(restored.store.activeOrder?.quotedVenues, ["across", "nordstern"])
        let repeatOrder = try await vm.createOrder(reviewedID: quoteID, toAddress: recipient, refundAddress: nil)
        XCTAssertEqual(local.id, repeatOrder.id)
        XCTAssertFalse(repeatOrder.acceptsDeposit())
        do {
            _ = try await vm.createOrder(reviewedID: quoteID, toAddress: recipient, refundAddress: recipient)
            XCTFail("Changed addresses were accepted for a bound quote")
        } catch { XCTAssertEqual((error as? RiftError)?.status, 409) }
        XCTAssertEqual(router.created, 1)
        let tx = "0x" + String(repeating: "aB", count: 32)
        _ = try await restored.attachDepositTx(tx, for: local)
        XCTAssertEqual(router.lastTx, tx.lowercased())
        XCTAssertNil(restored.store.activeOrder?.depositTx)
        router.status = "funded"
        await restored.pollActiveOrders()
        XCTAssertFalse(try XCTUnwrap(restored.store.activeOrder).acceptsDeposit())
        router.status = "delivered"
        await restored.pollActiveOrders()
        XCTAssertNil(restored.store.activeOrder)
        XCTAssertEqual(restored.store.orders.first?.amountOut, "123.4")
        let xp = restored.store.xp
        await restored.pollActiveOrders()
        XCTAssertEqual(restored.store.xp, xp)
    }

    func testDepositReviewCannotBeReusedForChangedOrPendingOrder() async throws {
        let vm = model(TestRouter())
        await vm.fetchQuote(mode: "optimal")
        let order = try await vm.createOrder(reviewedID: quoteID, toAddress: recipient, refundAddress: nil)
        let asset = try XCTUnwrap(AssetRegistry.asset(id: order.fromId))
        let tx = try EVMTransfer(asset: asset, sender: recipient, recipient: deposit, amount: order.amountIn, decimals: 18)
        let cost = try NetworkCost.evm(native: asset, gas: "0x5208", price: "0x1",
                                       balance: tx.value + 21_000, value: tx.value)
        let review = DepositReview(order: order, sender: recipient, transfer: .evm(tx), cost: cost, checkedAt: Date())
        try review.validate(current: order, account: recipient)
        XCTAssertThrowsError(try review.validate(current: order, account: nil))
        XCTAssertThrowsError(try review.validate(current: order, account: deposit))
        XCTAssertThrowsError(try review.validate(current: order, account: recipient, now: Date().addingTimeInterval(60))) {
            XCTAssertEqual($0 as? WalletError, .staleReview)
        }
        var changed = order
        changed.amountIn = "0.5"
        XCTAssertThrowsError(try review.validate(current: changed, account: recipient))
        changed = order
        changed.toAddress = "0x3333333333333333333333333333333333333333"
        XCTAssertThrowsError(try review.validate(current: changed, account: recipient))
        changed = order
        changed.refundAddress = recipient
        XCTAssertThrowsError(try review.validate(current: changed, account: recipient))
        changed = order
        changed.depositDeadline = Date().addingTimeInterval(864000).ISO8601Format()
        XCTAssertThrowsError(try review.validate(current: changed, account: recipient))
        changed = order
        changed.walletPending = true
        XCTAssertThrowsError(try review.validate(current: changed, account: recipient))
    }
}
