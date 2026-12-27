import BigInt
import SwiftUI

struct PilotView: View {
    @ObservedObject var desk: PerpDesk
    @Binding var selected: String
    let prices: PerpSnapshot?
    let now: Int
    @State private var form = PilotPlan()
    @State private var command: PilotCommand?

    private var plan: PilotPlan {
        if let run = desk.pilot { return run.plan }
        var proposal = form
        proposal.coin = selected
        return proposal
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let run = desk.pilot {
                status(run)
                if let position = run.held {
                    PerpCard { PaperHoldingView(position: position, mark: prices?.row.mark) }
                }
                PerpJournal(log: run.book.log)
            } else {
                PilotProposal(form: $form, selected: $selected, prices: prices)
                PilotSettings(form: $form)
                PerpCard {
                    Text("Your paper plan").font(.display(22)).accessibilityAddTraits(.isHeader)
                    Text(plan.terms).font(.subheadline.weight(.medium)).accessibilityIdentifier("pilot-terms")
                        .withPerpCoin(plan.coin, alignment: .top)
                    PilotReplay(feed: desk.feed, plan: plan, market: prices?.row)
                    PerpButton("Review paper run", "pilot-review", Palette.yellow) { command = .start }
                        .disabled(prices == nil || !plan.valid)
                    if prices == nil { Text("Waiting for a fresh \(selected) price.").font(.footnote) }
                    if let error = desk.pilotError { Text(error).foregroundStyle(Palette.danger) }
                }
            }
        }
        .sheet(item: $command) { action in
            PerpSheet(title: action.rawValue, cancel: { command = nil }) {
                Sticker(text: "PAPER ONLY", fill: Palette.lime)
                if action == .clear {
                    Text("Discard this simulation, its positions and its journal? This won't change the paper desk or any wallet.")
                } else {
                    PerpCard {
                        Text(plan.rule.name).font(.display(22))
                        Text(plan.terms).accessibilityIdentifier("pilot-review-terms")
                            .withPerpCoin(plan.coin, alignment: .top)
                        if action == .stop {
                            Text("Close any virtual position at the current book. The journal stays on this device.")
                        } else {
                            Text("Swappy watches about every 10 seconds. A signal waits for the next price. Stops use the next observed mark, so fees, gaps or liquidation can exceed the limit.")
                            Text("Leaving pauses the run, not the clock. Missed signals are skipped. No wallet or real trades.")
                                .font(.subheadline.bold())
                        }
                    }
                }
                PerpButton(action.rawValue, "pilot-confirm", action == .clear ? Palette.pink : Palette.yellow) {
                    if action == .clear { selected = plan.coin; form = plan }
                    desk.apply(action, plan: plan)
                    command = nil
                }.disabled(action != .clear && prices == nil)
            }
        }
    }

    private func status(_ run: PilotRun) -> some View {
        PerpCard {
            HStack {
                Text(run.plan.rule.name).font(.display(21))
                Spacer()
                Sticker(text: run.status.rawValue, fill: run.status == .watching ? Palette.lime : Palette.yellow)
                    .accessibilityIdentifier("pilot-status")
            }
            Text(run.reason).font(.subheadline.bold()).padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .brutalCard(fill: Palette.mint, radius: 14, shadow: 2)
            let equity = run.book.equity(prices?.markets ?? [:], now: now)
            PerpFact("Virtual equity", equity?.perpUSD ?? "--")
            PilotResults(run: run)
            PerpFact("Price checks", String(run.count))
            PerpFact("Last check", perpStamp(run.last, date: true))
            PerpFact("Time limit", perpStamp(run.end, date: true))
            Text(run.plan.terms).font(.subheadline).withPerpCoin(run.plan.coin, alignment: .top)
            if let error = desk.pilotError { Text(error).foregroundStyle(Palette.danger) }
            if run.status == .watching {
                PerpButton("Pause Autopilot", "pilot-pause", Palette.pink) {
                    desk.apply(.pause, plan: run.plan)
                }
            } else if run.status == .paused {
                PerpButton("Review resume", "pilot-resume") { command = .resume }.disabled(prices == nil)
            }
            if run.status != .finished {
                PerpButton("End paper run", "pilot-stop", Palette.surface) {
                    if run.status == .watching { desk.apply(.pause, plan: run.plan) }
                    command = .stop
                }.disabled(prices == nil)
                Text("Pausing or leaving stops observations, not the clock. Virtual positions stay open.")
                    .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
            }
            if run.status != .watching {
                Button("Clear paper run", role: .destructive) { command = .clear }
                    .font(.headline).foregroundStyle(Palette.danger).frame(minHeight: 44)
                    .accessibilityIdentifier("pilot-clear")
            }
        }
    }
}

private struct PilotProposal: View {
    @Binding var form: PilotPlan
    @Binding var selected: String
    let prices: PerpSnapshot?
    @StateObject private var library = StrategyLibrary()
    @State private var prompt = PilotPlan.example
    @State private var error: String?
    @State private var preview: PilotPlan?
    @FocusState private var editing: Bool

    var body: some View {
        PerpCard(fill: Palette.mint) {
            Text("Build a run").font(.display(23)).accessibilityAddTraits(.isHeader)
            Text("Write a rule or paste a strategy code").font(.subheadline.bold())
            TextField("Rule or strategy code", text: $prompt, axis: .vertical)
                .lineLimit(3...6).focused($editing).autocorrectionDisabled().textInputAutocapitalization(.never)
                .padding(12).brutalCard(fill: Palette.surface, radius: 14, shadow: 2)
                .accessibilityIdentifier("pilot-input")
                .onChange(of: prompt) { _, _ in error = nil; preview = nil }
            HStack {
                Menu {
                    Section("Swapper plans") {
                        ForEach(PracticeStrategy.examples) { item in strategy(item) }
                    }
                    if let copies = library.copies, !copies.isEmpty {
                        Section("My copies") {
                            ForEach(copies) { item in strategy(item) }
                        }
                    }
                } label: {
                    Label("Use a strategy", systemImage: "doc.on.doc.fill").frame(minHeight: 44)
                }.accessibilityIdentifier("pilot-copies")
                Spacer()
                Button(editing ? "Done" : "Example") {
                    if editing { editing = false } else { prompt = PilotPlan.example }
                }.frame(minHeight: 44)
            }.font(.subheadline.bold())
            if let error { Text(error).font(.subheadline.bold()).foregroundStyle(Palette.danger) }
            PerpButton("Preview rules", "pilot-preview") { propose() }
                .disabled(prices == nil || prompt.isEmpty)
            if let preview, form == preview, selected == preview.coin {
                Text("\(preview.coin) / \(preview.rule.label). Check the settings below. Nothing started.")
                    .font(.subheadline.bold()).accessibilityIdentifier("pilot-proposal")
                    .withPerpCoin(preview.coin)
            } else {
                Text("Preview updates the settings below. It doesn't start a run or connect a wallet.")
                    .font(.footnote.weight(.medium))
            }
        }
    }

    private func strategy(_ item: PracticeStrategy) -> some View {
        Button("\(item.query.rule.label) / \(item.summary)") { prompt = item.code; editing = false }
    }

    private func propose() {
        editing = false
        guard var plan = PilotPlan.propose(prompt) else {
            error = "Follow the example. Use $100, $500 or $1,000 and a loss of 5%, 10% or 20% of the budget."
            return
        }
        let matches = prices?.markets.keys.filter { $0.uppercased() == plan.coin.uppercased() } ?? []
        guard matches.count == 1, let coin = matches.first else {
            error = "No matching perpetual. Choose an active contract."
            return
        }
        plan.coin = coin
        selected = coin
        form = plan
        preview = plan
        error = nil
    }
}

private struct PilotSettings: View {
    @Binding var form: PilotPlan
    private var ruleIndex: Int {
        switch form.rule {
        case .dip: 0
        case .trend: 1
        case .split: 2
        }
    }

    var body: some View {
        PerpCard {
            Text("Entry and exit").font(.display(21)).accessibilityAddTraits(.isHeader)
            SwappyTabs(labels: ["Dip", "Trend", "4 buys"], selected: ruleIndex, prefix: "pilot-rule") {
                guard $0 != ruleIndex else { return }
                form.rule = [.dip(5), .trend(TrendRule(allocation: 50)), .split][$0]
            }
            StrategyRuleControls(rule: $form.rule, prefix: "pilot")
            Text(form.rule.explanation).font(.subheadline.weight(.medium))
            options("Virtual budget", "budget", LabQuery.sizes, $form.budget) { "$\($0)" }
            options("Long leverage", "leverage", [1, 2, 3], $form.leverage) { "\($0)x" }
            options("Stop at loss", "loss", PilotPlan.losses, $form.loss) { "\($0)%" }
            options("Take profit", "target", PilotPlan.targets, $form.target) { $0 == 0 ? "Off" : "\($0)%" }
            options("Run length", "period", HistoryPeriod.allCases, $form.period) { $0.rawValue }
        }
    }

    private func options<T: Equatable>(_ title: String, _ id: String, _ values: [T], _ value: Binding<T>,
                                       format: (T) -> String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.bold())
            SwappyTabs(labels: values.map(format), selected: values.firstIndex(of: value.wrappedValue), prefix: "pilot-\(id)") {
                value.wrappedValue = values[$0]
            }
        }.accessibilityElement(children: .contain).accessibilityLabel(title)
    }
}

private struct PilotReplay: View {
    let feed: PerpFeed
    let plan: PilotPlan
    let market: PerpMarket?
    @State private var request: PilotPlan?
    @State private var result: PilotReport?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let result {
                Text("Historical replay").font(.headline).accessibilityIdentifier("pilot-result")
                PerpFact("Final virtual cash", result.end.perpUSD)
                PerpFact("Return", (result.end - plan.dollars).perpPercent(of: plan.dollars))
                PerpFact("Worst drawdown", result.drawdown)
                PerpFact("Entries", String(result.entries))
                Text(result.reason).font(.subheadline)
            }
            if let problem { Text(problem).font(.subheadline.bold()).foregroundStyle(Palette.danger) }
            if request != nil {
                ProgressView("Replaying closed candles...").frame(minHeight: 44)
            } else {
                PerpButton("Replay \(plan.period.rawValue) on \(plan.coin)", "pilot-replay", Palette.surface) {
                    result = nil
                    problem = nil
                    request = plan
                }.disabled(market == nil)
            }
            Text("Replay uses \(plan.interval.rawValue) closes, estimated fees and 0.05% adverse fills. No past funding or order book. Results aren't predictions.")
                .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
        }
        .onChange(of: plan) { _, _ in request = nil; result = nil; problem = nil }
        .task(id: request) {
            guard let request else { return }
            do {
                guard let market, market.coin == request.coin else { throw PerpError("Refresh the market and try again.") }
                let report = try await request.replay(market, feed: feed)
                guard !Task.isCancelled, plan == request else { return }
                result = report
            } catch {
                guard !Task.isCancelled, plan == request else { return }
                problem = perpMessage(error)
            }
            self.request = nil
        }
    }
}
