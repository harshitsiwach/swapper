import BigInt
import SwiftUI

struct StrategyLabView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var query: LabQuery
    @State private var retry = 0
    @State private var loading = true
    @State private var report: Backtest?
    @State private var prices: [Asset: ValuePoint] = [:]
    @State private var rule = TrendRule()
    @State private var moving: Bool

    init(initial: LabQuery) {
        _query = State(initialValue: initial)
        _moving = State(initialValue: initial.moving)
    }

    private struct Request: Equatable {
        let query: LabQuery
        let retry: Int
        let active: Bool
    }
    private var request: Request { Request(query: query, retry: retry, active: phase == .active) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        Image("SwappyThink").resizable().scaledToFit().frame(width: 72).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 5) {
                            Sticker(text: "SIMULATION ONLY", fill: Palette.pink)
                            Text(query.paper ? "Virtual portfolio" : moving ? "Moving average" : "One buy or four?").font(.display(23))
                            Text("No wallet, quotes or real funds").font(.footnote.bold())
                        }
                    }
                    choices(["Backtest", "SMA", "Paper trade"], selected: query.paper ? 2 : moving ? 1 : 0) {
                        query.paper = $0 == 2
                        moving = $0 == 1
                    }
                    HStack(spacing: 12) {
                        SwappyMarketPicker(asset: $query.asset).accessibilityIdentifier("lab-market")
                        if !query.paper {
                            choices(LabQuery.periods.map(\.rawValue), selected: LabQuery.periods.firstIndex(of: query.period)) {
                                query.period = LabQuery.periods[$0]
                            }
                        } else {
                            Spacer()
                            if let point = prices[query.asset] {
                                Text(point.price).font(.mono(18)).minimumScaleFactor(0.7)
                            }
                        }
                    }
                    choices(["$100", "$500", "$1,000"], selected: LabQuery.sizes.firstIndex(of: query.dollars)) {
                        query.dollars = LabQuery.sizes[$0]
                    }.accessibilityHint("Simulated budget, including entry fees")
                    if moving { ruleEditor }
                    if loading {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(query.paper ? "Checking Coinbase prices..." : "Replaying price history...").font(.headline)
                        }.frame(maxWidth: .infinity, minHeight: 100).brutalCard(fill: Palette.mint)
                    }
                    if !loading && (query.paper ? prices[query.asset] == nil : report == nil) {
                        Text("Not enough recent Coinbase data. Try another market or refresh.").font(.headline)
                        ActionButton(title: "Retry prices", symbol: "arrow.clockwise") { retry += 1 }
                    }
                    if query.paper {
                        PaperDesk(query: $query, prices: prices, refresh: { retry += 1 })
                    } else if let report, !loading {
                        if !moving {
                            comparison(report, other: report.split)
                        } else if let run = report.trend(rule) {
                            comparison(report, other: run)
                        } else {
                            Text("Too few samples. Choose a shorter slow average or a different window.").font(.headline)
                        }
                    }
                }.padding(20).frame(maxWidth: 580)
            }
            .background(Palette.cream).navigationTitle("Strategy Lab").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close Strategy Lab").accessibilityIdentifier("lab-close")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { retry += 1 } label: { Image(systemName: "arrow.clockwise") }
                        .disabled(loading).accessibilityLabel("Refresh prices")
                }
            }
        }.foregroundStyle(Palette.ink).tint(Palette.ink).buttonStyle(.plain)
            .presentationBackground(Palette.cream).presentationDragIndicator(.visible)
            .task(id: request) { await load(request) }
    }

    private func load(_ key: Request) async {
        loading = true
        prices = [:]
        report = nil
        guard key.active else { return }
        if key.query.paper {
            while !Task.isCancelled {
                let snapshot = try? await MarketSnapshot.fetch()
                guard !Task.isCancelled, request == key else { return }
                prices = Dictionary(uniqueKeysWithValues: PulseQuery.supported.compactMap { asset in
                    snapshot?.reference(for: asset).map { (asset, $0) }
                })
                loading = false
                do { try await Task.sleep(for: .seconds(45)) } catch { return }
            }
        } else {
            let points = try? await PriceHistory.shared.series(for: key.query.asset, period: key.query.period)
            guard !Task.isCancelled, request == key else { return }
            report = Backtest(key.query, points: points ?? [], now: Date())
            loading = false
        }
    }

    private func choices(_ labels: [String], selected: Int?, select: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 0) {
            ForEach(labels.indices, id: \.self) { index in
                Button { select(index) } label: {
                    Text(labels[index]).font(.display(16)).minimumScaleFactor(0.8)
                        .foregroundStyle(selected == index ? Palette.yellow : Palette.ink)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(selected == index ? Palette.ink : .clear, in: Capsule()).contentShape(Rectangle())
                }.accessibilityAddTraits(selected == index ? .isSelected : []).accessibilityIdentifier("lab-\(labels[index])")
            }
        }.padding(3).brutalCard(fill: .white, radius: 25, shadow: 2)
    }

    private var ruleEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            rulePicker("Fast samples", TrendRule.fastOptions, $rule.fast)
            rulePicker("Slow samples", TrendRule.slowOptions, $rule.slow)
            rulePicker("Cash per entry", TrendRule.allocations, $rule.allocation, suffix: "%")
            Text("Buy when the fast average is above the slow one. Sell at or below it. Fill at the next sample. Averages count samples, not days.")
                .font(.subheadline)
        }.padding(14).brutalCard(fill: Palette.mint, radius: 18, shadow: 3)
    }

    private func rulePicker(_ title: String, _ values: [Int], _ value: Binding<Int>, suffix: String = "") -> some View {
        HStack(spacing: 8) {
            Text(title).font(.subheadline.bold()).frame(maxWidth: .infinity, alignment: .leading)
            choices(values.map { "\($0)" + suffix }, selected: values.firstIndex(of: value.wrappedValue)) {
                value.wrappedValue = values[$0]
            }.frame(minWidth: 165)
        }.accessibilityElement(children: .contain).accessibilityLabel(title)
    }

    @ViewBuilder private func comparison(_ result: Backtest, other: LabRun) -> some View {
        let label = moving ? "SMA \(rule.fast)/\(rule.slow)" : "Four buys"
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                score("Buy once", result.once, result.start, Palette.yellow)
                score(label, other, result.start, Palette.cyan)
            }
            EquityChart(result: result, other: other, showBuys: !moving)
            HStack {
                Text(result.points[0].date, format: .dateTime.day().month(.abbreviated).year())
                Spacer()
                Text(result.points[result.points.count - 1].date, format: .dateTime.day().month(.abbreviated).year())
            }.font(.caption.bold()).foregroundStyle(Palette.muted)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow { Text("Risk & cost"); Text("Once"); Text(label) }.font(.display(14))
                GridRow { Text("Worst dip"); Text(result.once.drawdown); Text(other.drawdown) }
                GridRow { Text("Time invested"); Text(result.once.exposure); Text(other.exposure) }
                GridRow { Text("Fees"); Text(result.once.fees); Text(other.fees) }
            }.font(.mono(13)).accessibilityIdentifier("lab-risk")
            if moving {
                Text("\(other.entries.count) buys, \(other.exits.count) sales over \(result.points.count) samples").font(.footnote.bold())
            }
        }.padding(14).brutalCard(fill: .white, radius: 22, shadow: 4)
        Text(moving ? result.trendLesson(other) : result.lesson).font(.headline).fixedSize(horizontal: false, vertical: true)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .brutalCard(fill: Palette.mint, radius: 18, shadow: 3).accessibilityIdentifier("lab-result")
        Text(moving
             ? "No borrowing or shorting. Includes idle cash and $0.50 per trade. No slippage. Open positions are valued without a final sale."
             : "Both start with $\(query.dollars). Buy once at the start, or split the budget equally across four dates. Dots mark the four buys. Includes unspent cash and $0.50 per buy. No exit costs or slippage.")
            .font(.subheadline)
        Text("Coinbase USD samples, not a forecast or a Rift quote. Try asking: \"Backtest SMA on ETH this week\".")
            .font(.footnote).foregroundStyle(Palette.muted)
    }

    private func score(_ name: String, _ run: LabRun, _ start: BigUInt, _ fill: Color) -> some View {
        VStack(spacing: 4) {
            Text(name).font(.display(16))
            Text(labMoney(run.end)).font(.mono(17)).lineLimit(1).minimumScaleFactor(0.65)
            Text(labChange(run.end, from: start)).font(.mono(14))
        }.frame(maxWidth: .infinity).padding(.vertical, 9).brutalCard(fill: fill, radius: 14, shadow: 2)
            .accessibilityElement(children: .combine)
    }
}

private struct EquityChart: View {
    let result: Backtest
    let other: LabRun
    let showBuys: Bool

    var body: some View {
        Canvas { context, size in
            let values = result.once.curve + other.curve + [result.start]
            guard let minimum = values.min(), let maximum = values.max() else { return }
            let span = result.points[result.points.count - 1].date.timeIntervalSince(result.points[0].date)
            func point(_ i: Int, _ v: BigUInt) -> CGPoint {
                let x = result.points[i].date.timeIntervalSince(result.points[0].date) / span
                let y = Double(maximum - v) / max(1, Double(maximum - minimum))
                return CGPoint(x: 6 + (size.width - 12) * x, y: 6 + (size.height - 12) * y)
            }
            var baseline = Path()
            baseline.addLines([point(0, result.start), point(result.points.count - 1, result.start)])
            context.stroke(baseline, with: .color(Palette.muted), style: StrokeStyle(lineWidth: 1, dash: [4, 5]))
            for (run, fill) in [(result.once, Palette.yellow), (other, Palette.cyan)] {
                let points = run.curve.enumerated().map { point($0.offset, $0.element) }
                var path = Path()
                path.addLines(points)
                context.stroke(path, with: .color(Palette.ink), style: StrokeStyle(lineWidth: 4.5, lineJoin: .round))
                context.stroke(path, with: .color(fill), style: StrokeStyle(lineWidth: 2.2, lineJoin: .round))
                if showBuys && run.entries.count > 1 {
                    for i in run.entries {
                        let circle = Path(ellipseIn: CGRect(x: points[i].x - 5, y: points[i].y - 5, width: 10, height: 10))
                        context.fill(circle, with: .color(fill))
                        context.stroke(circle, with: .color(Palette.ink), lineWidth: 2)
                    }
                }
            }
        }.frame(height: 122).accessibilityHidden(true)
    }
}

private struct PaperDesk: View {
    @Binding var query: LabQuery
    let prices: [Asset: ValuePoint]
    let refresh: () -> Void
    @State private var book = PaperBook.read()
    @State private var pending: PaperFill?
    @State private var showAll = false
    @State private var reset = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let book {
                TimelineView(.periodic(from: .now, by: 5)) { clock in
                    balances(book, now: clock.date)
                }
                if let message { Text(message).font(.headline).accessibilityIdentifier("paper-status") }
                if !book.fills.isEmpty {
                    Text("Performance history").font(.display(20))
                    Text("Portfolio value after each trade and return since start. A missing price leaves a gap.").font(.footnote)
                    ForEach(book.fills.indices.reversed().prefix(showAll ? book.fills.count : 5), id: \.self) { i in
                        let fill = book.fills[i]
                        VStack(alignment: .leading, spacing: 5) {
                            Text("\(fill.label) @ \(fill.price.price)").font(.headline)
                            if let amount = book.equity[i] {
                                Text("\(labMoney(amount)) / \(labChange(amount, from: PaperBook.start))").font(.mono(15))
                            } else { Text("Value unavailable").font(.footnote) }
                            Text(fill.price.date, format: .dateTime.day().month().year().hour().minute()).font(.caption)
                        }.accessibilityElement(children: .combine)
                    }
                    if book.fills.count > 5 {
                        Button(showAll ? "Show recent" : "Show all trades") { showAll.toggle() }.frame(minHeight: 44)
                    }
                }
            } else {
                Text("Couldn't read this paper portfolio. Reset it to start again.").foregroundStyle(Palette.danger)
            }
            Text("Starts with $10,000 virtual cash. Trades use sampled Coinbase USD prices and a $0.50 fee per trade, without slippage. Saved only on this device.")
                .font(.footnote).foregroundStyle(Palette.muted)
            if book?.fills.isEmpty != true {
                Button("Reset paper portfolio") { reset = true }.frame(minHeight: 44).font(.headline)
            }
        }
        .alert("Confirm paper trade", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
               presenting: pending) { fill in
            Button("Record paper trade") { confirm(fill) }
            Button("Cancel", role: .cancel) {}
        } message: { fill in
            Text("\(fill.label) at \(fill.price.price) per coin. Includes a $0.50 fee. Virtual funds only.")
        }
        .confirmationDialog("Erase all simulated trades and restart with $10,000?", isPresented: $reset, titleVisibility: .visible) {
            Button("Reset virtual funds", role: .destructive) {
                UserDefaults.standard.removeObject(forKey: PaperBook.key)
                book = PaperBook()
                message = nil
            }
        }
    }

    private func balances(_ book: PaperBook, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("PAPER VALUE").font(.mono(13))
                if let total = book.value(prices: prices, now: now) {
                    Text(labMoney(total)).font(.display(32)).accessibilityIdentifier("paper-value")
                    Text("\(labChange(total, from: PaperBook.start)) since start").font(.mono(15))
                } else { Text("Total unavailable until prices refresh.").font(.headline) }
                Divider()
                Text("Cash: \(labMoney(book.cash))").font(.headline).accessibilityIdentifier("paper-cash")
                if book.positions.isEmpty { Text("No coins yet. Choose a market and budget to practise.") }
                ForEach(PulseQuery.supported) { asset in
                    if let units = book.positions[asset] {
                        Button { query.asset = asset } label: {
                            HStack {
                                TokenBadge(asset: asset, size: 25)
                                Text(asset.ticker).font(.display(16))
                                Spacer()
                                Text(Amounts.fromUnits(String(units), decimals: 12)).font(.mono(14))
                                Image(systemName: "chevron.right")
                            }.frame(minHeight: 44)
                        }
                    }
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading).brutalCard(fill: Palette.mint, radius: 22, shadow: 4)
            if let point = prices[query.asset] {
                let buy = PaperFill(assetID: query.asset.id, dollars: query.dollars, price: point)
                Text("Coinbase as of \(point.date.formatted(date: .omitted, time: .standard))").font(.caption.bold())
                if buy.fresh(at: now) {
                    let affordable = book.cash >= BigUInt(query.dollars * 100)
                    ActionButton(title: "Paper buy \(query.asset.ticker)") { pending = buy }
                        .disabled(!affordable).accessibilityIdentifier("paper-buy")
                    if !affordable { Text("Not enough virtual cash. Choose a smaller amount or sell a holding.") }
                    if book.positions[query.asset] != nil {
                        Button { pending = PaperFill(assetID: query.asset.id, dollars: nil, price: point) } label: {
                            Text("Paper sell all \(query.asset.ticker)").frame(maxWidth: .infinity)
                        }.buttonStyle(.brutal(fill: Palette.pink)).accessibilityIdentifier("paper-sell")
                    }
                } else { ActionButton(title: "Refresh paper prices", action: refresh) }
            }
        }
    }

    private func confirm(_ fill: PaperFill) {
        guard PaperBook.read()?.fills == book?.fills else {
            message = "The saved portfolio changed. Reopen Paper trade before recording a trade."
            return
        }
        guard var updated = book, updated.trade(fill, now: Date(), prices: prices),
              let data = try? JSONEncoder().encode(updated.fills) else {
            message = "Not recorded. Refresh the price and check your virtual funds."
            return
        }
        UserDefaults.standard.set(data, forKey: PaperBook.key)
        book = updated
        message = "Paper trade recorded. No real funds moved."
    }
}
