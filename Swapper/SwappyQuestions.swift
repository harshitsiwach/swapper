import BigInt
import Foundation

enum SwappyQuestion: Hashable, Identifiable {
    case portfolio, stablecoins, largestNetwork, balance(String), quote, fees
    var id: Self { self }

    static func parse(_ text: String) -> Self? {
        guard text.utf8.count <= 180 else { return nil }
        let question = text.lowercased().replacingOccurrences(of: "what's", with: "what is")
            .replacingOccurrences(of: "stable coins", with: "stablecoins")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".?!")))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        switch question {
        case "portfolio", "my portfolio", "my balances", "show my portfolio", "show my balances",
             "what is my portfolio worth", "how much is my portfolio worth", "what do i own",
             "what is my balance", "show my holdings": return .portfolio
        case "stablecoins", "my stablecoins", "show my stablecoins", "show me all my stablecoins",
             "how much do i have in stablecoins", "which stablecoins do i own": return .stablecoins
        case "largest network", "top network", "which network holds most of my assets",
             "which network has the most value", "what is my largest network": return .largestNetwork
        case "explain quote", "explain this quote", "explain my quote", "explain this swap", "explain this transaction",
             "explain this route", "explain my swap", "what will i receive", "how does this swap work": return .quote
        case "fees", "explain fees", "explain the fees", "explain my fees", "what are the fees",
             "what fees will i pay", "how much are the fees", "what is included": return .fees
        default: break
        }
        for (prefix, suffix) in [("how much ", " do i own"), ("how much ", " do i have"),
                                 ("what is my ", " balance"), ("show my ", " balance"), ("my ", " balance"),
                                 ("", " balance")] where question.hasPrefix(prefix) && question.hasSuffix(suffix) {
            let token = String(question.dropFirst(prefix.count).dropLast(suffix.count))
            let aliases = ["bitcoin": "btc", "ether": "eth", "ethereum": "eth", "solana": "sol"]
            let ticker = (aliases[token] ?? token).uppercased()
            if AssetRegistry.all.contains(where: { $0.walletSupported && $0.ticker.uppercased() == ticker }) {
                return .balance(ticker)
            }
        }
        return nil
    }

    var needsBalances: Bool { self != .quote && self != .fees }

    func matches(_ asset: Asset) -> Bool {
        switch self {
        case .portfolio, .largestNetwork: return true
        case .stablecoins: return asset.kind == .stable
        case .balance(let symbol): return asset.ticker.uppercased() == symbol
        case .quote, .fees: return false
        }
    }
}

struct SwappyAnswer: Equatable {
    let title: String
    let lines: [String]
    let note: String

    static func quote(_ quote: QuoteResponse?, fees: Bool, now: Date = Date()) -> Self {
        guard let quote, (quote.expiresDate ?? .distantPast) > now,
              let from = AssetRegistry.asset(id: quote.from), let to = AssetRegistry.asset(id: quote.to),
              (quote.format ?? "formatted") == "formatted", let input = Amounts.canonical(quote.amountIn),
              let output = Amounts.canonical(quote.estimatedAmountOut) else {
            return Self(title: "No current quote", lines: [],
                        note: "Refresh the estimate for a registered pair on the swap screen, then ask again.")
        }
        var lines = ["For \(input) \(from.ticker) on \(from.chainMeta.name), Rift estimates \(output) \(to.ticker) on \(to.chainMeta.name)."]
        let venues = quote.venues.filter { !$0.isEmpty }
        if !fees && !venues.isEmpty { lines.append("Route: " + venues.joined(separator: " → ")) }
        let cost = quote.route.last { $0.stepType == "delivery" }?.executionCost ?? quote.estimatedExecutionCost
        if let cost, cost.range(of: #"^[0-9]+(\.[0-9]+)?$"#, options: .regularExpression) != nil {
            lines.append("The estimate already includes \(cost) \(to.ticker) for Rift execution.")
        } else {
            lines.append("Rift execution is included but not itemized in this estimate.")
        }
        if from.chainMeta.type == .hyperliquid {
            lines.append("Check any separate deposit or account activation fees with your wallet.")
        } else {
            lines.append("Your wallet charges a separate \(from.chainMeta.name) network fee in \(from.chainMeta.nativeSymbol.uppercased()). Check it before approval.")
        }
        return Self(title: fees ? "Fees explained" : "Your route", lines: lines,
                    note: "This is an estimate, not a payment. Prices can change at execution. Verify both networks and your refund address in review.")
    }

    static func order(status: String, pendingPayment: Bool, refreshFailed: Bool) -> Self {
        let detail: String
        switch status {
        case "awaiting_deposit":
            detail = pendingPayment
                ? "A wallet handoff or transfer was recorded. Rift hasn't confirmed the deposit yet. Check wallet history and refresh status. Don't pay twice."
                : "Rift hasn't confirmed a deposit. This doesn't prove a payment failed. Check your wallet history and refresh before taking any action."
        case "pending": detail = "Rift is checking the deposit. No further payment is needed."
        case "funded", "executing": detail = "Rift reported a deposit and is processing the route. Delivery isn't confirmed yet. Don't send more."
        case "delivered": detail = "Rift reported delivery. Check the payout on the receiving network if the balance hasn't updated."
        case "refunded": detail = "Rift reported a refund on the sending network. The returned amount is not a delivery of the requested token."
        case "underfunded", "frozen": detail = "This order needs support. Don't send additional funds. Open Help with this swap and include your order reference."
        case "expired": detail = "The deposit window has closed. Don't pay this order. Contact support if you already sent funds."
        default: detail = "The last update doesn't establish a result. Don't resend. Check wallet history and contact support."
        }
        return Self(title: "Last reported status", lines: [detail],
                    note: refreshFailed ? "The last refresh failed. This status may be out of date." :
                        "Based on the saved Rift update. Only your wallet can confirm what it submitted.")
    }

    static func portfolio(_ question: SwappyQuestion, rows: [Holding], prices: MarketSnapshot?,
                          now: Date = Date()) -> Self {
        let selected = rows.filter { question.matches($0.asset) }
        guard !selected.isEmpty else {
            return Self(title: "No matching wallet", lines: [],
                        note: "Connect a wallet on a network that supports this asset, then ask again.")
        }
        let fresh = prices.flatMap {
            (0...90).contains(now.timeIntervalSince($0.checkedAt)) && $0.rates["USD"].flatMap(Amounts.canonical) == "1" ? $0 : nil
        }
        let totals = Holding.totals(selected, on: nil, prices: fresh)
        var note = "Connected wallets and supported assets only. USD values are Coinbase estimates."
        if selected.contains(where: { $0.asset.chain == "bitcoin" }) { note += " BTC is confirmed only." }
        if question == .largestNetwork {
            guard !totals.partial, let value = totals.micros, value > 0 else {
                return Self(title: "No network ranking", lines: [], note: totals.partial
                    ? "Some balances or prices are missing. Refresh before comparing networks."
                    : "No supported holdings with a positive USD value were found.")
            }
            let networks = Dictionary(grouping: selected, by: { $0.asset.chainMeta.name })
                .mapValues { $0.compactMap { $0.dollarMicros(fresh) }.reduce(BigUInt(0), +) }
            let sorted = networks.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            let tied = sorted.count > 1 && sorted[0].value == sorted[1].value
            return Self(title: tied ? "Joint highest value" : "Highest value: \(sorted[0].key)",
                        lines: sorted.filter { $0.value > 0 }.map { "\($0.key) · \(MarketRate.dollars(micros: $0.value))" },
                        note: note)
        }
        var lines: [String] = []
        for row in selected.sorted(by: { $0.asset.id < $1.asset.id }) {
            let name = "\(row.asset.ticker) on \(row.asset.chainMeta.name)"
            guard let balance = row.balance else { lines.append("\(name) · Unavailable"); continue }
            if balance.units == 0 { continue }
            let estimate = row.dollarMicros(fresh).map { MarketRate.dollars(micros: $0) } ?? "No USD price"
            lines.append("\(balance.amount) \(name) · \(estimate)")
        }
        if lines.isEmpty { lines.append("No non-zero balances in this selection.") }
        let title = totals.partial ? "Incomplete balance check" :
            totals.micros.map { "Estimated value: " + MarketRate.dollars(micros: $0) } ?? "Balance check"
        if totals.partial { note = "No total shown. Some balances or prices are unavailable. " + note }
        return Self(title: title, lines: lines, note: note)
    }
}
