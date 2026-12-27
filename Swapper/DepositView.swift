import SwiftUI

struct DepositView: View {
    @ObservedObject var viewModel: SwapViewModel
    let localId: String
    var repeatSwap: () -> Void
    @EnvironmentObject private var store: GameStore
    @EnvironmentObject private var wallets: WalletStore
    @AppStorage(Preferences.hideBalances) private var hidden = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @State private var manualTx = ""
    @State private var busy = false
    @State private var showWallets = false
    @State private var confirming = false
    @State private var reviewed: DepositReview?
    @State private var message: String?
    @State private var confirmManual = false
    @State private var showManual = false
    @State private var unlock = false
    @State private var removeTracker = false
    @State private var explaining = false

    var body: some View {
        NavigationStack {
            ScrollView {
                if let order = store.order(localId: localId), let from = store.asset(id: order.fromId),
                   let to = store.asset(id: order.toId) {
                    VStack(alignment: .leading, spacing: 20) {
                        summary(order, from: from, to: to)
                        SwappyExplainButton(title: "Explain this status") { explaining = true }
                            .sheet(isPresented: $explaining) {
                                SwappyOrderExplanation(localID: localId, viewModel: viewModel)
                            }
                        if order.status == "delivered", order.trackingOnly != true, !from.custom, !to.custom {
                            Button {
                                if viewModel.repeatDelivered(order) { dismiss(); repeatSwap() }
                            } label: {
                                Label("Repeat with a fresh quote", systemImage: "arrow.clockwise")
                                    .frame(maxWidth: .infinity)
                            }.buttonStyle(.brutal(fill: Palette.cyan))
                            Text("Reuses the pair and amount only. Review new addresses before creating another order.")
                                .font(.footnote)
                        }
                        if let receipt = SwapReceipt(order: order) {
                            NavigationLink { ReceiptPreview(receipt: receipt) } label: {
                                Label("Preview shareable receipt", systemImage: "square.and.arrow.up")
                                    .frame(maxWidth: .infinity)
                            }.buttonStyle(.brutal(fill: Palette.yellow)).accessibilityIdentifier("preview-receipt")
                        }
                        if let error = viewModel.pollErrors[order.orderId] {
                            Text(error).font(.subheadline.bold()).foregroundStyle(Palette.danger)
                        }
                        if let message { Text(message).font(.subheadline.bold()).foregroundStyle(Palette.danger) }
                        if let progress = wallets.progress, !showWallets {
                            HStack { ProgressView(); Text(progress).font(.headline) }
                            if let uri = wallets.pairingURI {
                                QRCodeView(value: uri)
                                Text("Scan with the same wallet and account on your other device. Keep this permission code private.")
                                    .font(.footnote)
                            }
                            if wallets.canCancel {
                                Button("Stop waiting") { wallets.cancelRequest() }.buttonStyle(.brutal())
                            }
                        } else if order.status == "awaiting_deposit" {
                            if order.trackingOnly == true {
                                Text("Recovered for tracking only. This view cannot send a deposit. Check your wallet history before taking any action.")
                                    .font(.headline)
                            } else {
                                TimelineView(.periodic(from: .now, by: 1)) { clock in
                                    if order.unpaid(at: clock.date), viewModel.pollErrors[order.orderId] == nil {
                                        payment(order, asset: from)
                                    } else if (ISO8601Parser.date(order.depositDeadline) ?? .distantPast) <= clock.date.addingTimeInterval(30) {
                                        Text("Deposit window closing or closed. Do not send funds.").font(.headline)
                                    } else if order.walletPending == true || order.submittedTx != nil || order.depositTx != nil {
                                        Text("Waiting for deposit confirmation. Check your wallet history and do not send twice.").font(.headline)
                                        if order.walletPending == true && order.depositTx == nil && order.submittedTx == nil && !busy && !wallets.busy {
                                            Button("My transfer failed or wasn't sent") { unlock = true }
                                                .font(.subheadline.bold()).frame(minHeight: 44)
                                        }
                                    } else if viewModel.pollErrors[order.orderId] == nil {
                                        Text("Refresh the order to verify the deposit details. Do not send funds yet.").font(.headline)
                                    }
                                }
                                lookup(order)
                            }
                        } else if order.isTerminal {
                            terminal(order)
                        } else {
                            Text("Deposit received. Rift is executing the route. No further payment is required.").font(.headline)
                        }
                        if let tx = order.depositTx ?? order.submittedTx {
                            transaction(order.depositTx == nil ? "Wallet transaction" : "Deposit", tx: tx, asset: from)
                        }
                        if let tx = order.payoutTx {
                            transaction(order.status == "refunded" ? "Refund" : "Payout", tx: tx,
                                        asset: order.status == "refunded" ? from : to)
                        }
                        if !order.isTerminal {
                            LiveSwapControl(order: order, from: from, to: to) {
                                await viewModel.pollOrder(orderId: order.orderId)
                            }.disabled(busy || wallets.busy)
                            Button { Task { await viewModel.pollOrder(orderId: order.orderId) } } label: {
                                Label("Refresh status", systemImage: "arrow.clockwise").frame(minHeight: 44)
                            }.disabled(busy)
                        }
                        HStack {
                            Text("Order ID\n\(order.orderId)").font(.mono(12)).textSelection(.enabled)
                            Spacer(); CopyButton(value: order.orderId)
                        }
                        NavigationLink { SupportView(order: order) } label: {
                            Label("Help with this swap", systemImage: "questionmark.circle.fill")
                                .font(.headline).frame(minHeight: 44)
                        }
                        if order.trackingOnly == true {
                            Button("Remove from Activity", role: .destructive) { removeTracker = true }
                                .frame(minHeight: 44).disabled(busy)
                        }
                    }
                    .padding(20)
                    .alert("Confirm irreversible deposit", isPresented: $confirming, presenting: reviewed) { review in
                        Button("Cancel", role: .cancel) { discardReview() }
                        if wallets.usesPrivy(from) {
                            Button("Send with Privy", role: .destructive) { send(review, asset: from) }
                        } else {
                            Button("Continue to wallet") { send(review, asset: from) }
                        }
                    } message: { review in
                        let note = from.chain == "solana" ? "Check all details in \(wallets.solana?.provider.rawValue ?? "your wallet")." : "Your wallet shows the final fee, including any extra network costs."
                        let warning = wallets.usesPrivy(from) ? "This sends funds now. There is no second wallet prompt. Actual network fees may vary." : note
                        Text("\(review.order.amountIn) \(from.ticker) on \(from.chainMeta.name)\n\(review.cost.summary)\nFrom: \(review.sender)\nTo: \(review.order.depositAddress)\n\(from.address.map { "Token: \($0)\n" } ?? "")\(warning)")
                    }
                    .alert("Pay outside Swapper?", isPresented: $confirmManual) {
                        Button("Cancel", role: .cancel) {}
                        Button("I haven't paid") {
                            guard !busy, !wallets.busy else { return }
                            discardReview()
                            busy = true
                            message = nil
                            Task {
                                defer { busy = false }
                                do {
                                    try await viewModel.chooseManualPayment(order)
                                    showManual = true
                                } catch { message = error.localizedDescription }
                            }
                        }
                    } message: {
                        Text("Check that no payment is pending. Showing instructions permanently disables in-app payment for this order. Send \(order.amountIn) \(from.ticker) on \(from.chainMeta.name) only once.")
                    }
                    .alert("Allow another attempt?", isPresented: $unlock) {
                        Button("Keep tracking", role: .cancel) {}
                        Button("I verified no funds were sent", role: .destructive) {
                            busy = true
                            Task {
                                defer { busy = false }
                                let cleared = await viewModel.clearFailedRequest(order)
                                showManual = false
                                message = cleared ? nil : "Couldn't confirm this order is still waiting for payment. Check its status before continuing."
                            }
                        }
                    } message: { Text("Only continue after verifying in your wallet that no deposit was sent and nothing is pending. Swapper will check Rift again. A second deposit can also be spent.") }
                    .confirmationDialog("Remove this recovered swap?", isPresented: $removeTracker) {
                        Button("Stop tracking", role: .destructive) {
                            Task {
                                await LiveSwap.stop(localId)
                                store.removeTracker(localId)
                                dismiss()
                            }
                        }
                    } message: { Text("This removes the local tracker, not the order. Keep your order ID to recover it again.") }
                    .sheet(isPresented: $showWallets) { WalletView(preferred: from) }
                    .onChange(of: order) { _, _ in discardReview() }
                } else { Text("Order not found") }
            }
            .background(Palette.cream)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Swap details").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() }.disabled(busy) }
        }
        .tint(Palette.ink).interactiveDismissDisabled(busy)
        .onChange(of: hidden) { _, value in if value { discardReview() } }
        .onChange(of: wallets.privyAccounts) { _, _ in discardReview() }
        .onChange(of: scene) { _, value in
            if value != .active && wallets.privyAccounts != nil { discardReview() }
        }
        .onDisappear { discardReview() }
    }

    private func summary(_ order: LocalOrder, from: Asset, to: Asset) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            SwapJourney(state: LiveSwap.content(order).state)
            AssetLine(asset: from, amount: order.amountIn, label: "Order amount")
            if let amount = order.amountOut, ["refunded", "delivered"].contains(order.status) {
                let returned = order.status == "refunded"
                AssetLine(asset: returned ? from : to, amount: amount, label: returned ? "Refunded" : "Delivered")
            } else if let estimate = order.estimatedOut {
                AssetLine(asset: to, amount: estimate, label: "Original estimate")
            }
            if let venues = order.quotedVenues, !venues.isEmpty {
                HStack(spacing: 10) {
                    VenueStrip(venues: venues, size: 26).accessibilityHidden(true)
                    Text("Quoted via \(venues.map(RouteVenue.name).joined(separator: " → "))")
                        .font(.footnote.bold()).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let address = order.toAddress { Text("Recipient: \(address)").font(.mono(12)).textSelection(.enabled) }
            if let address = order.refundAddress { Text("Refund: \(address)").font(.mono(12)).textSelection(.enabled) }
        }.padding(16).brutalCard(fill: order.status == "delivered" ? Palette.mint : Palette.surface, shadow: 4)
    }

    private func payment(_ order: LocalOrder, asset: Asset) -> some View {
        let address = wallets.address(for: asset)
        let bitcoin = asset.chain == "bitcoin"
        let uri = bitcoin ? "bitcoin:\(order.depositAddress)?amount=\(order.amountIn)" : order.depositAddress
        return VStack(alignment: .leading, spacing: 14) {
            Text("Send only \(asset.ticker) on \(asset.chainMeta.name)").font(.display(20))
            Label("Deposits use real funds. Do not send money to test a swap.", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.bold()).foregroundStyle(Palette.danger)
            if let deadline = ISO8601Parser.date(order.depositDeadline) {
                Text("Before \(deadline.formatted(date: .abbreviated, time: .shortened)) · One deposit only")
                    .font(.subheadline.weight(.semibold))
            }
            if order.manualOnly == true && showManual {
                manual(order, asset: asset, uri: uri)
            } else if order.manualOnly == true {
                Text("This order is set to manual payment only. If you already paid, wait for Rift.").font(.subheadline)
            } else if hidden {
                Text("Balances are hidden. Turn off Hide balances in Settings to check a wallet deposit.")
                    .font(.subheadline.weight(.medium))
            } else if asset.walletSupported && (!bitcoin || wallets.supportsRelay) {
                let needsAccess = address.map { wallets.needsDepositAccess(order, asset: asset, sender: $0) } ?? false
                if needsAccess, let address {
                    Text("Read only: \(address)").font(.mono(13)).textSelection(.enabled)
                    Text("Allow one request for this order on \(asset.chainMeta.name). You'll review the deposit and fee separately before approving in your wallet.")
                        .font(.subheadline)
                }
                ActionButton(title: address == nil ? "Connect wallet" : needsAccess ? "Allow deposit access" : "Review deposit",
                             symbol: "wallet.pass.fill", busy: busy) {
                    guard let address else { showWallets = true; return }
                    prepare(order, asset: asset, sender: address, allowAccess: needsAccess)
                }
                Text(bitcoin ? "Checks confirmed funds at the connected address only. Your wallet selects the coins and final fee." :
                    (asset.isNative ? "Leave enough \(asset.ticker) for network fees." : "Keep \(asset.chainMeta.nativeSymbol.uppercased()) for fees. Token accounts may also require rent on Solana."))
                    .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
            }
            if order.manualOnly != true || !showManual {
                Button(order.manualOnly == true ? "Show manual deposit" : "Send manually") { confirmManual = true }
                    .frame(maxWidth: .infinity, minHeight: 44).buttonStyle(.brutal(fill: Palette.mint))
            }
        }.disabled(busy || wallets.busy)
    }

    private func manual(_ order: LocalOrder, asset: Asset, uri: String) -> some View {
        VStack(spacing: 14) {
            Text(order.depositAddress).font(.mono(15)).textSelection(.enabled).brutalField()
            if let token = asset.address, !asset.custom {
                Text("Verify token (not the payment address): \(token)").font(.mono(12)).textSelection(.enabled)
            }
            if asset.chain == "hyperliquid" {
                Text("Use a Hyperliquid spot transfer, not an EVM transfer. Keep an extra 1 USDC for the new address fee.")
            } else {
                Text("Send from your wallet to this one-time address. Check the asset and network before confirming.")
                QRCodeView(value: uri)
            }
            CopyButton(value: order.depositAddress, label: "Copy deposit address")
            if asset.chain == "bitcoin" { CopyButton(value: uri, label: "Copy Bitcoin payment link") }
            Button("I've sent my deposit") {
                guard store.order(localId: order.id) == order, order.unpaid(), order.manualOnly == true else { return }
                showManual = false
                if !store.updateOrder(localId: order.id, mutate: { $0.walletPending = true }) {
                    message = WalletError.storage.localizedDescription
                }
            }.buttonStyle(.brutal(fill: Palette.cyan))
        }.font(.subheadline).frame(maxWidth: .infinity).padding(.vertical, 12)
    }

    private func lookup(_ order: LocalOrder) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Already sent?").font(.headline)
            Text("Checking a deposit pauses new payments while you wait for confirmation.")
                .font(.footnote).foregroundStyle(Palette.muted)
            HStack {
                TextField("Hash, txid or signature", text: $manualTx)
                    .autocorrectionDisabled().textInputAutocapitalization(.never).brutalField()
                    .accessibilityLabel("Deposit transaction ID").disabled(busy)
                Button("Check") {
                    discardReview()
                    busy = true
                    Task {
                        defer { busy = false }
                        do { message = try await viewModel.attachDepositTx(manualTx, for: order) }
                        catch { message = error.localizedDescription }
                    }
                }.buttonStyle(.brutal(fill: Palette.cyan)).disabled(busy || manualTx.isEmpty)
            }
        }
    }

    private func discardReview() {
        confirming = false
        reviewed = nil
        wallets.endDepositReview()
    }

    private func prepare(_ order: LocalOrder, asset: Asset, sender: String, allowAccess: Bool) {
        guard !hidden, !busy, !wallets.busy else { return }
        busy = true
        message = nil
        reviewed = nil
        Task {
            defer { busy = false }
            do {
                guard await viewModel.pollOrder(orderId: order.orderId) == order, !hidden, scene == .active else {
                    throw WalletError.invalid
                }
                if allowAccess {
                    try await wallets.allowDeposit(order, asset: asset, sender: sender, store: store)
                    return
                }
                let review = try await wallets.prepareDeposit(order, asset: asset, sender: sender, store: store)
                guard !hidden, scene == .active else { throw WalletError.invalid }
                reviewed = review
                confirming = true
            } catch {
                discardReview()
                message = error.localizedDescription
            }
        }
    }

    private func send(_ review: DepositReview, asset: Asset) {
        guard !hidden, !busy, !wallets.busy, reviewed?.id == review.id else { return }
        busy = true
        message = nil
        Task {
            defer { busy = false; discardReview() }
            guard let current = await viewModel.pollOrder(orderId: review.order.orderId), current == review.order,
                  reviewed?.id == review.id, !hidden, scene == .active, current.acceptsDeposit() else {
                message = "Deposit unavailable. Refresh the status before continuing."; return
            }
            do {
                try await wallets.send(review, asset: asset, store: store) {
                    scene == .active && !hidden && !viewModel.showingSwappy && viewModel.pollErrors[current.orderId] == nil
                }
                await viewModel.pollOrder(orderId: current.orderId)
            } catch { message = error.localizedDescription }
        }
    }

    private func transaction(_ name: String, tx: String, asset: Asset) -> some View {
        HStack {
            Text("\(name): \(tx)").lineLimit(1).truncationMode(.middle).font(.mono(13)).textSelection(.enabled)
            if let url = AddressValidator.explorerTxURL(chainId: asset.chain, hash: tx) {
                Link("Explorer", destination: url).font(.subheadline.bold()).frame(minHeight: 44)
            }
        }
    }

    @ViewBuilder private func terminal(_ order: LocalOrder) -> some View {
        switch order.status {
        case "delivered": Label("Swap complete", systemImage: "checkmark.seal.fill").font(.display(22))
        case "refunded": Text("The deposit was refunded on the sending network.")
        case "expired": Text("This order expired. Do not send a deposit.")
        default:
            Text("Do not send more funds. Contact Rift support with your order ID.")
            Link("Open Rift support", destination: URL(string: "https://www.rift.trade")!)
        }
    }
}
