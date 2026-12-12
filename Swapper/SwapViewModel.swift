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

    @Published var fromId: String = "ethereum.eth"
    @Published var toId: String = "base.usdc"
    @Published var amount: String = "0.5"

    @Published var quote: QuoteResponse?
    @Published var quoteLoading: Bool = false
    @Published var quoteError: RiftError?
    @Published var quoteMode: String = "fast"

    @Published var toasts: [Toast] = []
    @Published var celebration: Bool = false

    private var quoteSeq = UUID()

    init(store: GameStore) {
        self.store = store
    }

    var fromAsset: Asset? { store.asset(id: fromId) }
    var toAsset: Asset? { store.asset(id: toId) }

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

    func fetchQuote(mode: String) async {
        guard Amounts.isValid(amount), fromId.lowercased() != toId.lowercased() else { return }
        let seq = UUID()
        quoteSeq = seq
        quoteLoading = true
        quoteError = nil
        let request = QuoteRequest(
            from: fromId, to: toId,
            amountIn: amount.trimmingCharacters(in: .whitespaces),
            quoteMode: mode
        )
        do {
            let result = try await RiftClient.shared.createQuote(request)
            guard seq == quoteSeq else { return }
            quote = result
            quoteMode = mode
            quoteLoading = false
            store.awardQuote(id: result.id)
        } catch is CancellationError {
            return
        } catch let err as RiftError {
            guard seq == quoteSeq else { return }
            quote = nil
            quoteError = err
            quoteLoading = false
        } catch {
            guard seq == quoteSeq else { return }
            quote = nil
            quoteError = .network(error.localizedDescription)
            quoteLoading = false
        }
    }

    func sameAssetError() -> Bool {
        fromId.lowercased() == toId.lowercased()
    }

    // MARK: ordering

    func createOrder(toAddress: String, refundAddress: String?) async throws -> LocalOrder {
        guard let quote else {
            throw RiftError.http(status: 410, message: "Quote expired — grab a fresh quote.")
        }
        let resp = try await RiftClient.shared.createOrder(
            CreateOrderRequest(quoteId: quote.id, toAddress: toAddress, refundAddress: refundAddress)
        )
        let fromA = store.asset(id: resp.from)
        let toA = store.asset(id: resp.to)
        let local = LocalOrder(
            localId: UUID().uuidString,
            orderId: resp.id,
            quoteId: resp.quoteId ?? quote.id,
            fromId: resp.from,
            toId: resp.to,
            fromKind: fromA?.kind.rawValue,
            toKind: toA?.kind.rawValue,
            amountIn: resp.amountIn,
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
            createdAt: Date()
        )
        store.addOrder(local)
        store.awardOrderCreated(orderId: resp.id)
        addToast(.success, "Order created! Send the deposit to start the quest.")
        return local
    }

    // MARK: polling / tracking

    func pollOrder(orderId: String) async {
        guard let record = store.orders.first(where: { $0.orderId == orderId }) else { return }
        do {
            let resp = try await RiftClient.shared.getOrder(id: orderId)
            apply(resp, to: record)
        } catch {
            // Transient poll errors are silent; the loop retries.
        }
    }

    func pollActiveOrders() async {
        let active = store.orders.filter { !$0.isTerminal }
        for order in active {
            await pollOrder(orderId: order.orderId)
            if Task.isCancelled { return }
        }
    }

    private func apply(_ resp: OrderResponse, to record: LocalOrder) {
        let previous = record.status
        var grantedXP = 0
        if resp.status == "delivered", previous != "delivered", !record.xpAwardedDelivered {
            grantedXP = store.awardDelivered(
                orderId: record.orderId, fromId: record.fromId,
                toId: record.toId, hopCount: record.hopCount
            )
        }
        store.updateOrder(localId: record.localId) { o in
            o.status = resp.status
            if let v = resp.amountOut { o.amountOut = v }
            if let v = resp.payoutTx { o.payoutTx = v }
            if let v = resp.depositTx { o.depositTx = v }
            if let v = resp.refundAddress { o.refundAddress = v }
            if resp.status == "delivered" { o.xpAwardedDelivered = true }
        }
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

    /// Attach a manually-sent deposit tx; returns the local order to show.
    func attachDepositTx(_ tx: String, for order: LocalOrder) async -> LocalOrder? {
        let trimmed = tx.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        do {
            let found = try await RiftClient.shared.findOrdersByDeposit(trimmed)
            if found.isEmpty {
                addToast(.info, "Rift hasn't seen that transaction paying a deposit address yet. (A Bitcoin fee-bump replaces the txid — attach the new one if that happens.)")
                store.updateOrder(localId: order.localId) { $0.depositTx = trimmed }
                return store.order(localId: order.localId)
            }
            if let match = found.first(where: { $0.id == order.orderId }) {
                store.updateOrder(localId: order.localId) { $0.depositTx = trimmed }
                addToast(.success, "Deposit transaction attached — tracking your order.")
                await pollOrder(orderId: order.orderId)
                return store.order(localId: order.localId)
            }
            let resp = found[0]
            let fromA = store.asset(id: resp.from)
            let toA = store.asset(id: resp.to)
            let local = LocalOrder(
                localId: UUID().uuidString,
                orderId: resp.id,
                quoteId: resp.quoteId,
                fromId: resp.from,
                toId: resp.to,
                fromKind: fromA?.kind.rawValue,
                toKind: toA?.kind.rawValue,
                amountIn: resp.amountIn,
                amountOut: resp.amountOut,
                estimatedOut: nil,
                hopCount: 0,
                status: resp.status,
                depositAddress: resp.depositAddress,
                depositDeadline: resp.depositDeadline,
                depositTx: resp.depositTx ?? trimmed,
                payoutTx: resp.payoutTx,
                toAddress: resp.toAddress,
                refundAddress: resp.refundAddress,
                createdAt: Date()
            )
            store.addOrder(local)
            addToast(.success, "Found the order funded by that transaction — now tracking it.")
            await pollOrder(orderId: resp.id)
            return store.order(localId: local.localId)
        } catch {
            addToast(.error, "Could not look up that transaction. Try again in a few seconds.")
            return store.order(localId: order.localId)
        }
    }
}
