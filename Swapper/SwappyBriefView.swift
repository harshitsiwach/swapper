import BigInt
import SwiftUI
import UserNotifications

struct BriefMove {
    let current, previous: BigUInt

    init?(_ holding: Holding, rows: [PulseReading]) {
        guard let balance = holding.balance, (0...36).contains(balance.decimals),
              let row = rows.first(where: { $0.asset.ticker == holding.asset.marketSymbol }) else { return nil }
        let divisor = BigUInt(10).power(balance.decimals + 16)
        current = (row.last.value * balance.units + divisor / 2) / divisor
        previous = (row.first.value * balance.units + divisor / 2) / divisor
    }

    var label: String {
        let sign = current > previous ? "+" : current < previous ? "-" : ""
        return "\(labMoney(current)) / \(sign)\(labMoney(max(current, previous) - min(current, previous)))"
    }
}

struct SwappyBriefView: View {
    let memory: SwappyMemory
    let followUp: (PulseQuery) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @EnvironmentObject private var wallets: WalletStore
    @AppStorage(Preferences.hideBalances) private var hidden = false
    @State private var snapshot: PulseSnapshot?
    @State private var attempt = 0
    @State private var lesson: PulseLens?
    @State private var engine = "Local rules"
    @State private var board = false
    @State private var research: Asset?

    private var markets: MarketBoard { MarketBoard(assets: memory.assets) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 12) {
                        Image("SwappyHello").resizable().scaledToFit().frame(width: 80).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(snapshot?.checked ?? .now, format: .dateTime.weekday().day().month()).font(.mono(14))
                            Text("The last 24 hours").font(.display(23))
                        }
                    }
                    if let snapshot {
                        readings(snapshot)
                        if !snapshot.rows.isEmpty && !hidden && scene == .active {
                            BriefPositions(scope: wallets.portfolioScope, readings: snapshot.rows)
                                .id(wallets.portfolioScope).privacySensitive()
                        } else if hidden {
                            Label("Wallet balances are hidden in Settings.", systemImage: "lock.fill").font(.footnote)
                        }
                    } else {
                        ProgressView("Checking Coinbase...").frame(maxWidth: .infinity, minHeight: 100)
                    }
                    ActionButton(title: "Explore charts", symbol: "chart.xyaxis.line") { board = true }
                    MarketIntelCard(section: .news, assets: memory.assets, attempt: attempt)
                    MarketIntelCard(section: .sentiment, assets: memory.assets, attempt: attempt)
                    BriefReminder()
                    Text("Choose your markets and briefing style in Swappy Memory. Prices are sampled USD references, not Rift quotes or a forecast.")
                        .font(.footnote).foregroundStyle(Palette.muted)
                }.padding(20).frame(maxWidth: 580)
            }
            .background(Palette.cream).navigationTitle("Daily brief").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close brief").accessibilityIdentifier("brief-close")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { attempt += 1 } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("Refresh brief")
                }
            }
        }.foregroundStyle(Palette.ink).tint(Palette.ink).buttonStyle(.plain)
            .presentationBackground(Palette.cream).presentationDragIndicator(.visible)
            .task(id: scene == .active ? attempt : -1) {
                snapshot = nil
                guard scene == .active else { return }
                while !Task.isCancelled {
                    let value = await PulseSnapshot.load(assets: memory.assets, period: .day)
                    guard !Task.isCancelled else { return }
                    snapshot = value
                    do { try await Task.sleep(for: .seconds(60)) } catch { return }
                }
            }
            .sheet(isPresented: $board) {
                SwappyBoardView(initial: markets, engine: "Daily brief") { query in
                    board = false
                    followUp(query)
                }
            }
            .sheet(item: $research) { asset in SwappyResearchView(initial: ResearchQuery(asset: asset, period: .day)) }
    }

    private func readings(_ data: PulseSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(PulseReading.boardBrief(markets, readings: data.rows)).font(.headline)
                .accessibilityIdentifier("brief-summary")
            ForEach(memory.assets) { asset in
                Button { research = asset } label: {
                    HStack {
                        TokenBadge(asset: asset, size: 28)
                        Text(asset.ticker).font(.display(16))
                        if let row = data.rows.first(where: { $0.asset == asset }) {
                            Sparkline(points: row.points).frame(maxWidth: .infinity).frame(height: 33)
                            VStack(alignment: .trailing, spacing: 4) {
                                Text(row.last.price).font(.mono(14))
                                ChangeBadge(text: row.value(.move))
                            }
                        } else { Spacer(); Text("Unavailable").font(.footnote.bold()) }
                        Image(systemName: "arrow.up.right").font(.caption.bold())
                    }.frame(minHeight: 46).contentShape(Rectangle())
                }.accessibilityHint("Research \(asset.ticker)").accessibilityIdentifier("brief-research-\(asset.ticker)")
            }
            if data.rows.count == memory.assets.count {
                Text(PulseReading.boardBrief(MarketBoard(assets: memory.assets, lens: .dip), readings: data.rows))
                    .font(.subheadline.bold())
                if memory.guided {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Swappy explains / \(engine)").font(.mono(12))
                        Text((lesson ?? .dip).explanation).font(.subheadline)
                    }.padding(12).frame(maxWidth: .infinity, alignment: .leading).brutalCard(fill: Palette.mint, shadow: 2)
                        .task(id: data.checked) {
                            let request = CoachRequest.briefingLesson(data.rows)
                            if case .pulse(let query) = request.action { lesson = query.lens }
                            engine = "Local rules"
                            guard let answer = try? await Swappy.coach(request), !Task.isCancelled,
                                  case .pulse(let query) = answer.action else { return }
                            lesson = query.lens
                            engine = answer.engine
                        }
                }
            } else {
                Button("Retry missing prices") { attempt += 1 }.buttonStyle(.brutal(fill: Palette.yellow))
            }
            if let checked = data.checked {
                Text("Coinbase / Checked \(checked.formatted(date: .omitted, time: .shortened))").font(.footnote.bold())
            }
        }.padding(15).brutalCard(fill: Palette.surface, radius: 20, shadow: 4)
    }
}

private struct BriefPositions: View {
    let scope: PortfolioScope
    let readings: [PulseReading]
    @State private var request: UUID?
    @State private var holdings: [Holding]?

    private func matches(_ asset: Asset) -> Bool {
        readings.contains { $0.asset.ticker == asset.marketSymbol }
    }

    var body: some View {
        let networks = scope.accounts.filter { account in
            AssetRegistry.all.contains { $0.walletSupported && $0.chain == account.id && matches($0) }
        }.map { $0.native.chainMeta.name }
        VStack(alignment: .leading, spacing: 12) {
            Text("What moved in my wallet?").font(.display(18))
            if networks.isEmpty {
                Text("Connect a wallet from the swap screen to check supported holdings.").font(.subheadline)
            } else if request != nil {
                if let holdings {
                    ForEach(holdings) { holding in
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(holding.asset.ticker) on \(holding.asset.chainMeta.name)").font(.subheadline.bold())
                            Text(BriefMove(holding, rows: readings)?.label ?? "Unavailable").font(.mono(14))
                        }
                    }
                    Text("Current value / 24h price effect on today's units. Not P&L. Excludes trades, fees and transfers.").font(.footnote)
                } else { ProgressView("Checking balances...") }
                Button("Hide balances") { holdings = nil; request = nil }.frame(minHeight: 44)
            } else {
                Text("\(networks.joined(separator: ", ")). Public RPCs receive your connected addresses. No addresses go to Swappy AI, price providers or Rift.")
                    .font(.subheadline)
                Button("Check balances") { request = UUID() }.buttonStyle(.brutal(fill: Palette.cyan))
            }
        }.padding(15).frame(maxWidth: .infinity, alignment: .leading).brutalCard(fill: Palette.card, shadow: 3)
            .task(id: request) {
                guard request != nil else { return }
                var rows: [Holding] = []
                await scope.readHoldings(matching: matches) { rows.append($0) }
                guard !Task.isCancelled else { return }
                holdings = rows
                do { try await Task.sleep(for: .seconds(90)) } catch { return }
                holdings = nil
                request = nil
            }
    }
}

enum DailyBriefReminder {
    static let key = "swappy.daily.brief"

    static func turnOff() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [key])
        center.removeDeliveredNotifications(withIdentifiers: [key])
    }
}

private struct BriefReminder: View {
    private let key = DailyBriefReminder.key
    private let center = UNUserNotificationCenter.current()
    @State private var enabled: Bool?
    @State private var issue = false
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("9 AM reminder").font(.display(19))
            Text("Local time. No financial data in notifications. Separate from Swappy Memory.").font(.footnote)
            if let enabled {
                ActionButton(title: enabled ? "Turn off reminder" : "Remind me daily", symbol: "bell", busy: busy) {
                    busy = true
                    Task { await toggle(enabled) }
                }
            }
            if issue { Text("Check notification permissions in Settings.").foregroundStyle(Palette.danger) }
        }.task { enabled = await center.pendingNotificationRequests().contains { $0.identifier == key } }
    }

    private func toggle(_ on: Bool) async {
        defer { busy = false }
        issue = false
        if on {
            DailyBriefReminder.turnOff()
            enabled = false
            return
        }
        do {
            guard try await center.requestAuthorization(options: [.alert, .sound]) else { issue = true; return }
            let content = UNMutableNotificationContent()
            content.title = "Swappy daily brief"
            content.body = "Open Swappy for your market update."
            let trigger = UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: 9, minute: 0), repeats: true)
            try await center.add(UNNotificationRequest(identifier: key, content: content, trigger: trigger))
            enabled = true
        } catch { issue = true }
    }
}
