import BigInt
import SwiftUI

struct AgentDashboard: View {
    @EnvironmentObject private var library: StrategyLibrary
    @Environment(\.scenePhase) private var scene
    @State private var reload = 0
    @State private var loading = false
    @State private var problem: String?
    @State private var pilot: PilotRun?
    @State private var pilotError: String?
    @State private var openPilot = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                let tracks = library.tracks ?? []
                let reports = tracks.map { StrategyPerformance($0) }
                scoreboard(reports.compactMap { $0 }, total: tracks.count)
                if let problem { Text(problem).foregroundStyle(Palette.danger).font(.subheadline.bold()) }
                if library.tracks == nil {
                    Text("Can't read saved strategies. Your copies are untouched. Reopen the library.")
                        .foregroundStyle(Palette.danger)
                } else {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { index, item in
                        if let plan = item.plan {
                            ForwardCard(item: item, plan: plan, report: reports[index]) {
                                if library.begin(item.code) { reload += 1 }
                                else { problem = "Couldn't start tracking. Reopen the library." }
                            }
                        }
                    }
                    NavigationLink { StrategyLibraryView(showCopies: !tracks.isEmpty) } label: {
                        Label(tracks.isEmpty ? "Copy a strategy" : "Manage copies", systemImage: "doc.on.doc.fill")
                            .frame(maxWidth: .infinity)
                    }.buttonStyle(.brutal(fill: Palette.yellow)).accessibilityIdentifier("agents-library")
                }
                autopilot
                if !tracks.isEmpty {
                    Text("Spot results use Coinbase prices after saving, not the historical backtest. Checks run here, not in the background. Each simulated fill costs $0.50. Open holdings are marked without exit fees or slippage.")
                        .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
                }
            }.padding(20).frame(maxWidth: 580).frame(maxWidth: .infinity)
        }
        .background(Palette.cream).navigationTitle("Agent dashboard").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { reload += 1 } label: {
                    if loading { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                }.accessibilityLabel("Refresh dashboard").disabled(loading)
            }
        }
        .fullScreenCover(isPresented: $openPilot, onDismiss: { reload += 1 }) { PerpsView(.autopilot) }
        .task(id: scene == .active && !openPilot ? reload : nil) {
            guard scene == .active, !openPilot else { return }
            let desk = PerpDesk.open(.autopilot)
            pilot = desk.pilot
            pilotError = desk.storageError
            loading = true
            let error = await library.refresh()
            guard !Task.isCancelled else { return }
            loading = false
            problem = error
        }
    }

    private func scoreboard(_ reports: [StrategyPerformance], total: Int) -> some View {
        PerpCard(fill: Palette.mint) {
            HStack {
                VStack(alignment: .leading, spacing: 9) {
                    Sticker(text: "PAPER ONLY", fill: Palette.lime)
                    Text(total == 0 ? "Your first agent" : "Spot copies / net P&L").font(.display(21))
                    if total > 0 {
                        Text(reports.isEmpty ? "--" : strategyPnL(reports.reduce(BigInt(0)) { $0 + $1.net }))
                            .font(.mono(31)).minimumScaleFactor(0.65).lineLimit(1)
                            .accessibilityIdentifier("agents-net")
                    }
                }
                Spacer(minLength: 2)
                Image("SwappyReady").resizable().scaledToFit().frame(width: 81).accessibilityHidden(true)
            }
            if total == 0 {
                Text("Copy a spot rule to see how it does from today against buying once. No wallet needed.")
            } else {
                if reports.count == total {
                    Text(total == 1 ? "One spot copy at its last check." : "\(total) spot copies with separate budgets.")
                        .font(.subheadline.weight(.medium))
                } else {
                    Text("Only \(reports.count) of \(total) copies have prices. Unpriced copies are excluded.")
                        .font(.subheadline.weight(.medium))
                }
                if !reports.isEmpty {
                    let wins = reports.reduce(0) { $0 + $1.wins }
                    let closed = reports.reduce(0) { $0 + $1.run.exits.count }
                    PerpFact("Win rate on exits", strategyWins(wins, closed))
                }
            }
        }
    }

    private var autopilot: some View {
        PerpCard {
            HStack {
                Text("Swappy Autopilot").font(.display(21))
                Spacer(minLength: 4)
                Sticker(text: "PERPS", fill: Palette.pink)
            }
            if let pilotError { Text(pilotError).foregroundStyle(Palette.danger) }
            else if let pilot {
                Text("\(pilot.plan.coin) / \(pilot.plan.rule.name) / \(pilot.status.rawValue)")
                    .font(.headline).withPerpCoin(pilot.plan.coin)
                PilotResults(run: pilot)
                PerpFact("Last check", perpStamp(pilot.last, date: true))
                Text(pilot.reason).font(.subheadline.weight(.medium))
                DisclosureGroup("Decision journal") {
                    ForEach(pilot.book.log.indices, id: \.self) { index in
                        let item = pilot.book.log[index]
                        Divider()
                        Text(perpStamp(item.time, date: true)).font(.mono(12))
                        Text(item.text).font(.subheadline)
                    }
                }.font(.headline).frame(minHeight: 44)
            }
            Text("Separate paper run. Swappy watches prices only while Autopilot is open. Leaving pauses it, not the clock.")
                .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
            PerpButton("Open Autopilot", "agents-pilot") { openPilot = true }
        }
    }
}

struct PilotResults: View {
    let run: PilotRun
    var body: some View {
        PerpFact("Net at last check", run.lastEquity.map { ($0 - run.plan.dollars).perpUSD } ?? "--")
        if let score = run.score {
            PerpFact("Wins / closed trades", strategyWins(score.wins, score.closed))
        }
    }
}

private struct ForwardCard: View {
    let item: StrategyTrack
    let plan: PracticeStrategy
    let report: StrategyPerformance?
    let begin: () -> Void
    @State private var details = false

    var body: some View {
        PerpCard {
            HStack {
                TokenBadge(asset: plan.query.asset, size: 38).accessibilityHidden(true)
                VStack(alignment: .leading) {
                    Text(plan.query.rule.name).font(.display(19))
                    Text(plan.summary).font(.mono(13))
                }
                Spacer(minLength: 0)
                if let report { Text(strategyPnL(report.net)).font(.mono(16)) }
            }
            if let since = item.since {
                let ended = Date() >= since.addingTimeInterval(plan.query.period.duration)
                Text("Since \(since.formatted(date: .abbreviated, time: .shortened))")
                    .font(.footnote.bold()).foregroundStyle(Palette.muted)
                if let report {
                    HStack(spacing: 10) {
                        result("Copy", report.run, report.start, Palette.cyan)
                        result("Buy once", report.once, report.start, Palette.yellow)
                    }
                    if item.samples.count > 1 {
                        EquityChart(points: report.points, start: report.start, once: report.once, other: report.run, showBuys: true)
                    }
                    Text(ended ? "Tracking window ended. Showing the last available value." : report.decision)
                        .font(.subheadline.bold())
                    if let last = report.points.last {
                        Text("As of \(last.date.formatted(date: .abbreviated, time: .shortened)) / \(last.price)")
                            .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
                    }
                    if !ended {
                        let interval = plan.query.period == .week ? "30 min" : plan.query.period == .month ? "2 hours" : "1 day"
                        Text("Decision samples: \(item.samples.count) / at least \(interval) apart.")
                            .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
                    }
                    if !report.gaps.isEmpty {
                        Text("Price gaps. Skipped missed signals and scheduled buys.").font(.footnote.bold())
                            .foregroundStyle(Palette.danger)
                    }
                    DisclosureGroup(isExpanded: $details) {
                        journal(report)
                    } label: {
                        Text("Risk & decisions").font(.headline).frame(minHeight: 44)
                    }.accessibilityIdentifier("agents-details-\(item.code)")
                } else {
                    Text(ended ? "Window ended without a recorded price." : "Waiting for the first post-copy price. Refresh when online.")
                        .font(.subheadline)
                }
            } else {
                Text("This older copy has no saved start date.").font(.subheadline)
                PerpButton("Track from today", "agents-track-\(item.code)", Palette.yellow, action: begin)
            }
        }
    }

    private func result(_ title: String, _ run: LabRun, _ start: BigUInt, _ fill: Color) -> some View {
        VStack(spacing: 3) {
            Text(title).font(.display(15))
            Text(labMoney(run.end)).font(.mono(16)).minimumScaleFactor(0.65).lineLimit(1)
            Text(labChange(run.end, from: start)).font(.mono(13))
        }.frame(maxWidth: .infinity).padding(.vertical, 8).brutalCard(fill: fill, radius: 12, shadow: 2)
            .accessibilityElement(children: .combine)
    }

    private func journal(_ report: StrategyPerformance) -> some View {
        let run = report.run
        let events = Set(run.entries + run.exits + report.gaps).sorted(by: >)
        return VStack(alignment: .leading, spacing: 12) {
            PerpFact("Realized P&L", strategyPnL(report.realized))
            PerpFact("Open P&L", strategyPnL(report.net - report.realized))
            PerpFact("Worst drawdown", run.drawdown)
            PerpFact("Win rate on exits", strategyWins(report.wins, run.exits.count))
            PerpFact("Fills / fees", "\(run.entries.count + run.exits.count) / \(run.fees)")
            Text(plan.query.rule.explanation).font(.subheadline)
            Text(plan.query.rule.risk).font(.subheadline.bold())
            Text("Signals fill at the next sample. Refreshing updates the mark, not the rule.")
                .font(.footnote).foregroundStyle(Palette.muted)
            if events.isEmpty { Text("No fills yet. The budget is still in cash.").font(.subheadline.bold()) }
            ForEach(events, id: \.self) { index in
                let point = report.points[index]
                Divider()
                Text(point.date.formatted(date: .abbreviated, time: .shortened)).font(.mono(12))
                if report.gaps.contains(index) { Text("Price gap. Skipped missed signals.").font(.subheadline) }
                if run.entries.contains(index) || run.exits.contains(index) {
                    let buy = run.entries.contains(index)
                    let trigger = plan.query.rule == .split ? "Scheduled buy" : buy ? "Paper buy" : "Paper exit"
                    PerpFact(trigger, point.price)
                    if index > 0 && plan.query.rule != .split {
                        let reason = plan.query.rule.label
                        Text("\(reason) rule triggered at \(report.points[index - 1].price) on the previous sample.")
                            .font(.footnote)
                    }
                }
            }
        }
    }
}
