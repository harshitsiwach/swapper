import Foundation
import SwiftUI

struct Toast: Identifiable {
    let id = UUID()
    var type: ToastType
    var message: String

    enum ToastType { case success, error, info }
}

@MainActor
final class SwapViewModel: ObservableObject {
    let store: GameStore

    @Published var fromId = "ethereum.eth" { didSet { if fromId != oldValue { invalidate() } } }
    @Published var toId = "base.usdc" { didSet { if toId != oldValue { invalidate() } } }
    @Published var amount = "0.05" {
        didSet {
            if amount != oldValue, inputError != nil || Amounts.canonical(amount) != Amounts.canonical(oldValue) {
                invalidate()
            }
        }
    }

    @Published private(set) var quote: QuoteResponse?
    @Published private(set) var quoteLoading: Bool = false
    @Published private(set) var quoteError: RiftError?
    @Published private(set) var quoteMode: String = "fast"
    @Published private(set) var draftVersion = 0
    @Published var reviewing = false {
        didSet { if reviewing { pollSequence.removeAll() } }
    }
    var exploring: Bool { showingSwappy || showingRadar || showingPerps || showingAgents }
    var foregroundReadsPaused: Bool { exploring || reviewing }
    @Published var showingAgents = false {
        didSet { if showingAgents { pauseReads() } }
    }
    @Published var showingPerps = false {
        didSet { if showingPerps { pauseReads() } }
    }
    @Published var showingSwappy = false {
        didSet { if showingSwappy { pauseReads() } }
    }
    @Published var showingRadar = false {
        didSet { if showingRadar { pauseReads() } }
    }

    func openPractice(_ shortcut: PracticeShortcut) {
        switch shortcut {
        case .agents: showingAgents = true
        case .perps: showingPerps = true
        }
    }

    private func pauseReads() {
        // Discard late reads, not a completed quote Swappy can explain.
        if quoteLoading { invalidate() }
        pollSequence.removeAll()
    }

    @Published var toasts: [Toast] = []
    @Published var celebration: Bool = false

    private var quoteSeq = UUID()
    private let client: RiftServing
    private var creating = false
    private var pollSequence: [String: UUID] = [:]
    @Published private(set) var pollErrors: [String: String] = [:]

    init(store: GameStore, client: RiftServing = RiftClient.shared) {
        self.store = store
        self.client = client
    }

    var fromAsset: Asset? { store.asset(id: fromId) }
    var toAsset: Asset? { store.asset(id: toId) }
    var pair: SwapPair { SwapPair(fromId: fromId, toId: toId) }

    func selectPair(_ pair: SwapPair) {
        // A previous quantity can mean something very different in the new asset.
        if pair.fromId != fromId { amount = "" }
        fromId = pair.fromId
        toId = pair.toId
    }

    func repeatDelivered(_ order: LocalOrder) -> Bool {
        guard order.status == "delivered", order.trackingOnly != true,
              let from = AssetRegistry.asset(id: order.fromId), let to = AssetRegistry.asset(id: order.toId),
              from != to, let value = Amounts.canonical(order.amountIn) else { return false }
        useDraft(SwapDraft(from: from, to: to, amount: value))
        return true
    }

    func useDraft(_ draft: SwapDraft) {
        selectPair(draft.pair)
        amount = draft.amount
        refreshEstimate()
    }

    // Keep manual refreshes in the same cancellable view task as typed quotes.
    func refreshEstimate() {
        invalidate()
        draftVersion += 1
    }

    func addToast(_ type: Toast.ToastType, _ message: String) {
        let toast = Toast(type: type, message: message)
        toasts.append(toast)
        if toasts.count > 4 { toasts.removeFirst(toasts.count - 4) }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            toasts.removeAll { $0.id == toast.id }
        }
    }

    func dismissToast(_ toast: Toast) {
        toasts.removeAll { $0.id == toast.id }
    }

    // MARK: quoting

    var inputError: String? {
        guard let fromAsset, toAsset != nil, !AssetRegistry.sameID(fromId, toId) else {
            return "Choose two different assets."
        }
        guard Amounts.isValid(amount) else { return "Enter a positive amount." }
        if let decimals = fromAsset.decimals, (try? Amounts.baseUnitsString(amount, decimals: decimals)) == nil {
            return "\(fromAsset.ticker) supports up to \(decimals) decimal places."
        }
        return nil
    }

    func invalidate() {
        quoteSeq = UUID()
        quote = nil
        quoteError = nil
        quoteLoading = false
        quoteMode = "fast"
    }

    var quoteInput: QuoteRequest? {
        guard inputError == nil, let value = Amounts.canonical(amount) else { return nil }
        return QuoteRequest(from: fromId, to: toId, amountIn: value)
    }

    func fetchQuote(mode: String) async {
        guard !exploring, !reviewing || mode == "optimal", var request = quoteInput,
              !creating, !Task.isCancelled else { return }
        request.quoteMode = mode
        request.includeCandidates = mode == "optimal" ? true : nil
        let seq = UUID()
        quoteSeq = seq
        quoteLoading = true
        quote = nil
        quoteError = nil
        quoteMode = mode
        defer { if seq == quoteSeq { quoteLoading = false } }
        do {
            let result = try await client.createQuote(request)
            guard seq == quoteSeq, !Task.isCancelled else { return }
            guard result.matches(request) else {
                throw RiftError.decoding("Rift returned a different or expired quote. Refresh before continuing.")
            }
            quote = result
            store.awardQuote(id: result.id)
        } catch is CancellationError {
            return
        } catch let err as RiftError {
            guard seq == quoteSeq else { return }
            quote = nil
            quoteError = err
        } catch {
            guard seq == quoteSeq else { return }
            quote = nil
            quoteError = .network(error.localizedDescription)
        }
    }

    // MARK: ordering

    func createOrder(reviewedID: String, toAddress: String, refundAddress: String?) async throws -> LocalOrder {
        guard store.ordersReadable else { throw WalletError.storage }
        guard !exploring, !creating, !quoteLoading, let quote, quoteMode == "optimal",
              quote.id == reviewedID, let expiry = quote.expiresDate, expiry > Date(),
              inputError == nil, let fromAsset, let toAsset,
              let input = Amounts.canonical(amount),
              quote.matches(QuoteRequest(from: fromId, to: toId, amountIn: input, quoteMode: "optimal")) else {
            throw RiftError.http(status: 410, message: "Quote expired — grab a fresh quote.")
        }
        guard toAddress == toAddress.trimmingCharacters(in: .whitespacesAndNewlines),
              AddressValidator.isValid(chainId: toAsset.chain, address: toAddress),
              refundAddress.map({ $0 == $0.trimmingCharacters(in: .whitespacesAndNewlines) &&
                  AddressValidator.isValid(chainId: fromAsset.chain, address: $0) }) ?? true else {
            throw RiftError.decoding("Check the destination and refund addresses.")
        }
        if let existing = store.orders.first(where: { $0.quoteId?.lowercased() == reviewedID.lowercased() }) {
            guard existing.trackingOnly != true, AssetRegistry.sameID(existing.fromId, fromId),
                  AssetRegistry.sameID(existing.toId, toId), Amounts.canonical(existing.amountIn) == Amounts.canonical(amount),
                  OrderResponse.sameAddress(existing.toAddress, toAddress), OrderResponse.sameAddress(existing.refundAddress, refundAddress) else {
                throw RiftError.http(status: 409, message: "Quote already used. Check Activity before continuing.")
            }
            return existing
        }
        creating = true
        defer { creating = false }
        let resp = try await client.createOrder(
            CreateOrderRequest(quoteId: quote.id, toAddress: toAddress, refundAddress: refundAddress, quoteExpiresAt: expiry)
        )
        let details = try resp.verified()
        guard resp.quoteId == quote.id,
              AssetRegistry.sameID(resp.from, quote.from), AssetRegistry.sameID(resp.to, quote.to),
              details.amount == Amounts.canonical(quote.amountIn),
              OrderResponse.sameAddress(resp.toAddress, toAddress),
              OrderResponse.sameAddress(resp.refundAddress, refundAddress),
              let deadline = ISO8601Parser.date(resp.depositDeadline),
              resp.status != "awaiting_deposit" || deadline > Date() else {
            throw RiftError.decoding("Order details differ from the review. Do not deposit. Contact Rift with order \(resp.id).")
        }
        guard !store.orders.contains(where: {
            $0.orderId.lowercased() == resp.id.lowercased() || $0.quoteId?.lowercased() == reviewedID.lowercased()
        }) else {
            throw RiftError.decoding("This order is already in Activity. Check it before continuing.")
        }
        let local = LocalOrder(
            localId: UUID().uuidString,
            orderId: resp.id,
            quoteId: resp.quoteId,
            fromId: fromAsset.id,
            toId: toAsset.id,
            fromKind: fromAsset.kind.rawValue,
            toKind: toAsset.kind.rawValue,
            amountIn: details.amount,
            amountOut: resp.amountOut,
            estimatedOut: quote.estimatedAmountOut,
            hopCount: quote.venueSteps.count,
            status: resp.status,
            depositAddress: resp.depositAddress,
            depositDeadline: resp.depositDeadline,
            depositTx: resp.depositTx,
            payoutTx: resp.payoutTx,
            toAddress: resp.toAddress,
            refundAddress: resp.refundAddress,
            createdAt: details.created,
            quotedVenues: quote.venues,
            vaultId: resp.vaultId,
            riftCreatedAt: resp.createdAt
        )
        guard store.addOrder(local) else {
            throw RiftError.decoding("Couldn't save order \(resp.id). Do not deposit. Keep this ID for recovery and check storage.")
        }
        store.awardOrderCreated(orderId: resp.id)
        return local
    }

    // MARK: polling / tracking

    func lookupOrders(_ query: RecoveryQuery) async throws -> [LocalOrder] {
        let responses: [OrderResponse]
        if case .order(let id) = query {
            responses = [try await client.getOrder(id: id)]
        } else {
            responses = try await client.findOrdersByDeposit(query.value)
        }
        try Task.checkCancellation()
        let results = responses.compactMap { try? LocalOrder.tracker($0, matching: query) }
        guard Set(results.map { $0.orderId.lowercased() }).count == results.count,
              Set(results.map { $0.quoteId?.lowercased() }).count == results.count else {
            throw RiftError.decoding("Rift returned duplicate order details. Check the reference or contact support.")
        }
        if !responses.isEmpty && results.isEmpty {
            throw RiftError.decoding("No matching formatted order could be verified. Check the reference or contact Rift.")
        }
        return results
    }

    @discardableResult
    func pollOrder(orderId: String) async -> LocalOrder? {
        guard !foregroundReadsPaused, !Task.isCancelled,
              let record = store.orders.first(where: { $0.orderId == orderId }), !record.isTerminal else { return nil }
        let sequence = UUID()
        pollSequence[orderId] = sequence
        defer { if pollSequence[orderId] == sequence { pollSequence[orderId] = nil } }
        do {
            let resp = try await client.getOrder(id: orderId)
            guard !Task.isCancelled, pollSequence[orderId] == sequence, let current = store.order(localId: record.localId),
                  current == record else { return nil }
            guard resp.matches(current) else {
                throw RiftError.decoding("Order details changed. Do not send funds. Contact Rift support.")
            }
            if pollErrors[orderId] != nil { pollErrors[orderId] = nil }
            try apply(resp, to: current)
            if let updated = store.order(localId: current.localId) {
                await LiveSwap.sync(updated)
            }
            return store.order(localId: current.localId)
        } catch {
            if !Task.isCancelled && pollSequence[orderId] == sequence {
                pollErrors[orderId] = error.localizedDescription
            }
            return nil
        }
    }

    func pollActiveOrders() async {
        let active = store.orders.filter { !$0.isTerminal }
        for order in active {
            if pollSequence[order.orderId] == nil { await pollOrder(orderId: order.orderId) }
            if Task.isCancelled { return }
        }
    }

    private func apply(_ resp: OrderResponse, to record: LocalOrder) throws {
        let previous = record.status
        let saved = store.updateOrder(localId: record.localId) { o in
            o.status = resp.status
            o.vaultId = resp.vaultId
            o.riftCreatedAt = resp.createdAt
            if let v = resp.amountOut { o.amountOut = v }
            if let v = resp.payoutTx { o.payoutTx = v }
            if let v = resp.depositTx { o.depositTx = v; o.walletPending = false }
            if o.refundAddress == nil { o.refundAddress = resp.refundAddress }
            if resp.status == "delivered" { o.xpAwardedDelivered = true }
        }
        guard saved else { throw WalletError.storage }
        if record.trackingOnly == true { return }
        if resp.status == "delivered", previous != "delivered" {
            let grantedXP = record.xpAwardedDelivered ? 0 : store.awardDelivered(
                orderId: record.orderId, fromId: record.fromId, toId: record.toId, hopCount: record.hopCount
            )
            celebration = true
            addToast(.success, "Delivered! \(Amounts.formatted(resp.amountOut, maxFrac: 6)) arrived. +\(grantedXP) XP")
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                celebration = false
            }
        } else if resp.status == "refunded", previous != "refunded" {
            addToast(.info, "That order was refunded to the refund address.")
        } else if (resp.status == "frozen" || resp.status == "underfunded"), previous != resp.status {
            addToast(.error, "\(resp.status == "frozen" ? "Order frozen" : "Order underfunded") — contact Rift support from rift.trade with your order id.")
        }
        checkAchievements()
    }

    func checkAchievements() {
        for a in store.refreshAchievements() {
            addToast(.success, "Achievement unlocked: \(a.name) ★ \(a.desc)")
        }
    }

    func chooseManualPayment(_ order: LocalOrder) async throws {
        guard order.unpaid(), let current = await pollOrder(orderId: order.orderId),
              current == order, current.unpaid() else { throw WalletError.invalid }
        guard store.updateOrder(localId: current.id, mutate: { $0.manualOnly = true }) else { throw WalletError.storage }
    }

    func attachDepositTx(_ tx: String, for order: LocalOrder) async throws -> String {
        guard let saved = store.order(localId: order.localId), saved.orderId == order.orderId, saved.trackingOnly != true,
              saved.status == "awaiting_deposit", let from = store.asset(id: saved.fromId), let query = RecoveryQuery(tx),
              query.isTransaction(on: from.chainMeta.type),
              from.chain == "bitcoin" || (saved.submittedTx ?? saved.depositTx).map({ RecoveryQuery($0) == query }) ?? true else {
            return "Check the sending network and enter the full deposit transaction ID."
        }
        // An empty or interrupted lookup is not evidence that the wallet failed.
        guard store.updateOrder(localId: order.localId, mutate: { current in
            if current.unpaid() { current.walletPending = true }
        }) else { throw WalletError.storage }
        guard let pending = store.order(localId: order.localId) else { throw WalletError.invalid }
        let found = try await client.findOrdersByDeposit(query.value)
        try Task.checkCancellation()
        if found.isEmpty { return "Not seen yet. Do not resend. For a Bitcoin fee bump, use the replacement txid." }
        let results = found.filter { $0.id == pending.orderId }
        guard results.count == 1, let match = results.first, store.order(localId: order.localId) == pending,
              match.matches(pending), query.matches(match, chain: from.chainMeta.type) else {
            return "This transaction doesn't match the current order."
        }
        pollSequence[order.orderId] = nil
        pollErrors[order.orderId] = nil
        try apply(match, to: pending)
        if let updated = store.order(localId: pending.id) { await LiveSwap.sync(updated) }
        if match.status == "awaiting_deposit" {
            return "Deposit located. Waiting for confirmation from Rift. Do not send again."
        }
        return "Transaction found. Tracking this order."
    }

    func clearFailedRequest(_ order: LocalOrder) async -> Bool {
        guard order.walletPending == true, order.submittedTx == nil, order.trackingOnly != true,
              var fresh = await pollOrder(orderId: order.orderId), fresh == order else { return false }
        fresh.walletPending = false
        guard fresh.unpaid() else { return false }
        return store.updateOrder(localId: fresh.id) { $0.walletPending = false }
    }
}
