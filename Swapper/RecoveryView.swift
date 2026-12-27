import SwiftUI

struct RecoveryView: View {
    @EnvironmentObject private var model: SwapViewModel
    @EnvironmentObject private var store: GameStore
    @Environment(\.dismiss) private var dismiss
    @FocusState private var editing: Bool
    @State private var reference = ""
    @State private var matches: [LocalOrder] = []
    @State private var message: String?
    @State private var search: RecoveryQuery?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 14) {
                        Sticker(text: "TRACKING ONLY", fill: Palette.cyan)
                        Text("Find a past swap").font(.display(26))
                        Text("Paste the Rift order ID or the transaction that paid the deposit. No wallet connection or payment is needed.")
                            .font(.subheadline.weight(.medium))
                        TextField("Order ID, hash, txid or signature", text: $reference, axis: .vertical)
                            .font(.mono(15, weight: .medium)).brutalField().lineLimit(1...5)
                            .focused($editing).autocorrectionDisabled().textInputAutocapitalization(.never)
                            .accessibilityLabel("Order ID or deposit transaction").accessibilityIdentifier("recovery-input")
                        if let message {
                            Text(message).font(.footnote.bold()).foregroundStyle(Palette.danger)
                                .accessibilityIdentifier("recovery-message")
                        }
                        ActionButton(title: search == nil ? "Find swap" : "Checking Rift", symbol: "magnifyingglass",
                                     busy: search != nil) {
                            editing = false
                            guard let query = RecoveryQuery(reference) else {
                                message = "Enter a full order ID, EVM hash, Bitcoin txid or Solana signature."
                                return
                            }
                            message = nil
                            matches = []
                            search = query
                        }.disabled(reference.isEmpty).accessibilityIdentifier("find-swap")
                    }.padding(18).brutalCard(fill: Palette.surface)
                    if matches.isEmpty {
                        Label("Use the latest Bitcoin txid after a fee bump. Solana signatures are case-sensitive.", systemImage: "info.circle")
                            .font(.footnote.weight(.medium))
                        Text("Only enter a public reference. Never enter a recovery phrase or private key.")
                            .font(.footnote.bold()).foregroundStyle(Palette.muted)
                    } else {
                        Text("Check the networks, date and recipient before adding a match. Anyone with a reference can look up a swap.")
                            .font(.subheadline.weight(.medium))
                        ForEach(matches) { order in match(order) }
                    }
                    NavigationLink { SupportView() } label: {
                        Label("Help with a swap", systemImage: "questionmark.circle.fill").font(.headline).frame(minHeight: 44)
                    }
                }.padding(20).frame(maxWidth: 560).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Palette.cream).navigationTitle("Recover a swap").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .tint(Palette.ink)
        .onChange(of: reference) { _, _ in matches = []; message = nil; search = nil }
        .task(id: search) {
            guard let query = search else { return }
            defer { if !Task.isCancelled && search == query { search = nil } }
            do {
                let results = try await model.lookupOrders(query)
                guard !Task.isCancelled, search == query else { return }
                matches = results
                if results.isEmpty { message = "Not seen yet. Check the transaction in your wallet and try again shortly. Do not pay twice." }
            } catch {
                guard !Task.isCancelled, search == query else { return }
                if let issue = error as? RiftError, issue.status == 404 {
                    message = "Order not found. Check the full ID or try the deposit transaction."
                } else { message = (error as? RiftError)?.friendlyMessage ?? "Couldn't check Rift. Try again." }
            }
        }
    }

    private func match(_ order: LocalOrder) -> some View {
        let saved = store.orders.contains { $0.orderId.lowercased() == order.orderId.lowercased() }
        return VStack(alignment: .leading, spacing: 12) {
            StatusPill(status: order.status)
            Text("\(order.amountIn) \(order.fromId) to \(order.toId)").font(.headline)
            Text(order.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.subheadline)
            Text("Recipient: \(order.toAddress ?? "-")\nOrder: \(order.orderId)").font(.mono(12)).textSelection(.enabled)
            if saved {
                Label("Already in Activity", systemImage: "checkmark.circle.fill").font(.headline)
            } else {
                ActionButton(title: "Add to Activity", symbol: "plus") {
                    if !store.addOrder(order) { message = "Couldn't add this order. Check Activity for an existing quote and check device storage." }
                }
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).brutalCard(fill: saved ? Palette.mint : Palette.surface)
    }
}

struct SupportView: View {
    var order: LocalOrder?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    Sticker(text: "FIRST CHECK", fill: Palette.yellow)
                    Text("Sent a deposit?").font(.display(25))
                    Text("Check your wallet history before doing anything else. Closing a prompt or waiting for a timeout does not cancel a payment. Never pay twice.")
                        .font(.subheadline.weight(.medium))
                    if let order {
                        StatusPill(status: order.status)
                        Text("Order: \(order.orderId)").font(.mono(13)).textSelection(.enabled)
                        CopyButton(value: order.orderId, label: "Copy order ID")
                    }
                }.padding(18).brutalCard(fill: Palette.mint)
                help("My wallet stopped responding", "Reopen the wallet and check pending requests. If a transaction exists, check its explorer and refresh Activity. Only retry after the wallet confirms a rejection or failure and nothing is pending.")
                help("Rift hasn't seen my deposit", "Check the asset, sending network and transaction status. Use Recover a swap in Activity with the deposit transaction, not the payout. For a Bitcoin fee bump use the replacement txid.")
                help("My order expired or needs help", "Do not top up an underfunded, frozen or expired order. If you sent money, contact Rift with your order ID and deposit transaction. A refund returns the sending asset, not the receiving asset.")
                help("Balances or fees won't load", "Check your connection, network and gas balance. Refresh before approving. An unavailable balance is not zero. For Bitcoin, Swapper checks only the connected address.")
                Text("Only share an order ID with trusted support. It can reveal amounts and addresses. No support agent needs your keys or recovery phrase.")
                    .font(.footnote.bold()).foregroundStyle(Palette.danger)
                Link(destination: URL(string: "https://www.rift.trade")!) {
                    Label("Visit Rift for support", systemImage: "arrow.up.right.square.fill")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(.brutal(fill: Palette.yellow))
            }.padding(20).frame(maxWidth: 560).frame(maxWidth: .infinity)
        }.background(Palette.cream).navigationTitle("Help & support").navigationBarTitleDisplayMode(.inline)
    }

    private func help(_ title: String, _ details: String) -> some View {
        DisclosureGroup {
            Text(details).font(.subheadline).padding(.bottom, 14)
        } label: {
            Text(title).font(.headline).frame(minHeight: 48)
        }.padding(.horizontal, 14).brutalCard(fill: Palette.surface, radius: 14, shadow: 3)
    }
}
