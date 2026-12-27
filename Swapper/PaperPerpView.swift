import BigInt
import SwiftUI

struct PerpTicket: View {
    @Binding var input: PerpInput
    let wallet: Bool
    let coin: String
    @FocusState private var editing: Bool
    @Environment(\.locale) private var locale

    var body: some View {
        let choices = wallet ? [1, 2, 3] : perpLeverages
        Text("\(coin) order ticket").font(.display(19)).withPerpCoin(coin)
        SwappyTabs(labels: ["Long", "Short"], selected: input.side == .long ? 0 : 1, prefix: "perp-side") {
            input.side = $0 == 0 ? .long : .short
            editing = false
        }.accessibilityElement(children: .contain).accessibilityLabel("Direction")
        VStack(alignment: .leading, spacing: 6) {
            Text("Margin in USDC").font(.subheadline.bold())
            HStack {
                TextField("Margin in USDC", text: $input.margin, prompt: Text("10 to 1,000"))
                    .keyboardType(.decimalPad).focused($editing).font(.mono(20))
                    .autocorrectionDisabled().accessibilityIdentifier("perp-margin")
                    .onSubmit { editing = false }
                    .onChange(of: input.margin) { _, value in
                        if locale.decimalSeparator == ",", !value.contains(".") {
                            input.margin = value.replacingOccurrences(of: ",", with: ".")
                        }
                    }
                if editing {
                    Button("Done") { editing = false }.font(.headline).frame(minWidth: 44, minHeight: 44)
                } else {
                    RoundIcon(name: "TokenUSDC", size: 22).accessibilityHidden(true)
                    Text(wallet ? "USDC" : "Virtual").font(.mono(14)).foregroundStyle(Palette.muted)
                }
            }
            .padding(.horizontal, 12).frame(minHeight: 50)
            .brutalCard(fill: editing ? Palette.mint : Palette.cream, radius: 14, shadow: 2)
        }
        VStack(alignment: .leading, spacing: 6) {
            Text("Isolated leverage").font(.subheadline.bold())
            SwappyTabs(labels: choices.map { "\($0)x" }, selected: choices.firstIndex(of: input.leverage), prefix: "perp-leverage") {
                input.leverage = choices[$0]
                editing = false
            }.accessibilityElement(children: .contain).accessibilityLabel("Isolated leverage")
        }
    }
}

struct PerpTerms: View {
    let quote: PerpQuote
    var detailed = false

    var body: some View {
        VStack(spacing: 8) {
            PerpFact("Quantity", "\(quote.size.perpString) \(quote.row.coin)")
            PerpFact("Position value", quote.notional.perpUSD)
            PerpFact(quote.closing ? "Est. exit" : "Est. entry", quote.price.perpPrice)
            if detailed {
                PerpFact(quote.buy ? "Max buy price" : "Min sell price", "$" + quote.limit.perpString)
                if !quote.closing { PerpFact("Est. margin", quote.margin.perpUSD) }
            }
            if !quote.closing {
                let liquidation = quote.position(quote.time).liquidation
                PerpFact("Est. liquidation", liquidation > 0 ? liquidation.perpPrice : "Near zero")
            }
            PerpFact("Est. taker fee", quote.fee.perpUSD)
        }
    }
}

struct PaperHoldingView: View {
    let position: PerpPosition
    let mark: BigInt?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(position.coin) \(position.side.rawValue)").font(.display(20))
                    .withPerpCoin(position.coin)
                Spacer()
                Sticker(text: "\(position.leverage)x isolated", fill: Palette.yellow)
            }.accessibilityIdentifier("perp-holding-\(position.coin)")
            PerpFact("Size", "\(position.size.perpString) \(position.coin)")
            PerpFact("Entry", position.entry.perpPrice)
            PerpFact("Margin", position.margin.perpUSD)
            PerpFact("Est. liquidation", position.liquidation == 0 ? "Near zero" : position.liquidation.perpPrice)
            PerpFact("Funding", position.funding.perpUSD)
            PerpFact("Net P&L", mark.map { (position.pnl($0) + position.funding - position.fees).perpUSD } ?? "--")
            if let mark, position.near(mark) {
                Label("Near liquidation", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline).foregroundStyle(Palette.danger)
            }
        }
    }
}

struct PerpJournal: View {
    let log: [PerpNote]
    @State private var expanded = false

    var body: some View {
        PerpCard {
            Text("Decision journal").font(.display(22)).accessibilityAddTraits(.isHeader)
            if log.isEmpty {
                Text("Your first simulated fill will appear here.").font(.subheadline)
            }
            ForEach(log.indices.prefix(expanded ? log.count : 5), id: \.self) { index in
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text(perpStamp(log[index].time, date: true)).font(.mono(12)).foregroundStyle(Palette.muted)
                    Text(log[index].text).font(.subheadline.weight(.medium))
                        .accessibilityIdentifier("perp-note-\(index)")
                }
            }
            if log.count > 5 {
                Button(expanded ? "Show latest five" : "Show all \(log.count) events") { expanded.toggle() }
                    .font(.headline).frame(minHeight: 44)
            }
        }
    }
}

struct PaperPerpView: View {
    @ObservedObject var desk: PerpDesk
    @Binding var selected: String
    let prices: PerpSnapshot?
    let now: Int
    @State private var input = PerpInput()
    @State private var resetting = false
    private var book: VirtualBook { desk.book }
    private var position: PerpPosition? { book.positions.first { $0.coin == selected } }

    var body: some View {
        PerpCard {
            Text("Paper account").font(.display(22)).accessibilityAddTraits(.isHeader)
            HStack {
                Text("Free virtual cash").font(.subheadline.bold())
                Spacer()
                Text(book.cash.perpUSD).font(.mono(18)).accessibilityIdentifier("perp-paper-cash")
            }.padding(12).brutalCard(fill: Palette.mint, radius: 14, shadow: 2)
            if let position {
                PaperHoldingView(position: position, mark: prices?.row.mark)
            } else {
                PerpTicket(input: $input, wallet: false, coin: selected)
            }
            if desk.filling != nil {
                ProgressView("Checking the next order book...").frame(minHeight: 48)
            } else if let prices {
                ticket(prices)
            } else {
                Text("Wait for fresh prices before reviewing a paper trade.").font(.subheadline)
            }
            Text("Virtual funds only. No wallet or deposits. Fees, hourly funding and liquidation are estimates.")
                .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
        }
        .disabled(desk.filling != nil)
        .task(id: desk.filling?.id) { await desk.fill() }
        .sheet(item: $desk.review) { quote in
            PaperReview(desk: desk, quote: quote)
        }
        PerpCard {
            Text("Paper positions (\(book.positions.count))").font(.display(20)).accessibilityAddTraits(.isHeader)
            PerpFact("Virtual equity", book.equity(prices?.markets ?? [:], now: now)?.perpUSD ?? "--")
            if book.positions.isEmpty {
                Text("No open positions. Choose Long or Short to try a trade.").font(.subheadline)
            }
            ForEach(book.positions.filter { $0.coin != selected }) { p in
                Divider()
                PaperHoldingView(position: p, mark: prices?.markets[p.coin]?.mark)
                PerpButton("View \(p.coin)", "perp-view-\(p.coin)", Palette.surface) { selected = p.coin }
            }
            Button("Reset paper account", role: .destructive) { resetting = true }
                .font(.subheadline.bold()).frame(minHeight: 44).foregroundStyle(Palette.danger)
                .accessibilityIdentifier("perp-reset")
        }
        .disabled(desk.filling != nil)
        .alert("Reset paper account?", isPresented: $resetting) {
            Button("Reset virtual cash", role: .destructive) { desk.reset() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Replace paper positions and history with $10,000 in virtual cash. Autopilot and your wallet are separate.")
        }
        PerpJournal(log: book.log)
    }

    @ViewBuilder private func ticket(_ prices: PerpSnapshot) -> some View {
        let result = Result {
            if let position { return try position.close(prices, now: now) }
            let quote = try prices.ticket(input, now: now)
            guard quote.margin + quote.fee <= book.cash else { throw PerpError("Reduce margin to fit your virtual cash and fees.") }
            guard book.positions.count < 16 else { throw PerpError("Close a position to make space.") }
            return quote
        }
        switch result {
        case .success(let quote):
            if !quote.closing { PerpTerms(quote: quote) }
            PerpButton(quote.closing ? "Review paper close" : "Review paper \(quote.side.rawValue.lowercased())",
                       "perp-paper-review", Palette.yellow) { desk.review = quote }
        case .failure(let error):
            Text(perpMessage(error)).foregroundStyle(Palette.danger).font(.subheadline.bold())
        }
    }
}

private struct PaperReview: View {
    @ObservedObject var desk: PerpDesk
    let quote: PerpQuote

    var body: some View {
        PerpSheet(title: "Review paper trade", cancel: { desk.review = nil }) {
            Sticker(text: "VIRTUAL FUNDS ONLY", fill: Palette.lime)
            PerpCard {
                Text("\(quote.closing ? "Close" : "Open") \(quote.row.coin) \(quote.side.rawValue)")
                    .font(.display(22)).withPerpCoin(quote.row.coin)
                PerpFact("Isolated leverage", "\(quote.leverage)x")
                PerpFact("Mark", quote.row.mark.perpPrice)
                PerpFact("Funding / hour", quote.row.fundingLabel)
                PerpTerms(quote: quote, detailed: true)
            }
            Text("Swapper checks a newer order book before simulating a fill. The price can change within 0.50% of the reviewed mark.")
                .font(.subheadline)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let time = Int(context.date.timeIntervalSince1970 * 1000)
                let seconds = max(0, (quote.expires - time + 999) / 1000)
                let ready = seconds > 0 && desk.prices?.fresh(time) == true
                PerpButton(ready ? "Confirm paper trade (\(seconds)s)" : "Review expired", "perp-paper-confirm", Palette.yellow) {
                    desk.confirm(quote)
                }.disabled(!ready)
            }
        }
    }
}
