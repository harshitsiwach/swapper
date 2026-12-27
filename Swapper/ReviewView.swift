import SwiftUI

struct ReviewView: View {
    @ObservedObject var viewModel: SwapViewModel
    var onCreated: (LocalOrder) -> Void
    @EnvironmentObject private var wallets: WalletStore
    @Environment(\.dismiss) private var dismiss
    @State private var toAddress = ""
    @State private var refundAddress = ""
    @State private var creating = false
    @State private var walletAsset: Asset?
    @State private var book: AddressField?
    @State private var scanning: AddressField?
    @State private var error: RiftError?
    @State private var explaining = false
    @FocusState private var focused: Bool
    private enum AddressField: String, Identifiable {
        case receive, refund
        var id: String { rawValue }
    }

    private var destination: String { toAddress.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var refund: String { refundAddress.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let from = viewModel.fromAsset, let to = viewModel.toAsset {
                    VStack(alignment: .leading, spacing: 20) {
                        VStack(alignment: .leading, spacing: 14) {
                            AssetLine(asset: from, amount: viewModel.amount, label: "You send", showReference: true)
                            Divider()
                            if viewModel.quoteLoading {
                                HStack { ProgressView(); Text("Checking the best route…").font(.headline) }
                            } else if let quote = viewModel.quote {
                                AssetLine(asset: to, amount: quote.estimatedAmountOut, label: "Estimated receipt", showReference: true)
                                RouteDetails(quote: quote, destination: to)
                                RateComparison(quote: quote, destination: to)
                                Divider()
                                QuoteCosts(quote: quote, destination: to)
                                SwappyExplainButton(title: "Explain this quote") { focused = false; explaining = true }
                            } else if let issue = viewModel.quoteError {
                                Text(issue.friendlyMessage).foregroundStyle(Palette.danger)
                            }
                        }.padding(18).brutalCard(shadow: 4)
                        addressField("Receive on \(to.chainMeta.name)", asset: to, text: $toAddress, field: .receive)
                        addressField("Refund on \(from.chainMeta.name) (optional)", asset: from, text: $refundAddress, field: .refund)
                        Text("Without a refund address, refunds go back to the sender. If using an exchange, enter your own refund address.")
                            .font(.footnote).foregroundStyle(Palette.muted)
                        if let error {
                            Text(error.friendlyMessage).font(.subheadline.bold()).foregroundStyle(Palette.danger)
                        }
                        let expiry = viewModel.quote?.expiresDate ?? .distantPast
                        let validAddresses = AddressValidator.isValid(chainId: to.chain, address: destination) &&
                            (refund.isEmpty || AddressValidator.isValid(chainId: from.chain, address: refund))
                        TimelineView(.periodic(from: .now, by: 1)) { clock in
                            if viewModel.quoteLoading {
                                ActionButton(title: "Checking route", busy: true) {}
                            } else if let quote = viewModel.quote, viewModel.quoteMode == "optimal",
                                      expiry > clock.date,
                                      error?.status != 410, error?.status != 409 {
                                ActionButton(title: creating ? "Creating order" : "Create order", busy: creating) {
                                    submit(quote)
                                }
                                .disabled(!validAddresses)
                            } else {
                                ActionButton(title: "Refresh quote", symbol: "arrow.clockwise") {
                                    Task { await refresh() }
                                }
                            }
                        }
                        Text("Creating an order does not send funds. A deposit moves real money and cannot be reversed. Check both addresses. The final amount can change.")
                            .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
                    }.padding(20).disabled(creating)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Palette.cream)
            .navigationTitle("Review swap").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Back") { dismiss() }.disabled(creating) }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { focused = false } }
            }
            .sheet(item: $walletAsset) { asset in WalletView(preferred: asset) }
            .sheet(isPresented: $explaining) { SwappyInsights(question: .quote, viewModel: viewModel) }
            .sheet(item: $scanning) { field in
                if let asset = field == .receive ? viewModel.toAsset : viewModel.fromAsset {
                    AddressScanner(asset: asset) { address in
                        if field == .receive { toAddress = address } else { refundAddress = address }
                    }
                }
            }
            .sheet(item: $book) { field in
                if let asset = field == .receive ? viewModel.toAsset : viewModel.fromAsset {
                    NavigationStack {
                        AddressBookView(network: asset.chain) { selected in
                            if field == .receive { toAddress = selected } else { refundAddress = selected }
                        }.toolbar { Button("Close") { book = nil } }
                    }.tint(Palette.ink)
                }
            }
        }
        .tint(Palette.ink)
        .interactiveDismissDisabled(creating)
        .task { if viewModel.quoteMode != "optimal" || viewModel.quote == nil { await refresh() } }
    }

    private func addressField(_ title: String, asset: Asset, text: Binding<String>, field: AddressField) -> some View {
        let value = text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Button { focused = false; scanning = field } label: {
                    Image(systemName: "qrcode.viewfinder").font(.title2)
                        .frame(width: 44, height: 44).brutalCard(fill: Palette.yellow, radius: 14, shadow: 2)
                }
                .accessibilityLabel("Scan address for \(title)")
                .accessibilityIdentifier("scan-\(field.rawValue)")
                Button { focused = false; book = field } label: {
                    Image(systemName: "person.crop.rectangle.stack.fill").font(.title3)
                        .frame(width: 44, height: 44).brutalCard(fill: Palette.mint, radius: 14, shadow: 2)
                }
                .accessibilityLabel("Address book for \(title)")
                .accessibilityIdentifier("book-\(field.rawValue)")
            }
            TextField(AddressValidator.hint(chainId: asset.chain), text: text, axis: .vertical)
                .font(.mono(15, weight: .medium)).textInputAutocapitalization(.never).autocorrectionDisabled()
                .focused($focused).brutalField().accessibilityLabel(title)
            if !value.isEmpty && !AddressValidator.isValid(chainId: asset.chain, address: value) {
                Text("Enter a valid \(asset.chainMeta.name) wallet address.").font(.footnote.bold()).foregroundStyle(Palette.danger)
            }
            if let address = wallets.address(for: asset) {
                Button { text.wrappedValue = address; focused = false } label: {
                    Label(value == address ? "Using connected wallet" : "Use \(address.prefix(6))…\(address.suffix(4))",
                          systemImage: value == address ? "checkmark.circle.fill" : "wallet.pass.fill")
                        .font(.subheadline.bold()).frame(minHeight: 44)
                }
            } else if asset.chainMeta.type == .evm || asset.chainMeta.type == .solana ||
                        (asset.id == "bitcoin.btc" && wallets.supportsRelay) {
                Button { focused = false; walletAsset = asset } label: {
                    Label("Connect wallet", systemImage: "wallet.pass").font(.subheadline.bold()).frame(minHeight: 44)
                }
            }
        }
    }

    private func refresh() async {
        error = nil
        await viewModel.fetchQuote(mode: "optimal")
    }

    private func submit(_ quote: QuoteResponse) {
        guard !creating else { return }
        let recipient = destination, returnAddress = refund
        creating = true
        focused = false
        error = nil
        Task {
            defer { creating = false }
            do {
                guard quote == viewModel.quote, destination == recipient, refund == returnAddress else {
                    throw RiftError.decoding("The quote or addresses changed. Review your swap again.")
                }
                let local = try await viewModel.createOrder(reviewedID: quote.id, toAddress: recipient,
                                                            refundAddress: returnAddress.isEmpty ? nil : returnAddress)
                onCreated(local)
                dismiss()
            } catch { self.error = (error as? RiftError) ?? .network(error.localizedDescription) }
        }
    }
}
