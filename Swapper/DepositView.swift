import SwiftUI

/// Deposit panel for one order. Native v1 sends are guided: the user sends
/// from their own wallet app (MetaMask/Phantom/exchange) to the order's
/// fresh deposit address, then Swapper tracks the order automatically.
/// In-app signing (WalletConnect/Reown for EVM, Solana wallet standards)
/// plugs in behind this same screen — see README.
struct DepositView: View {
    @ObservedObject var viewModel: SwapViewModel
    let localId: String

    @Environment(\.dismiss) private var dismiss
    @State private var manualTx: String = ""
    @State private var busy: Bool = false

    private var order: LocalOrder? { viewModel.store.order(localId: localId) }

    var body: some View {
        NavigationStack {
            Group {
                if let order {
                    content(order)
                } else {
                    Text("Order not found").foregroundColor(Palette.muted)
                }
            }
            .background(Palette.cream)
            .navigationTitle("Send the deposit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func content(_ order: LocalOrder) -> some View {
        let fromAsset = viewModel.store.asset(id: order.fromId)
        let toAsset = viewModel.store.asset(id: order.toId)
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    if let fromAsset { TokenBadge(asset: fromAsset, size: 44) }
                    Text("→").font(.display(18)).foregroundColor(Palette.pink)
                    if let toAsset { TokenBadge(asset: toAsset, size: 44) }
                    Spacer()
                    StatusPill(status: order.status)
                }

                Text("Send \(Amounts.formatted(order.amountIn, maxFrac: 8)) \(fromAsset?.ticker ?? "") on \(fromAsset?.chainMeta.name ?? "") — only that asset on that chain counts.\(deadlineText(order))")
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)

                addressCard(order)

                if let tx = order.depositTx, !tx.isEmpty {
                    HStack(spacing: 8) {
                        Text("Deposit tx:").font(.mono(12, weight: .medium)).foregroundColor(Palette.muted)
                        Text(tx).font(.mono(12)).lineLimit(1).truncationMode(.middle)
                        if let fromAsset, let url = AddressValidator.explorerTxURL(chainId: fromAsset.chain, hash: tx) {
                            Link("view", destination: url).font(.body.weight(.bold))
                        }
                    }
                }

                if order.isTerminal {
                    terminalNote(order)
                } else {
                    guidedSection(order: order, fromAsset: fromAsset)
                    manualAttach(order)
                }
            }
            .padding(18)
        }
    }

    private func deadlineText(_ order: LocalOrder) -> String {
        guard let raw = order.depositDeadline, let date = ISO8601Parser.date(raw) else { return "" }
        let fmt = DateFormatter()
        fmt.dateStyle = .medium
        fmt.timeStyle = .short
        return " Deadline: \(fmt.string(from: date))."
    }

    private func addressCard(_ order: LocalOrder) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text("DEPOSIT ADDRESS")
                .font(.display(9))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Palette.cyan)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Palette.ink, lineWidth: 2))
            Text(order.depositAddress)
                .font(.mono(13))
                .textSelection(.enabled)
                .lineLimit(2)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            CopyButton(value: order.depositAddress)
        }
        .padding(12)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.ink, lineWidth: 3))
        .shadow(color: Palette.ink, radius: 0, x: 4, y: 4)
    }

    @ViewBuilder
    private func guidedSection(order: LocalOrder, fromAsset: Asset?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let fromAsset, fromAsset.chain == "bitcoin" {
                let uri = "bitcoin:\(order.depositAddress)?amount=\(order.amountIn)"
                HStack(alignment: .top, spacing: 16) {
                    VStack(spacing: 6) {
                        QRCodeView(value: uri)
                        Text("Scan with your BTC wallet").font(.caption.weight(.bold))
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("1. Open any Bitcoin wallet and send the deposit amount above.")
                        Text("2. Or open this payment link:")
                        HStack {
                            Text(uri).font(.mono(10)).lineLimit(2).truncationMode(.middle)
                            CopyButton(value: uri, label: "Copy link")
                        }
                        Text("3. Bitcoin deposits usually confirm in 10–60 minutes. Swapper polls the order automatically.")
                    }
                    .font(.body.weight(.semibold))
                }
            } else if let fromAsset, fromAsset.chain == "hyperliquid" {
                VStack(alignment: .leading, spacing: 8) {
                    Text("1. Hyperliquid deposits are signed spot transfers, not on-chain transactions. Send from the Hyperliquid app/API with the account holding \(fromAsset.ticker).")
                    Text("2. Destination is the deposit address above (a fresh 0x address).")
                    Text("Heads up: Hyperliquid charges 1 USDC for a transfer to a new address, and every Rift deposit address is new — keep at least 1 USDC more than the amount in your account.")
                        .foregroundColor(Color(hex: 0x9A4A00))
                        .fontWeight(.bold)
                }
                .font(.body.weight(.semibold))
            } else if let fromAsset {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Send the deposit from your \(fromAsset.chainMeta.name) wallet app (MetaMask, Phantom, Rabby, or an exchange withdrawal) to the deposit address above.")
                    Text("Only \(fromAsset.ticker) on \(fromAsset.chainMeta.name) counts. Token transfers also need a little of that chain's gas coin in the sending wallet.")
                    if !fromAsset.isNative && fromAsset.address == nil {
                        Text("This token isn't in Swapper's built-in registry with a verified contract, so double-check you're sending the right token from your wallet before you confirm.")
                            .foregroundColor(Color(hex: 0x9A4A00)).fontWeight(.bold)
                    }
                }
                .font(.body.weight(.semibold))
            }

            HStack(spacing: 12) {
                Button("Poll now") {
                    Task { await viewModel.pollOrder(orderId: order.orderId) }
                }
                .buttonStyle(.brutal(fill: Palette.cyan))
                Text("Swapper checks every few seconds and stops at a final status.")
                    .font(.caption.weight(.semibold)).foregroundColor(Palette.muted)
            }
        }
        .padding(16)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Palette.ink, lineWidth: 3))
    }

    private func manualAttach(_ order: LocalOrder) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Already sent? Paste the transaction hash / txid / signature")
                .font(.body.weight(.bold))
            HStack(spacing: 10) {
                TextField(placeholder(for: order), text: $manualTx)
                    .font(.mono(14, weight: .semibold))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Palette.ink, lineWidth: 3))
                Button("Attach") {
                    let tx = manualTx
                    busy = true
                    Task {
                        _ = await viewModel.attachDepositTx(tx, for: order)
                        busy = false
                        manualTx = ""
                    }
                }
                .buttonStyle(.brutal(fill: Palette.yellow))
                .disabled(busy || manualTx.trimmingCharacters(in: .whitespaces).isEmpty)
                .opacity(busy ? 0.6 : 1)
            }
            Text("Attaching looks the order up by its deposit transaction and starts tracking it.")
                .font(.caption.weight(.semibold)).foregroundColor(Palette.muted)
        }
        .padding(.top, 4)
    }

    private func placeholder(for order: LocalOrder) -> String {
        switch AssetRegistry.chain(id: order.fromId.split(separator: ".").first.map { String($0) } ?? "").type {
        case .solana: return "Solana signature…"
        case .bitcoin: return "Bitcoin txid…"
        default: return "0x transaction hash…"
        }
    }

    private func terminalNote(_ order: LocalOrder) -> some View {
        let text: String
        switch order.status {
        case "delivered":
            text = "Delivered! \(Amounts.formatted(order.amountOut, maxFrac: 8)) landed at your destination."
        case "refunded":
            text = "This order was refunded to the refund address."
        case "expired":
            text = "This order expired before any deposit arrived."
        case "underfunded":
            text = "Too little arrived to fill this order. Contact Rift support from rift.trade if you need help."
        default:
            text = "This order is frozen and needs an operator. Contact Rift support from rift.trade."
        }
        return Text(text)
            .font(.body.weight(.bold))
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.card)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.ink, lineWidth: 3))
    }
}
