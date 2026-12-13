import SolanaSwift
import XCTest
@testable import Swapper

private final class TrackingRouter: RiftServing {
    var orders: [OrderResponse] = []
    var lastQuery: String?
    func createOrder(_ payload: CreateOrderRequest) async throws -> OrderResponse { XCTFail(); throw WalletError.invalid }
    func createQuote(_ payload: QuoteRequest) async throws -> QuoteResponse { XCTFail(); throw WalletError.invalid }
    func getOrder(id: String) async throws -> OrderResponse {
        guard let order = orders.first else { throw WalletError.rpc }
        return order
    }
    func findOrdersByDeposit(_ tx: String) async throws -> [OrderResponse] {
        lastQuery = tx
        return orders
    }
}

@MainActor
final class RecoveryTests: XCTestCase {
    private let id = "01a0e938-96a9-7d92-a5cb-bab585c2fc47"
    private let txHash = "0x" + String(repeating: "ab", count: 32)
    private let address = "0x1111111111111111111111111111111111111111"

    private func order(_ id: String, tx: String? = nil, status: String = "awaiting_deposit") -> OrderResponse {
        OrderResponse(id: id, quoteId: "q", from: "ethereum.eth", to: "base.usdc",
                      amountIn: "0.01", amountOut: nil, payoutTx: nil,
                      depositAddress: address, depositTx: tx, toAddress: address, refundAddress: nil, status: status,
                      depositDeadline: Date().addingTimeInterval(1800).ISO8601Format(), createdAt: Date().ISO8601Format(),
                      format: "formatted")
    }

    func testContactsAndFavoriteTokensAreScopedToNetworkAndPersist() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let store = GameStore(defaults: defaults)
        let eth = SavedAddress(id: UUID(), name: "Savings", chain: "ethereum", address: address)
        let base = SavedAddress(id: UUID(), name: "Savings", chain: "base", address: address)
        XCTAssertTrue(store.saveContact(eth))
        XCTAssertFalse(store.saveContact(SavedAddress(id: UUID(), name: "Other", chain: "ethereum", address: address)))
        XCTAssertTrue(store.saveContact(base))
        XCTAssertFalse(store.saveContact(SavedAddress(id: UUID(), name: "SOL", chain: "solana", address: address)))
        let token = try XCTUnwrap(AssetRegistry.asset(id: "base.usdc"))
        XCTAssertFalse(store.saveContact(SavedAddress(id: UUID(), name: "Token", chain: "base", address: try XCTUnwrap(token.address))))
        store.toggleFavorite(token)
        let reloaded = GameStore(defaults: defaults)
        XCTAssertEqual(reloaded.contacts(on: "base"), [base])
        XCTAssertEqual(reloaded.contacts(on: "ethereum"), [eth])
        XCTAssertTrue(reloaded.contacts(on: "polygon").isEmpty)
        XCTAssertEqual(reloaded.favorites, ["base.usdc"])
        XCTAssertTrue(reloaded.saveContact(SavedAddress(id: base.id, name: "Renamed", chain: "base", address: address)))
        XCTAssertEqual(reloaded.contacts.count, 2)
        reloaded.removeContact(eth.id)
        reloaded.toggleFavorite(token)
        let final = GameStore(defaults: defaults)
        XCTAssertTrue(final.favorites.isEmpty)
        XCTAssertEqual(final.contacts.map(\.name), ["Renamed"])
        final.resetAll()
        XCTAssertTrue(GameStore(defaults: defaults).contacts.isEmpty)
    }

    func testRestoreRequiresExplicitSelectionAndCannotEnableDepositsOrAwards() async throws {
        let client = TrackingRouter()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let model = SwapViewModel(store: GameStore(defaults: defaults), client: client)
        client.orders = [order(id)]
        let query = try XCTUnwrap(RecoveryQuery(" \(id.uppercased())\n"))
        let matches = try await model.lookupOrders(query)
        let tracker = try XCTUnwrap(matches.first)
        XCTAssertTrue(model.store.orders.isEmpty)
        model.store.addOrder(tracker)
        model.store.addOrder(tracker)
        let restored = GameStore(defaults: defaults)
        XCTAssertEqual(restored.orders.count, 1)
        XCTAssertFalse(try XCTUnwrap(restored.activeOrder).acceptsDeposit())
        client.orders = [order(id, tx: txHash, status: "delivered")]
        await model.pollActiveOrders()
        XCTAssertEqual(model.store.orders.first?.status, "delivered")
        XCTAssertEqual(model.store.xp, 0)
        model.store.removeTracker(tracker.localId)
        XCTAssertTrue(model.store.orders.isEmpty)
        client.orders = [order(UUID().uuidString)]
        do { _ = try await model.lookupOrders(query); XCTFail("Wrong ID") } catch {}
        client.orders = [order(id)]
        client.orders[0].format = "raw"
        do { _ = try await model.lookupOrders(query); XCTFail("Raw amounts") } catch {}
    }

    func testLookupSeparatesMultipleDepositsAndRejectsUnrelatedOrders() async throws {
        let client = TrackingRouter()
        let model = SwapViewModel(store: GameStore(defaults: UserDefaults(suiteName: UUID().uuidString)!), client: client)
        let query = try XCTUnwrap(RecoveryQuery(txHash.uppercased()))
        let empty = try await model.lookupOrders(query)
        XCTAssertTrue(empty.isEmpty)
        client.orders = [order(id, tx: txHash), order(id, tx: txHash), order(UUID().uuidString, tx: txHash), order(UUID().uuidString)]
        let matches = try await model.lookupOrders(query)
        XCTAssertEqual(matches.count, 2)
        XCTAssertEqual(client.lastQuery, txHash)
        let signature = Base58.encode(Data(repeating: 31, count: 64))
        let sol = try XCTUnwrap(RecoveryQuery(signature))
        XCTAssertTrue(sol.isTransaction(on: .solana))
        XCTAssertFalse(sol.isTransaction(on: .bitcoin))
        XCTAssertNotEqual(RecoveryQuery(signature.lowercased()), sol)
        XCTAssertNil(RecoveryQuery(address))
        XCTAssertNil(RecoveryQuery("not a transaction"))
        XCTAssertTrue(try XCTUnwrap(RecoveryQuery(String(txHash.dropFirst(2)))).isTransaction(on: .bitcoin))
    }

    func testCannotRetryIfDepositArrivedDuringConfirmation() async throws {
        let client = TrackingRouter()
        let model = SwapViewModel(store: GameStore(defaults: UserDefaults(suiteName: UUID().uuidString)!), client: client)
        let query = try XCTUnwrap(RecoveryQuery(id))
        let tracker = try LocalOrder.tracker(order(id), matching: query)
        var local = tracker
        local.trackingOnly = nil
        local.walletPending = true
        model.store.addOrder(local)
        model.store.addOrder(tracker)
        model.store.removeTracker(local.id)
        XCTAssertEqual(model.store.orders.first?.walletPending, true)
        let failed = await model.clearFailedRequest(local)
        XCTAssertFalse(failed)
        client.orders = [order(id, tx: txHash, status: "funded")]
        let cleared = await model.clearFailedRequest(local)
        XCTAssertFalse(cleared)
        XCTAssertFalse(try XCTUnwrap(model.store.orders.first).acceptsDeposit())
    }

    func testDepositLookupPausesPaymentUntilExplicitRecheckAndRejectsStaleStatus() async throws {
        let client = TrackingRouter()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let model = SwapViewModel(store: GameStore(defaults: defaults), client: client)
        var local = try LocalOrder.tracker(order(id), matching: .order(id))
        local.trackingOnly = nil
        model.store.addOrder(local)
        _ = try await model.attachDepositTx(txHash, for: local)
        let pending = try XCTUnwrap(GameStore(defaults: defaults).activeOrder)
        XCTAssertFalse(pending.acceptsDeposit())
        client.orders = [order(id)]
        let unlocked = await model.clearFailedRequest(pending)
        XCTAssertTrue(unlocked)
        XCTAssertTrue(try XCTUnwrap(model.store.activeOrder).acceptsDeposit())
        client.orders = [order(id, tx: txHash, status: "executing")]
        _ = try await model.attachDepositTx(txHash, for: local)
        client.orders = [order(id)]
        await model.pollActiveOrders()
        XCTAssertEqual(model.store.activeOrder?.status, "executing")
        XCTAssertEqual(model.store.activeOrder?.depositTx, txHash)
        XCTAssertFalse(try XCTUnwrap(model.store.activeOrder).acceptsDeposit())
    }
}
