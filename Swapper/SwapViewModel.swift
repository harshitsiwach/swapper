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
        invalidate()
        selectPair(draft.pair)
        amount = draft.amount
        // A repeat of the currently selected amount must still start a new quote.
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
        guard var request = quoteInput, !creating, !Task.isCancelled else { return }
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
            guard (result.format ?? "formatted") == request.format,
                  AssetRegistry.sameID(result.from, request.from), AssetRegistry.sameID(result.to, request.to),
                  Amounts.canonical(result.amountIn) == request.amountIn, Amounts.isValid(result.estimatedAmountOut),
                  !result.id.isEmpty, (result.expiresDate ?? .distantPast) > Date() else {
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
        guard !creating, !quoteLoading, let quote, quoteMode == "optimal",
              quote.id == reviewedID, (quote.expiresDate ?? .distantPast) > Date(),
              inputError == nil, let fromAsset, let toAsset,
              AssetRegistry.sameID(quote.from, fromId), AssetRegistry.sameID(quote.to, toId),
              Amounts.canonical(quote.amountIn) == Amounts.canonical(amount) else {
            throw RiftError.http(status: 410, message: "Quote expired — grab a fresh quote.")
        }
        guard AddressValidator.isValid(chainId: toAsset.chain, address: toAddress),
              refundAddress.map({ AddressValidator.isValid(chainId: fromAsset.chain, address: $0) }) ?? true else {
            throw RiftError.decoding("Check the destination and refund addresses.")
        }
        creating = true
        defer { creating = false }
        let resp = try await client.createOrder(
            CreateOrderRequest(quoteId: quote.id, toAddress: toAddress, refundAddress: refundAddress)
        )
        guard resp.quoteId == quote.id, !resp.id.isEmpty,
              AssetRegistry.sameID(resp.from, quote.from), AssetRegistry.sameID(resp.to, quote.to),
              Amounts.canonical(resp.amountIn) == Amounts.canonical(quote.amountIn),
              Self.sameAddress(resp.toAddress, toAddress),
              Self.sameAddress(resp.refundAddress, refundAddress),
              AddressValidator.isValid(chainId: fromAsset.chain, address: resp.depositAddress),
              ISO8601Parser.date(resp.depositDeadline) != nil else {
            throw RiftError.decoding("Order details differ from the review. Do not deposit. Contact Rift with order \(resp.id).")
        }
        if let existing = store.orders.first(where: { $0.orderId == resp.id }) { return existing }
        let local = LocalOrder(
            localId: UUID().uuidString,
            orderId: resp.id,
            quoteId: resp.quoteId ?? quote.id,
            fromId: fromAsset.id,
            toId: toAsset.id,
            fromKind: fromAsset.kind.rawValue,
            toKind: toAsset.kind.rawValue,
            amountIn: Amounts.canonical(resp.amountIn) ?? resp.amountIn,
            amountOut: resp.amountOut,
            estimatedOut: quote.estimatedAmountOut,
            hopCount: quote.venueSteps.count,
            status: resp.status,
            depositAddress: resp.depositAddress,
            depositDeadline: resp.depositDeadline,
            depositTx: resp.depositTx,
            payoutTx: resp.payoutTx,
            toAddress: resp.toAddress ?? toAddress,
            refundAddress: resp.refundAddress,
            createdAt: Date(),
            quotedVenues: quote.venues
        )
        store.addOrder(local)
        store.awardOrderCreated(orderId: resp.id)
        return local
    }

    private static func sameAddress(_ a: String?, _ b: String?) -> Bool {
        if let a, let b, a.hasPrefix("0x") { return a.lowercased() == b.lowercased() }
        return a == b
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
        var ids = Set<String>()
        let results = responses.compactMap { try? LocalOrder.tracker($0, matching: query) }
            .filter { ids.insert($0.orderId.lowercased()).inserted }
        if !responses.isEmpty && results.isEmpty {
            throw RiftError.decoding("No matching formatted order could be verified. Check the reference or contact Rift.")
        }
        return results
    }

    @discardableResult
    func pollOrder(orderId: String) async -> LocalOrder? {
        guard let record = store.orders.first(where: { $0.orderId == orderId }), !record.isTerminal else { return nil }
        let sequence = UUID()
        pollSequence[orderId] = sequence
        defer { if pollSequence[orderId] == sequence { pollSequence[orderId] = nil } }
        do {
            let resp = try await client.getOrder(id: orderId)
            guard !Task.isCancelled, pollSequence[orderId] == sequence, let current = store.order(localId: record.localId),
                  !current.isTerminal else { return nil }
            guard !(resp.status == "awaiting_deposit" && current.status != "awaiting_deposit"),
                  !(resp.status == "funded" && current.status == "executing") else {
                throw RiftError.decoding("Rift returned an older status. Keeping the last confirmed update. Refresh shortly.")
            }
            guard resp.id == current.orderId, resp.quoteId == current.quoteId,
                  Self.sameAddress(resp.depositAddress, current.depositAddress),
                  Self.sameAddress(resp.toAddress, current.toAddress),
                  Self.sameAddress(resp.refundAddress, current.refundAddress) || resp.status != "awaiting_deposit",
                  AssetRegistry.sameID(resp.from, current.fromId), AssetRegistry.sameID(resp.to, current.toId),
                  Amounts.canonical(resp.amountIn) == Amounts.canonical(current.amountIn) else {
                throw RiftError.decoding("Order details changed. Do not send funds. Contact Rift support.")
            }
            if pollErrors[orderId] != nil { pollErrors[orderId] = nil }
            apply(resp, to: current)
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

    private func apply(_ resp: OrderResponse, to record: LocalOrder) {
        let previous = record.status
        var grantedXP = 0
        if resp.status == "delivered", previous != "delivered", !record.xpAwardedDelivered, record.trackingOnly != true {
            grantedXP = store.awardDelivered(
                orderId: record.orderId, fromId: record.fromId,
                toId: record.toId, hopCount: record.hopCount
            )
        }
        store.updateOrder(localId: record.localId) { o in
            o.status = resp.status
            o.depositDeadline = resp.depositDeadline
            if let v = resp.amountOut { o.amountOut = v }
            if let v = resp.payoutTx { o.payoutTx = v }
            if let v = resp.depositTx { o.depositTx = v; o.walletPending = false }
            if let v = resp.refundAddress { o.refundAddress = v }
            if resp.status == "delivered" { o.xpAwardedDelivered = true }
        }
        if record.trackingOnly == true { return }
        if resp.status == "delivered", previous != "delivered" {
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

    func attachDepositTx(_ tx: String, for order: LocalOrder) async throws -> String {
        guard order.trackingOnly != true, let from = store.asset(id: order.fromId), let query = RecoveryQuery(tx),
              query.isTransaction(on: from.chainMeta.type) else {
            return "Check the sending network and enter the full deposit transaction ID."
        }
        // An empty or interrupted lookup is not evidence that the wallet failed.
        store.updateOrder(localId: order.localId) { current in
            if current.acceptsDeposit() { current.walletPending = true }
        }
        let found = try await client.findOrdersByDeposit(query.value)
        if found.isEmpty { return "Not seen yet. Do not resend. For a Bitcoin fee bump, use the replacement txid." }
        guard found.contains(where: {
            $0.id == order.orderId && $0.quoteId == order.quoteId && query.matches($0, chain: from.chainMeta.type)
                && Self.sameAddress($0.depositAddress, order.depositAddress) && AssetRegistry.sameID($0.from, order.fromId)
        }) else {
            return "This transaction doesn't match the current order."
        }
        store.updateOrder(localId: order.localId) { current in
            if current.status == "awaiting_deposit", current.depositTx == nil {
                current.depositTx = query.value
                current.walletPending = false
            }
        }
        guard let current = await pollOrder(orderId: order.orderId),
              current.status != "awaiting_deposit" else {
            return "Deposit located. Waiting for confirmation from Rift. Do not send again."
        }
        return "Transaction found. Tracking this order."
    }

    func clearFailedRequest(_ order: LocalOrder) async -> Bool {
        guard order.trackingOnly != true, order.status == "awaiting_deposit", order.depositTx == nil,
              order.walletPending == true || order.submittedTx != nil,
              let fresh = await pollOrder(orderId: order.orderId), fresh.status == "awaiting_deposit",
              fresh.walletPending == order.walletPending, fresh.submittedTx == order.submittedTx,
              fresh.depositTx == nil, fresh.localId == order.localId,
              (ISO8601Parser.date(fresh.depositDeadline) ?? .distantPast) > Date() else { return false }
        store.updateOrder(localId: fresh.id) { $0.walletPending = false; $0.submittedTx = nil }
        return true
    }
}
