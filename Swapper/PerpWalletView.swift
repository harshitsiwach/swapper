import BigInt
import SwiftUI

struct PerpWalletView: View {
    @EnvironmentObject private var wallets: WalletStore
    @ObservedObject var desk: PerpDesk
    @Binding var locked: Bool
    let coin: String
    let prices: PerpSnapshot?
    let now: Int
    @State private var showWallets = false
    private var live: Bool { desk.mode == .live }

    var body: some View {
        PerpCard(fill: live ? Palette.pink : Palette.mint) {
            Text(live ? "Mainnet / real funds at risk" : "Hyperliquid testnet")
                .font(.display(22)).accessibilityIdentifier("perp-wallet-title")
            Text(live ? "Each signature changes your real account." : "Separate prices and test funds. This is not a paper simulation.")
            Text("Use an already-funded Standard account. Review and sign each action with Privy. No deposits, withdrawals or automatic trading.")
                .font(.subheadline.weight(.medium))
        }
        if desk.fixture {
            PerpCard { Text("Wallet actions are disabled for sample prices.").accessibilityIdentifier("perp-sample-only") }
        } else if let pair = wallets.privyAccounts {
            PerpWalletAccount(desk: desk, locked: $locked, pair: pair, coin: coin, prices: prices, now: now)
        } else {
            PerpCard {
                Text("Privy Ethereum wallet").font(.display(21))
                if wallets.busy {
                    ProgressView(wallets.progress ?? "Checking Privy...")
                } else {
                    if !wallets.supportsPrivy {
                        Text("Privy isn't configured for this build. Paper trading works without a wallet.")
                    } else if !wallets.canOpenPrivy {
                        Text("Disconnect the external Ethereum or Solana wallet before connecting Privy.")
                    }
                    PerpButton(wallets.canOpenPrivy ? "Connect with Privy" : "Wallet settings", "perp-privy") {
                        showWallets = true
                    }
                }
            }.sheet(isPresented: $showWallets) { WalletView() }
        }
    }
}

private struct PerpWalletAccount: View {
    @EnvironmentObject private var wallets: WalletStore
    @ObservedObject var desk: PerpDesk
    @Binding var locked: Bool
    let pair: PrivyAccounts
    let coin: String
    let prices: PerpSnapshot?
    let now: Int
    @State private var exchange: PerpExchange?
    @State private var record: PerpRecord?
    @State private var account: PerpAccount?
    @State private var input = PerpInput(margin: "20", leverage: 1)
    @State private var review: PerpReview?
    @State private var work: Task<Void, Never>?
    @State private var progress: String?
    @State private var signing = false
    @State private var problem: String?
    private var network: PerpNet { desk.mode.network }
    private var label: String { desk.mode.rawValue.lowercased() }

    var body: some View {
        PerpCard {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Privy Ethereum").font(.headline)
                    Text("\(pair.ethereum.prefix(8))...\(pair.ethereum.suffix(6))").font(.mono(14))
                }
                Spacer()
                CopyButton(value: pair.ethereum)
            }
            if let problem { Text(problem).font(.subheadline.bold()).foregroundStyle(Palette.danger) }
            if let record {
                lastAction(record)
            }
            if let progress {
                ProgressView(progress).frame(minHeight: 48)
                if signing {
                    PerpButton("Cancel before submission", "perp-abort", Palette.surface) {
                        cancel()
                        problem = "Cancelled. No action was submitted."
                    }
                }
            } else if exchange != nil {
                if let account, (0..<35_000).contains(now - account.checked) {
                    balance(account)
                } else {
                    Text("Share this public address with Hyperliquid to read margin, positions, orders, fees and 24h losses.")
                        .font(.subheadline)
                }
                PerpButton(account == nil ? "Check \(label) account" : "Refresh account", "perp-account-check", Palette.mint) {
                    run("Checking \(label) account...") { exchange in
                        account = nil
                        account = try await exchange.account(coin)
                    }
                }
            } else {
                PerpButton("Recheck wallet", "perp-reconnect") { connect() }
            }
            Text("One isolated position, 3x and $250 maximum. The $100 entry check includes 24h losses, fees, funding paid and new margin. It's not a guaranteed loss cap.")
                .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
            if let url = URL(string: network == .mainnet ? "https://app.hyperliquid.xyz/trade" : "https://app.hyperliquid-testnet.xyz/trade") {
                Link(destination: url) {
                    Label("Manage on Hyperliquid \(network.rawValue)", systemImage: "arrow.up.right.square")
                        .font(.subheadline.bold()).frame(minHeight: 44)
                }.disabled(locked)
            }
            Button("Sign out of Privy") {
                Task { await wallets.performPrivy(.logout) }
            }.font(.headline).frame(minHeight: 44).disabled(locked || wallets.busy)
        }
        .onChange(of: pair, initial: true) { _, _ in connect() }
        .onDisappear { cancel() }
        .sheet(item: $review, onDismiss: {
            if work == nil { exchange?.invalidate() }
        }) { value in
            PerpWalletReview(desk: desk, review: value, cancel: { review = nil }) {
                guard review === value, pair == wallets.privyAccounts, perpNow() < value.expires else { return }
                review = nil
                account = nil
                run("Waiting for Privy and final checks...", sign: true) { exchange in
                    try await exchange.submit(value) {
                        signing = false
                        progress = "Submitting once. Waiting for Hyperliquid..."
                    }
                }
            }
        }
    }

    private func lastAction(_ record: PerpRecord) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("\(desk.mode.rawValue) / \(record.coin) \(record.setting ? "leverage" : "order")")
                .font(.headline).withPerpCoin(record.coin)
            Text(record.message).font(.subheadline.bold()).foregroundStyle(record.pending ? Palette.danger : Palette.ink)
            if !record.setting {
                Text(record.id).font(.mono(13)).textSelection(.enabled)
            }
            if record.pending || !record.setting {
                PerpButton(record.pending ? "Check original action" : "Check order status", "perp-reconcile", Palette.surface) {
                    run("Checking the original action...") { exchange in
                        account = nil
                        try await exchange.reconcile(record)
                    }
                }.disabled(locked || exchange == nil)
            }
        }
        .padding(12).brutalCard(fill: Palette.cream, radius: 14, shadow: 2)
    }

    @ViewBuilder private func balance(_ account: PerpAccount) -> some View {
        PerpFact("Equity", account.equity.perpUSD)
        PerpFact("Current setting", account.setting.label)
        PerpFact("Available to trade", account.available[input.side == .long ? 0 : 1].perpUSD)
        PerpFact("Positions / orders", "\(account.positions.count) / \(account.openOrders)")
        PerpFact("24h allowance left", account.spent.map { max(0, PerpAccount.riskLimit - $0).perpUSD } ?? "Unknown")
        PerpFact("Checked", perpStamp(account.checked))
        if let position = account.position {
            Divider()
            Text("\(coin) \(position.side.rawValue) / \(position.setting.label)").font(.display(19))
                .withPerpCoin(coin)
            PerpFact("Size", "\(position.size.perpString) \(coin)")
            PerpFact("Entry", position.entry.perpPrice)
            PerpFact("Margin", position.margin.perpUSD)
            PerpFact("Open P&L", position.pnl.perpUSD)
            PerpFact("Funding", position.funding.perpUSD)
            PerpFact("Liquidation", position.liquidation?.perpPrice ?? "Not quoted")
            if !position.setting.isolated {
                Text("Manage cross positions directly on Hyperliquid.")
            } else if record?.pending != true {
                PerpButton("Review reduce-only close", "perp-wallet-close", Palette.yellow) { prepare(.close) }
                    .disabled(prices == nil)
            }
        } else if record?.pending != true {
            PerpTicket(input: $input, wallet: true, coin: coin)
            if let prices {
                let change = account.setting != PerpSetting(isolated: true, leverage: input.leverage)
                let result = Result { () throws -> PerpQuote? in
                    try account.checkEntry(prices.row, leverage: input.leverage)
                    if change { return nil }
                    let quote = try prices.ticket(input, now: now, rate: account.rate)
                    try account.checkOrder(quote)
                    return quote
                }
                switch result {
                case .success(let quote):
                    if let quote { PerpTerms(quote: quote) }
                    else { Text("Change to \(input.leverage)x isolated first. This is a separate signature, not an order.") }
                    PerpButton(change ? "Review isolated leverage" : "Review \(label) \(input.side.rawValue.lowercased())",
                               "perp-wallet-review", Palette.yellow) { prepare(change ? .isolate : .open) }
                case .failure(let error):
                    Text(perpMessage(error)).font(.subheadline.bold()).foregroundStyle(Palette.danger)
                }
            } else { Text("Wait for fresh prices before reviewing.") }
        }
    }

    private func connect() {
        cancel()
        exchange = nil
        account = nil
        record = nil
        problem = nil
        do {
            guard !desk.fixture, desk.mode.wallet, pair == wallets.privyAccounts else { throw WalletError.network }
            let client = PerpExchange(net: network, signer: try wallets.perpSigner(), files: desk.files,
                                      foreground: { UIApplication.shared.applicationState == .active })
            record = try client.record()
            exchange = client
        } catch { problem = perpMessage(error) }
    }

    private func prepare(_ action: PerpAction) {
        run("Checking margin, risk and prices...") { exchange in
            let value = try await exchange.prepare(coin, action: action, input: input)
            account = value.account
            review = value
        }
    }

    private func run(_ message: String, sign: Bool = false, action: @escaping @MainActor (PerpExchange) async throws -> Void) {
        guard let exchange, work == nil, !locked else { return }
        locked = true
        signing = sign
        problem = nil
        progress = message
        work = Task { @MainActor in
            do { try await action(exchange) }
            catch { if !Task.isCancelled { problem = perpMessage(error) } }
            guard !Task.isCancelled else { return }
            do { record = try exchange.record() }
            catch { self.exchange = nil; problem = perpStorageError.message }
            progress = nil
            signing = false
            work = nil
            locked = false
        }
    }

    private func cancel() {
        exchange?.invalidate()
        work?.cancel()
        if signing { wallets.cancelPerpSignature() }
        review = nil
        progress = nil
        signing = false
        work = nil
        locked = false
    }
}

private struct PerpWalletReview: View {
    @ObservedObject var desk: PerpDesk
    let review: PerpReview
    let cancel: () -> Void
    let sign: () -> Void
    @State private var consent = false
    private var live: Bool { review.market.net == .mainnet }

    var body: some View {
        let label = live ? "live" : "testnet"
        PerpSheet(title: "Review \(label) action", cancel: cancel) {
            Sticker(text: live ? "MAINNET / REAL FUNDS AT RISK" : "TESTNET / TEST FUNDS ONLY",
                    fill: live ? Palette.pink : Palette.lime)
            PerpCard {
                Text("Privy Ethereum account").font(.headline)
                Text(review.account.user).font(.mono(14)).textSelection(.enabled)
                Divider()
                if let q = review.quote {
                    Text("\(q.closing ? "Close" : "Open") \(q.row.coin) \(q.side.rawValue)").font(.display(21))
                        .withPerpCoin(q.row.coin)
                } else {
                    Text("Change \(review.market.coin) leverage").font(.display(21)).withPerpCoin(review.market.coin)
                }
                PerpFact("Current setting", review.account.setting.label)
                PerpFact("Isolated leverage", "\(review.leverage)x")
                PerpFact("Mark", review.market.mark.perpPrice)
                PerpFact("Funding / hour", review.market.fundingLabel)
                if let q = review.quote {
                    PerpTerms(quote: q, detailed: true)
                    Text(q.closing ? "Reduce-only. This can't reverse the position." : "You can lose all isolated margin. No automatic stop or exit.")
                    Text("Immediate or cancel within 0.50% of the reviewed mark. A partial fill can leave an open position.")
                } else {
                    Text("No order included. Review and sign each trade separately.")
                }
                Text("Privy signs one HyperCore action called Agent on domain 1337. This doesn't authorize a bot.")
                    .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
            }
            Toggle(live ? "I understand this changes my real account." : "I checked the testnet account and action.", isOn: $consent)
                .font(.subheadline.bold()).frame(minHeight: 48).accessibilityIdentifier("perp-wallet-consent")
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let time = Int(context.date.timeIntervalSince1970 * 1000)
                let seconds = max(0, (review.expires - time + 999) / 1000)
                let ready = seconds > 0 && desk.prices?.fresh(time) == true
                PerpButton(ready ? "Sign \(label) action (\(seconds)s)" : "Review expired", "perp-wallet-sign",
                           live ? Palette.pink : Palette.yellow, action: sign)
                    .disabled(!consent || !ready)
            }
        }
    }
}
