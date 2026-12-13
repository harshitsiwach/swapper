import ActivityKit
import SwiftUI
import XCTest
@testable import Swapper

private let recipient = "0x1111111111111111111111111111111111111111"
private let deposit = "0x2222222222222222222222222222222222222222"

private final class TestRouter: RiftServing {
    var created = 0
    var status = "awaiting_deposit"
    var expiry = Date().addingTimeInterval(600)
    var orderAmount = "0.05"
    var delayed = false
    var lastTx = ""

    func createQuote(_ request: QuoteRequest) async throws -> QuoteResponse {
        if delayed { try await Task.sleep(for: .milliseconds(70)) }
        let steps = try JSONDecoder().decode([RouteStep].self, from: Data(
            #"[{"type":"venue","venue":"across"},{"type":"venue","venue":"nordstern"},{"type":"delivery"}]"#.utf8))
        return QuoteResponse(id: "quote", from: request.from, to: request.to,
                             amountIn: request.amountIn, estimatedAmountOut: "123.45", estimatedExecutionCost: "0.05",
                             route: steps, expiresAt: expiry.ISO8601Format())
    }

    func createOrder(_ payload: CreateOrderRequest) async throws -> OrderResponse {
        created += 1
        XCTAssertEqual(payload.quoteId, "quote")
        XCTAssertEqual(payload.toAddress, recipient)
        return try await getOrder(id: "order")
    }

    func getOrder(id: String) async throws -> OrderResponse {
        OrderResponse(id: id, quoteId: "quote", from: "ethereum.eth", to: "base.usdc",
                      amountIn: orderAmount, amountOut: status == "delivered" ? "123.4" : nil, payoutTx: nil,
                      depositAddress: deposit, depositTx: status == "awaiting_deposit" ? nil : "seen",
                      toAddress: recipient, refundAddress: nil, status: status,
                      depositDeadline: Date().addingTimeInterval(86400).ISO8601Format(), createdAt: nil)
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
        var order = try await vm.createOrder(reviewedID: "quote", toAddress: recipient, refundAddress: nil)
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
        var order = try await vm.createOrder(reviewedID: "quote", toAddress: recipient, refundAddress: nil)
        let url = try XCTUnwrap(URL(string: "swapper-ios://activity/\(order.id)"))
        XCTAssertEqual(LiveSwap.destination(url), order.id)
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
        order.status = "executing"
        XCTAssertEqual(LiveSwap.content(order).state.stage, 3)
        for state in ["delivered", "expired", "underfunded", "frozen", "refunded"] {
            order.status = state
            XCTAssertNil(LiveSwap.content(order).staleDate)
            XCTAssertEqual(LiveSwap.content(order).state.stage == 4, state == "delivered")
        }
    }

    func testReceiptOnlyUsesPublicPairAndConfirmedDelivery() async throws {
        let vm = model(TestRouter())
        await vm.fetchQuote(mode: "optimal")
        var order = try await vm.createOrder(reviewedID: "quote", toAddress: recipient, refundAddress: nil)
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
        var order = try await vm.createOrder(reviewedID: "quote", toAddress: recipient, refundAddress: nil)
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
            _ = try await vm.createOrder(reviewedID: "quote", toAddress: recipient, refundAddress: nil)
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
            _ = try await vm.createOrder(reviewedID: "quote", toAddress: recipient, refundAddress: nil)
            XCTFail("Order changed the deposit amount")
        } catch {}
        XCTAssertTrue(vm.store.orders.isEmpty)
    }

    func testPendingStateSurvivesRestartAndDeliveryAwardsOnce() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let router = TestRouter()
        let vm = SwapViewModel(store: GameStore(defaults: defaults), client: router)
        await vm.fetchQuote(mode: "optimal")
        let local = try await vm.createOrder(reviewedID: "quote", toAddress: recipient, refundAddress: nil)
        XCTAssertTrue(local.acceptsDeposit())
        XCTAssertFalse(local.acceptsDeposit(at: Date().addingTimeInterval(90000)))
        vm.store.updateOrder(localId: local.id) { $0.walletPending = true }
        let restored = SwapViewModel(store: GameStore(defaults: defaults), client: router)
        XCTAssertFalse(try XCTUnwrap(restored.store.activeOrder).acceptsDeposit())
        XCTAssertEqual(restored.store.activeOrder?.quotedVenues, ["across", "nordstern"])
        let repeatOrder = try await vm.createOrder(reviewedID: "quote", toAddress: recipient, refundAddress: nil)
        XCTAssertEqual(local.id, repeatOrder.id)
        XCTAssertFalse(repeatOrder.acceptsDeposit())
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
        let order = try await vm.createOrder(reviewedID: "quote", toAddress: recipient, refundAddress: nil)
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
        changed.walletPending = true
        XCTAssertThrowsError(try review.validate(current: changed, account: recipient))
    }
}
