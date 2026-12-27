import SwiftUI

struct SwappyTabs: View {
    let labels: [String]
    let selected: Int?
    let prefix: String
    let select: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(labels.indices, id: \.self) { index in
                Button { select(index) } label: {
                    Text(labels[index]).font(.display(16)).lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(selected == index ? Palette.yellow : Palette.ink)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(selected == index ? Palette.ink : .clear, in: Capsule()).contentShape(Rectangle())
                }.accessibilityAddTraits(selected == index ? .isSelected : [])
                    .accessibilityIdentifier("\(prefix)-\(labels[index])")
            }
        }.padding(4).brutalCard(fill: Palette.surface, radius: 26, shadow: 2)
    }
}

struct SwappyView: View {
    private enum Reply: Identifiable {
        case memory, brief, agents, launch, radar, tools, limits
        case suggestion(SwappyIntelligence.Hint)
        case about, help(String), ready(SwapDraft, String)
        case pulse(PulseQuery, String), practice(TradeLesson, String, PracticeTrade = PracticeTrade())
        case strategies(saved: Bool), lab(LabQuery)
        case research(ResearchQuery)
        case boards(MarketBoard?, String)
        case price(Asset, PriceAlert.Direction, String), gas(FeeNetwork?, String)

        var id: String {
            switch self {
            case .memory: "Swappy Memory"
            case .brief: "Daily brief"
            case .agents: "Agent dashboard"
            case .launch: "Launch replay"
            case .radar: "Meme Radar"
            case .tools: "Swappy tools"
            case .limits: "Swappy's limits"
            case .suggestion: "Tool suggestion"
            case .about: "How I work"
            case .help: "One more detail"
            case .ready: "Draft ready!"
            case .pulse: "Market pulse"
            case .practice: "Trade lab"
            case .strategies: "Strategy library"
            case .lab: "Strategy Lab"
            case .research: "Deep research"
            case .boards: "Swappy Boards"
            case .price: "Price alerts"
            case .gas: "Gas tracker"
            }
        }

        var avatar: String {
            switch self {
            case .help: "SwappyHelp"
            case .ready: "SwappyReady"
            default: "SwappyHello"
            }
        }

        var caption: String {
            switch self {
            case .help: "No quote requested"
            case .suggestion, .tools, .limits: "On device. Nothing has run."
            case .ready(_, let engine): engine + " · On device"
            default: Swappy.status
            }
        }

        var height: CGFloat {
            switch self {
            case .help: 420
            case .suggestion, .limits: 420
            case .ready: 575
            default: 550
            }
        }
    }

    private enum Goal: String, CaseIterable {
        case practice = "Practice", markets = "Markets", swap = "My swap"

        var example: String {
            switch self {
            case .practice: "What if SOL drops 10%?"
            case .markets: "Compare BTC and SOL this week"
            case .swap: SwappyRequest.example
            }
        }

        var examples: [String] {
            switch self {
            case .practice: ["Show strategies", "What if SOL drops 10%?", "Backtest SMA on ETH", "Paper trade BTC",
                             "Show me how liquidity can disappear"]
            case .markets: ["Compare BTC and SOL this week", "Research ETH this month",
                            "Alert me when ETH falls below $2,000", "Build a BTC and SOL board with news"]
            case .swap: ["Swap 25 USDC on Base to ETH on Ethereum", "Swap 0.1 ETH on Ethereum to USDC on Base",
                         "Swap 1 SOL on Solana to BTC on Bitcoin", "Swap 0.002 BTC on Bitcoin to ETH on Arbitrum",
                         "Swap 0.5 SOL on Solana to USDC on Arbitrum", "Swap 0.01 ETH on Base to BTC on Bitcoin",
                         "Base gas below 1 gwei"]
            }
        }
    }

    @ObservedObject var viewModel: SwapViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var text = ""
    @State private var submitting = false
    @State private var reply: Reply?
    @State private var perps: PerpMode?
    @State private var question: SwappyQuestion?
    @State private var voice = false
    @State private var accepted: SwapDraft?
    @State private var topic: SwappyTopic?
    @State private var memory = SwappyMemory.read()
    @State private var goal = Goal.practice
    @FocusState private var editing: Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header.id("top")
                    if viewModel.store.activeOrder != nil {
                        Text("Order checks are paused. Return to Swap to resume tracking.")
                            .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
                    }
                    hero
                    composer
                    tools
                    Button {
                        editing = false
                        reply = .memory
                    } label: {
                        HStack {
                            Label("Swappy Memory", systemImage: "lock.fill").font(.display(16))
                            Spacer()
                            Text(memory.map { "\($0.learned.count)/3 checks" } ?? "Off").font(.mono(13))
                            Image(systemName: "chevron.right").font(.caption.bold())
                        }.padding(.horizontal, 4).frame(minHeight: 44).contentShape(Rectangle())
                    }.disabled(submitting).accessibilityIdentifier("swappy-memory")
                    Label("Requests stay on device. Spot charts use Coinbase and perps use Hyperliquid. Meme Radar uses Jupiter and can check a mint on Solana. Swap quotes send the pair and amount to Rift.",
                          systemImage: "lock.fill")
                        .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted).padding(.top, 4)
                }.padding(.horizontal, 21).padding(.top, 10).padding(.bottom, 26)
                    .frame(maxWidth: 580).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: topic) { _, _ in proxy.scrollTo("top", anchor: .top) }
            .background(PaperBackground().ignoresSafeArea())
        }
        .foregroundStyle(Palette.ink).tint(Palette.ink).buttonStyle(.plain)
        .fullScreenCover(item: $perps) { PerpsView($0) }
        .sheet(item: $reply, onDismiss: {
            memory = SwappyMemory.read()
            if let accepted { viewModel.useDraft(accepted); dismiss() }
        }) { response in
            switch response {
            case .memory: SwappyMemoryView(original: memory)
            case .agents: StrategyLabView(initial: nil, dashboard: true)
            case .launch: LaunchReplayView()
            case .radar: MemeRadarView(trackingPaused: viewModel.store.activeOrder != nil)
            case .brief: SwappyBriefView(memory: memory ?? SwappyMemory(), followUp: askAbout)
            case .boards(let board, let engine):
                SwappyBoardView(initial: board, engine: engine, followUp: askAbout)
            case .strategies(let saved): StrategyLabView(initial: nil, showCopies: saved)
            case .lab(let query):
                StrategyLabView(initial: query)
            case .research(let query):
                SwappyResearchView(initial: query) { selection in
                    topic = [.day, .week].contains(selection.period)
                        ? .market(PulseQuery(assets: [selection.asset], period: selection.period)) : nil
                }
            case .pulse(let query, let engine):
                MarketPulseView(query: query, engine: engine) { value in
                    topic = value.assets.count <= 2 ? .market(value) : nil
                } followUp: { example in
                    text = example
                    reply = nil
                }
            case .practice(let lesson, let engine, let trade):
                TradePracticeView(start: lesson, engine: engine, initial: trade)
            case let .price(asset, direction, target):
                PriceAlertsView(initial: MarketPair(fromId: asset.id, toId: nil), target: target, direction: direction)
            case let .gas(network, target):
                GasView(initial: network, target: target)
            default: popup(response)
            }
        }
        .sheet(item: $question) { value in
            SwappyInsights(question: value, viewModel: viewModel)
        }
        .sheet(isPresented: $voice) {
            SwappyVoice(replacing: !text.isEmpty) { text = $0 }
        }
        .onChange(of: scene) { _, phase in if phase != .active { submitting = false } }
        .task(id: submitting) {
            guard submitting else { return }
            do {
                if let request = CoachRequest.parse(text, topic: topic) {
                    let response = try await Swappy.coach(request)
                    guard !Task.isCancelled else { return }
                    switch response.action {
                    case .memory: reply = .memory
                    case .agents: reply = .agents
                    case .launch: reply = .launch
                    case .radar: reply = .radar
                    case .tools: reply = .tools
                    case .limits: reply = .limits
                    case .brief: reply = .brief
                    case .boards(let board): reply = .boards(board, response.engine)
                    case .pulse(let query): reply = .pulse(query, response.engine)
                    case .practice(let lesson, let trade): reply = .practice(lesson, response.engine, trade)
                    case .strategies(let saved): reply = .strategies(saved: saved)
                    case .lab(let query): reply = .lab(query)
                    case .research(let query): reply = .research(query)
                    case .price(let asset, let direction, let target): reply = .price(asset, direction, target)
                    case .gas(let network, let target): reply = .gas(network, target)
                    case .resize(let draft): showDraft(draft, engine: response.engine)
                    case .help(let message): showHelp(message)
                    }
                } else {
                    topic = nil
                    let response = try await Swappy.prepare(text)
                    guard !Task.isCancelled else { return }
                    showDraft(response.draft, engine: response.engine)
                }
            } catch {
                guard !Task.isCancelled else { return }
                showHelp(error.localizedDescription)
            }
            submitting = false
        }
    }

    private func askAbout(_ query: PulseQuery) {
        topic = .market(query)
        text = query.lens == .dip ? "What was its range?" : "What was its biggest dip?"
        reply = nil
    }

    private func showDraft(_ draft: SwapDraft, engine: String) {
        topic = .draft(draft)
        reply = .ready(draft, engine)
    }

    private func showHelp(_ message: String) {
        if let suggestion = SwappyIntelligence.shared?.suggest(text) {
            reply = .suggestion(suggestion.hint)
        } else {
            reply = .help(message)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                Image(systemName: "arrow.left").font(.headline.bold()).frame(width: 44, height: 44)
                    .brutalCard(fill: Palette.cream, radius: 22, shadow: 3)
            }.accessibilityLabel("Back to swap")
            Text("Ask Swappy").font(.display(26)).lineLimit(1).minimumScaleFactor(0.75)
                .shadow(color: Palette.pink, radius: 0, y: 3).rotationEffect(.degrees(-3))
            Spacer(minLength: 0)
            Button {
                editing = false
                reply = .about
            } label: {
                Label("On device", systemImage: "lock.fill").font(.display(14))
                    .lineLimit(1).minimumScaleFactor(0.8).fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .brutalCard(fill: Palette.mint, radius: 20, shadow: 2)
                    .frame(minHeight: 44).contentShape(Rectangle())
            }.disabled(submitting).accessibilityHint("How Swappy works").accessibilityIdentifier("swappy-about")
        }
    }

    private var hero: some View {
        HStack(spacing: 5) {
            VStack(alignment: .leading, spacing: 0) {
                Text("What can I").font(.display(31))
                Text("help with?").font(.display(34))
                    .background(alignment: .bottom) {
                        Rectangle().fill(Palette.pink).frame(height: 12).rotationEffect(.degrees(-3))
                    }
            }.lineLimit(1).minimumScaleFactor(0.65).frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            let attentive = editing || submitting
            Image(attentive ? "SwappyThink" : "SwappyHello").resizable().scaledToFit()
                .frame(maxWidth: 125, maxHeight: 92).accessibilityHidden(true)
                .rotationEffect(.degrees(attentive ? -6 : 0))
                .animation(reduced ? nil : .easeOut(duration: 0.2), value: attentive)
        }
    }

    private var composer: some View {
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let intent = SwappyQuestion.parse(text)
        let destination = PerpMode.destination(text)
        let coach = CoachRequest.parse(text, topic: topic)
        let example = topic?.example ?? goal.example
        let asks = destination != nil || intent != nil || coach != nil || !text.contains(where: \.isNumber)
        let label = destination == .paper ? "Open paper perps" : destination == .autopilot ? "Open Autopilot" :
            coach?.action == .agents ? "Open agent dashboard" : empty ? "Use this example" : asks ? "Ask Swappy" : "Prepare draft"
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                if let topic {
                    Button { self.topic = nil } label: {
                        Label(topic.label, systemImage: "xmark.circle.fill").font(.mono(12))
                            .lineLimit(1).minimumScaleFactor(0.68).frame(minHeight: 44)
                    }.accessibilityLabel("Forget \(topic.label)").accessibilityIdentifier("swappy-forget")
                } else if !editing {
                    Menu {
                        ForEach(Array(goal.examples.enumerated()), id: \.offset) { index, value in
                            Button(value) { text = value }.accessibilityIdentifier("swappy-pick-\(index)")
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text("Examples").font(.display(16))
                            Image(systemName: "chevron.down").font(.caption.bold())
                        }.frame(minHeight: 44)
                    }.accessibilityIdentifier("swappy-more")
                }
                Spacer()
                if editing {
                    Button("Done") { editing = false }.font(.display(15)).frame(minWidth: 44, minHeight: 44)
                }
                if !text.isEmpty {
                    Button { text = "" } label: {
                        Image(systemName: "xmark").font(.headline).frame(width: 44, height: 44)
                    }.accessibilityLabel("Clear request").accessibilityIdentifier("swappy-clear")
                }
                Button {
                    editing = false
                    voice = true
                } label: {
                    Image(systemName: "mic.fill").font(.title3).frame(width: 42, height: 42)
                        .brutalCard(fill: Palette.pink, radius: 21, shadow: 2).frame(width: 44, height: 44)
                }.accessibilityLabel("Voice input").accessibilityIdentifier("swappy-voice")
            }.frame(minHeight: 44)
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text(example).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true).allowsHitTesting(false).accessibilityHidden(true)
                }
                TextField("Swap or question", text: $text, prompt: Text(""), axis: .vertical)
                    .lineLimit(2...5).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($editing).accessibilityHint(example)
                    .accessibilityIdentifier("swappy-input")
            }
            .font(.manrope(19))
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)
            .contentShape(Rectangle()).onTapGesture { editing = true }
            Button {
                editing = false
                if empty { text = example }
                else if let destination { perps = destination }
                else if let intent { question = intent }
                else { submitting = true }
            } label: {
                HStack {
                    if submitting { ProgressView().tint(Palette.ink) }
                    Text(submitting ? "Reading your request..." : label)
                    if !submitting { Image(systemName: "arrow.right") }
                }.frame(maxWidth: .infinity, minHeight: 28)
            }.buttonStyle(BrutalButtonStyle(fill: Palette.cyan, fontSize: 19))
                .accessibilityIdentifier(empty ? "swappy-example" : asks ? "swappy-ask" : "swappy-prepare")
        }
        .disabled(submitting).padding(.horizontal, 17).padding(.top, 6).padding(.bottom, 19)
        .brutalCard(fill: Palette.surface, radius: 24, shadow: 5)
    }

    private var tools: some View {
        VStack(spacing: 14) {
            SwappyTabs(labels: Goal.allCases.map(\.rawValue), selected: Goal.allCases.firstIndex(of: goal), prefix: "swappy-goal") {
                editing = false
                goal = Goal.allCases[$0]
            }
            VStack(spacing: 0) {
                switch goal {
                case .practice:
                    tool("lab", "Copy a strategy", "Test a plan on past prices. No real trades.", "doc.on.doc.fill", Palette.yellow) {
                        reply = .strategies(saved: false)
                    }
                    Divider()
                    tool("agents", "Agent dashboard", "Check paper returns, wins and decisions since you copied.", "chart.bar.fill", Palette.cyan) {
                        reply = .agents
                    }
                    Divider()
                    tool("paper", "Paper trading", "Practise spot trades with $10,000 in virtual cash.", "banknote.fill", Palette.lime) {
                        reply = .lab(LabQuery(paper: true))
                    }
                    Divider()
                    tool("practice", "Practice a swap", "Learn about fees and networks step by step.", "graduationcap.fill", Palette.pink) {
                        reply = .practice(memory?.next ?? .costs, "Trade lab")
                    }
                    Divider()
                    tool("autopilot", "Swappy Autopilot", "Replay a strategy and watch it trade virtual funds.", "bolt.fill", Palette.cyan) {
                        perps = .autopilot
                    }
                    Divider()
                    tool("perps", "Paper perps", "Try longs and shorts on Hyperliquid prices.", "chart.line.uptrend.xyaxis", Palette.mint) {
                        perps = .paper
                    }
                    Divider()
                    tool("launch", "Launch replay", "Test your read on ten past Pump.fun launches.", "clock.arrow.circlepath", Palette.yellow) {
                        reply = .launch
                    }
                case .markets:
                    tool("radar", "Meme Radar", "Check Solana mints, liquidity and exit quotes.", "scope", Palette.mint) {
                        reply = .radar
                    }
                    Divider()
                    tool("brief", "Daily brief", "Catch up on today's moves and news.", "sun.max.fill", Palette.yellow) {
                        reply = .brief
                    }
                    Divider()
                    tool("pulse", "Market pulse", "Compare prices and dips across coins.", "chart.xyaxis.line", Palette.lime) {
                        reply = .pulse(PulseQuery(), "Market overview")
                    }
                    Divider()
                    tool("boards", "Swappy Boards", "Build your own market dashboard.", "square.grid.2x2.fill", Palette.cyan) {
                        reply = .boards(nil, "Local commands")
                    }
                    Divider()
                    tool("research", "Deep research", "Read a coin report with sources.", "doc.text.magnifyingglass", Palette.mint) {
                        reply = .research(ResearchQuery(asset: memory?.assets.first ?? PulseQuery.supported[0]))
                    }
                    Divider()
                    tool("alerts", "Price alerts", "Choose a coin and set a price target.", "bell.fill", Palette.pink) {
                        reply = .price(PulseQuery.supported[0], .above, "")
                    }
                case .swap:
                    tool("explain", "Explain my quote", "Understand the route, fees and estimate.", "arrow.left.arrow.right", Palette.yellow) {
                        question = .quote
                    }
                    Divider()
                    tool("portfolio", "My portfolio", "Check balances when you're ready.", "chart.pie.fill", Palette.cyan) {
                        question = .portfolio
                    }
                    Divider()
                    tool("gas", "Gas tracker", "Check network costs and set alerts.", "fuelpump.fill", Palette.pink) {
                        reply = .gas(nil, "")
                    }
                }
            }.padding(.horizontal, 15).brutalCard(fill: Palette.surface, radius: 22, shadow: 4)
        }.disabled(submitting)
    }

    private func tool(_ key: String, _ title: String, _ detail: String, _ icon: String, _ color: Color,
                      action: @escaping () -> Void) -> some View {
        Button {
            editing = false
            action()
        } label: {
            HStack(spacing: 13) {
                Image(systemName: icon).font(.headline).frame(width: 40, height: 40)
                    .brutalCard(fill: color, radius: 13, shadow: 2).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.display(18))
                    Text(detail).font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }.multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.subheadline.bold()).accessibilityHidden(true)
            }.padding(.vertical, 14).contentShape(Rectangle())
        }.accessibilityIdentifier("swappy-\(key)")
    }

    @ViewBuilder private var directory: some View {
        if let items = SwappyIntelligence.shared?.tools, !items.isEmpty {
            Text("I can help you research, practice and prepare swaps. I can't place orders, sign or move funds.")
                .padding(16).brutalCard(fill: Palette.mint, shadow: 3)
            Text("Agents only simulate trades. I can't predict prices or guarantee profits. Never enter a private key or recovery phrase.")
            Text("Using an example only fills the editor. Review it before asking.")
            ForEach([true, false], id: \.self) { editable in
                let group = items.filter { !$0.command.isEmpty == editable }
                Text("\(editable ? "Editable commands" : "Guides only") (\(group.count))")
                    .font(.display(20)).accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    ForEach(group, id: \.title) { hint in
                        Divider()
                        DisclosureGroup {
                            VStack(alignment: .leading, spacing: 12) {
                                Text(hint.detail).frame(maxWidth: .infinity, alignment: .leading)
                                if !hint.command.isEmpty {
                                    ActionButton(title: "Use \"\(hint.command)\"", symbol: "pencil") {
                                        text = hint.command
                                        reply = nil
                                    }
                                }
                            }.padding(.bottom, 16)
                        } label: {
                            Text(hint.title).font(.display(17)).frame(minHeight: 48)
                        }.accessibilityIdentifier("swappy-tool-\(hint.title)")
                    }
                }
            }
        } else {
            Text("The tool list is unavailable. Try an example in Ask Swappy.")
        }
        ActionButton(title: "Done", symbol: "checkmark") { reply = nil }
    }

    private func popup(_ response: Reply) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                HStack(spacing: 14) {
                    Image(response.avatar).resizable().scaledToFit().frame(width: 94).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(response.id).font(.display(26)).accessibilityAddTraits(.isHeader)
                        Text(response.caption).font(.subheadline.weight(.medium)).foregroundStyle(Palette.muted)
                    }
                }
                switch response {
                case .ready(let draft, _):
                    VStack(spacing: 0) {
                        HStack {
                            AssetLine(asset: draft.from, amount: draft.amount, label: "You send")
                            Image(systemName: "arrow.down").font(.headline.bold()).frame(width: 34, height: 34)
                                .brutalCard(fill: Palette.pink, radius: 17, shadow: 2)
                        }.padding(17)
                        Rectangle().fill(Palette.ink).frame(height: 1.5)
                        HStack(spacing: 12) {
                            AssetBadge(asset: draft.to, size: 44)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("You receive · \(draft.to.chainMeta.name)").font(.subheadline.bold()).foregroundStyle(Palette.muted)
                                Text(draft.to.ticker).font(.display(21))
                            }
                            Spacer()
                        }.padding(17).background(Palette.mint)
                    }.brutalCard(fill: Palette.surface, radius: 22, shadow: 4)
                    Text("Check both networks and the amount. A quote won't create an order or move funds.")
                        .foregroundStyle(Palette.muted)
                    ActionButton(title: "Get live quote") { accepted = draft; reply = nil }
                        .accessibilityIdentifier("swappy-apply")
                    HStack {
                        Button("Edit request") { reply = nil }
                            .frame(maxWidth: .infinity, minHeight: 44).accessibilityIdentifier("swappy-edit")
                        Button("Change amount") { text = ""; reply = nil }
                            .frame(maxWidth: .infinity, minHeight: 44).accessibilityIdentifier("swappy-resize")
                    }.font(.display(16))
                case .suggestion(let hint):
                    Text(hint.title).font(.display(22)).accessibilityAddTraits(.isHeader)
                    Text(hint.detail)
                    if !hint.command.isEmpty {
                        ActionButton(title: "Use \"\(hint.command)\"", symbol: "pencil") {
                            text = hint.command
                            reply = nil
                        }.accessibilityIdentifier("swappy-use-hint")
                    }
                    Button("Edit request") { reply = nil }
                        .font(.display(17)).frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityIdentifier("swappy-edit")
                case .help(let message):
                    Text(message).padding(16).frame(maxWidth: .infinity, alignment: .leading)
                        .brutalCard(fill: Palette.surface, shadow: 3)
                    ActionButton(title: "Edit request", symbol: "pencil") { reply = nil }
                        .accessibilityIdentifier("swappy-edit")
                    if CoachRequest.parse(text, topic: topic) == nil && text.contains(where: \.isNumber) {
                        Button("Use a swap example") { text = SwappyRequest.example; reply = nil }
                            .font(.display(17)).frame(maxWidth: .infinity, minHeight: 44)
                    } else {
                        Button("Browse Swappy tools") { reply = .tools }
                            .font(.display(17)).frame(maxWidth: .infinity, minHeight: 44)
                    }
                case .limits:
                    Text("I can't predict prices, promise profits, pick trades or trade for you.")
                        .padding(16).brutalCard(fill: Palette.mint, shadow: 3)
                    Text("You can lose money trading. Keep money for rent and bills out of trades.")
                    Text("Practice uses virtual funds. Its results don't predict future returns.")
                    ActionButton(title: "Edit request", symbol: "pencil") { reply = nil }
                        .accessibilityIdentifier("swappy-edit")
                case .tools:
                    directory
                case .about:
                    Button("Browse Swappy tools") { reply = .tools }
                        .font(.display(17)).frame(maxWidth: .infinity, minHeight: 44)
                    Text("Try \"Build a weekly board for BTC and SOL with sentiment and news\" or \"What's trending?\". Edit and save a board to keep its layout on this device.")
                    Text("Try “How much SOL do I own?”, “Show my stablecoins”, “Largest network” or “Explain fees”. Answers use app data, not model guesses.")
                    Text("Ask about a market, then “Compare it with BTC” or “Alert me below $50”. Tap the topic to forget it. Closing Swappy clears context.")
                    Text("Try “What if SOL drops 10%?” in Practice. It uses sample prices. On supported devices, AI helps select chart metrics and lessons. Swapper calculates every figure.")
                    Text("Choose Practice to preview and copy a strategy. Paste a shared SWAPPY1 code here to see the rules before you save. Simulations never trade for you.")
                    Text("For a swap, include an amount, token symbols and their networks. Voice input is optional and stays on device.")
                    Text("Tap “Get live quote” to send only the pair and amount to Rift. I can't access keys, sign or send payments.")
                        .padding(16).brutalCard(fill: Palette.mint, shadow: 3)
                    ActionButton(title: "Got it", symbol: "checkmark") { reply = nil }
                default: EmptyView()
                }
            }.padding(.horizontal, 22).padding(.top, 28).padding(.bottom, 15)
        }
        .font(.body.weight(.medium)).foregroundStyle(Palette.ink).tint(Palette.ink)
        .presentationBackground(Palette.cream).presentationDragIndicator(.visible)
        .presentationDetents([.height(response.height), .large])
    }
}
