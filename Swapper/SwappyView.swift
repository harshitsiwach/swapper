import SwiftUI

struct SwappyView: View {
    private enum Reply: Identifiable {
        case memory, brief
        case about, help(String), ready(SwapDraft, String)
        case pulse(PulseQuery, String), practice(TradeLesson, String, PracticeTrade = PracticeTrade())
        case lab(LabQuery)
        case research(ResearchQuery)
        case boards(MarketBoard?, String)
        case price(Asset, PriceAlert.Direction, String), gas(FeeNetwork, String)

        var id: String {
            switch self {
            case .memory: "Swappy Memory"
            case .brief: "Daily brief"
            case .about: "How I work"
            case .help: "One more detail"
            case .ready: "Draft ready!"
            case .pulse: "Market pulse"
            case .practice: "Trade lab"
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
            case .ready(_, let engine): engine + " · On device"
            default: Swappy.status
            }
        }

        var height: CGFloat {
            switch self {
            case .help: 345
            case .ready: 575
            default: 550
            }
        }
    }

    private static let examples = [
        "Swap 0.1 ETH on Ethereum to USDC on Base",
        "Swap 1 SOL on Solana to BTC on Bitcoin",
        "Swap 0.002 BTC on Bitcoin to ETH on Arbitrum",
        "Swap 25 USDC on Base to ETH on Ethereum",
        "Swap 0.5 SOL on Solana to USDC on Arbitrum",
        "Swap 0.01 ETH on Base to BTC on Bitcoin"
    ]

    private static let questions = [
        ("chart.xyaxis.line", "Compare BTC and SOL this week"),
        ("bell.fill", "Alert me when ETH falls below $2,000"),
        ("fuelpump.fill", "Base gas below 1 gwei")
    ]

    @ObservedObject var viewModel: SwapViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var text = ""
    @State private var submitting = false
    @State private var reply: Reply?
    @State private var question: SwappyQuestion?
    @State private var voice = false
    @State private var accepted: SwapDraft?
    @State private var topic: SwappyTopic?
    @State private var memory = SwappyMemory.read()
    @State private var first = 0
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
                    Button {
                        editing = false
                        reply = .brief
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "sun.max.fill").font(.title2)
                            Text("Daily brief").font(.display(18))
                            Spacer(minLength: 4)
                            Text(Date.now, format: .dateTime.month(.abbreviated).day()).font(.mono(14))
                            Image(systemName: "arrow.up.right").font(.headline)
                        }.padding(.horizontal, 14).frame(minHeight: 50).brutalCard(fill: Palette.yellow, radius: 16, shadow: 3)
                    }.disabled(submitting).accessibilityIdentifier("swappy-brief")
                    Button {
                        editing = false
                        reply = .boards(nil, "Local commands")
                    } label: {
                        HStack(spacing: 12) {
                            HStack(spacing: -9) {
                                ForEach(PulseQuery.supported.prefix(3)) { asset in TokenBadge(asset: asset, size: 28) }
                            }.accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Swappy Boards").font(.display(18))
                                Text("Prices, trends & news").font(.footnote.weight(.medium))
                            }.foregroundStyle(Palette.cream)
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.right").font(.headline.bold()).frame(width: 32, height: 32)
                                .background(Palette.yellow, in: Circle())
                        }.padding(.horizontal, 14).padding(.vertical, 10).brutalCard(fill: Palette.ink, radius: 18, shadow: 3)
                    }.accessibilityIdentifier("swappy-boards").disabled(submitting)
                    HStack(spacing: 12) {
                        Button {
                            editing = false
                            reply = .pulse(PulseQuery(), "Market overview")
                        } label: {
                            Label("Market pulse", systemImage: "chart.xyaxis.line").frame(maxWidth: .infinity, minHeight: 48)
                                .brutalCard(fill: Palette.lime, radius: 16, shadow: 3)
                        }.accessibilityIdentifier("swappy-pulse")
                        Button {
                            editing = false
                            reply = .practice(memory?.next ?? .costs, "Trade lab")
                        } label: {
                            Label("Practice", systemImage: "graduationcap.fill").frame(maxWidth: .infinity, minHeight: 48)
                                .brutalCard(fill: Palette.pink, radius: 16, shadow: 3)
                        }.accessibilityIdentifier("swappy-practice")
                    }.font(.display(16)).disabled(submitting)
                    HStack(spacing: 12) {
                        shortcut("My portfolio", .portfolio, Palette.yellow)
                        shortcut("Explain quote", .quote, Palette.mint)
                    }.disabled(submitting)
                    Button {
                        editing = false
                        reply = .lab(LabQuery())
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: "chart.line.uptrend.xyaxis").font(.headline)
                            Text("Strategy Lab").font(.display(18))
                            Spacer(minLength: 4)
                            Text("SIM ONLY").font(.mono(11)).padding(6).brutalCard(fill: Palette.lime, radius: 9, shadow: 1)
                            Image(systemName: "arrow.up.right").font(.headline)
                        }.padding(.horizontal, 14).frame(minHeight: 52).brutalCard(fill: .white, radius: 16, shadow: 3)
                    }.disabled(submitting).accessibilityIdentifier("swappy-lab")
                    Button {
                        editing = false
                        let asset = memory?.assets.first ?? PulseQuery.supported[0]
                        reply = .research(ResearchQuery(asset: asset))
                    } label: {
                        HStack(spacing: 9) {
                            Label("Deep research", systemImage: "doc.text.magnifyingglass").font(.display(18))
                            Spacer()
                            Text("SOURCES").font(.mono(11)).padding(6).brutalCard(fill: Palette.cyan, radius: 9, shadow: 1)
                            Image(systemName: "arrow.up.right").font(.headline)
                        }.padding(.horizontal, 14).frame(minHeight: 52).brutalCard(fill: .white, radius: 16, shadow: 3)
                    }.disabled(submitting).accessibilityIdentifier("swappy-research")
                    Button {
                        editing = false
                        reply = .memory
                    } label: {
                        HStack {
                            Label("Swappy Memory", systemImage: "lock.fill").font(.display(16))
                            Spacer()
                            Text(memory.map { "\($0.learned.count)/3 checks" } ?? "Off").font(.mono(13))
                            Image(systemName: "chevron.right").font(.caption.bold())
                        }.padding(.horizontal, 14).frame(minHeight: 50).brutalCard(fill: Palette.mint, radius: 16, shadow: 2)
                    }.disabled(submitting).accessibilityIdentifier("swappy-memory")
                    picks(proxy)
                    Label("Your words stay here. Charts use Coinbase. Only a quote request sends the pair and amount to Rift.",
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
        .sheet(item: $reply, onDismiss: {
            memory = SwappyMemory.read()
            if let accepted { viewModel.useDraft(accepted); dismiss() }
        }) { response in
            switch response {
            case .memory: SwappyMemoryView(original: memory)
            case .brief: SwappyBriefView(memory: memory ?? SwappyMemory(), followUp: askAbout)
            case .boards(let board, let engine):
                SwappyBoardView(initial: board, engine: engine, followUp: askAbout)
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
                    case .brief: reply = .brief
                    case .boards(let board): reply = .boards(board, response.engine)
                    case .pulse(let query): reply = .pulse(query, response.engine)
                    case .practice(let lesson, let trade): reply = .practice(lesson, response.engine, trade)
                    case .lab(let query): reply = .lab(query)
                    case .research(let query): reply = .research(query)
                    case .price(let asset, let direction, let target): reply = .price(asset, direction, target)
                    case .gas(let network, let target): reply = .gas(network, target)
                    case .resize(let draft): showDraft(draft, engine: response.engine)
                    case .help(let message): reply = .help(message)
                    }
                } else {
                    topic = nil
                    let response = try await Swappy.prepare(text)
                    guard !Task.isCancelled else { return }
                    showDraft(response.draft, engine: response.engine)
                }
            } catch {
                guard !Task.isCancelled else { return }
                reply = .help(error.localizedDescription)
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

    private var header: some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                Image(systemName: "arrow.left").font(.headline.bold()).frame(width: 44, height: 44)
                    .brutalCard(fill: Palette.cream, radius: 22, shadow: 3)
            }.accessibilityLabel("Back to swap")
            Text("Swappy").font(.display(29)).lineLimit(1).minimumScaleFactor(0.75)
                .shadow(color: Palette.pink, radius: 0, y: 3).rotationEffect(.degrees(-3))
            Spacer(minLength: 0)
            Button {
                editing = false
                reply = .price(PulseQuery.supported[0], .above, "")
            } label: {
                Image(systemName: "bell.fill").font(.headline).frame(width: 44, height: 44)
                    .brutalCard(fill: Palette.cream, radius: 22, shadow: 2)
            }.accessibilityLabel("Price alerts").accessibilityIdentifier("swappy-alerts").disabled(submitting)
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
                .frame(maxWidth: 140, maxHeight: 110).accessibilityHidden(true)
                .rotationEffect(.degrees(attentive ? -6 : 0))
                .animation(reduced ? nil : .easeOut(duration: 0.2), value: attentive)
        }
    }

    private var composer: some View {
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let intent = SwappyQuestion.parse(text)
        let example = topic?.example ?? SwappyRequest.example
        let asks = intent != nil || CoachRequest.parse(text, topic: topic) != nil
        let label = empty ? "Use this example" : asks ? "Ask Swappy" : "Prepare draft"
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                if let topic {
                    Button { self.topic = nil } label: {
                        Label(topic.label, systemImage: "xmark.circle.fill").font(.mono(12))
                            .lineLimit(1).minimumScaleFactor(0.68).frame(minHeight: 44)
                    }.accessibilityLabel("Forget \(topic.label)").accessibilityIdentifier("swappy-forget")
                } else {
                    Label("YOUR REQUEST", systemImage: "pencil").font(.mono(13)).tracking(1)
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
            .font(.system(size: 19, weight: .medium, design: .rounded))
            .frame(maxWidth: .infinity, minHeight: 66, alignment: .topLeading)
            .contentShape(Rectangle()).onTapGesture { editing = true }
            Button {
                editing = false
                if empty { text = example }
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
        .brutalCard(fill: .white, radius: 24, shadow: 5)
    }

    private func shortcut(_ title: String, _ intent: SwappyQuestion, _ fill: Color) -> some View {
        Button {
            editing = false
            question = intent
        } label: {
            Text(title).font(.display(16)).frame(maxWidth: .infinity, minHeight: 46)
                .brutalCard(fill: fill, radius: 16, shadow: 3)
        }.accessibilityIdentifier(intent == .quote ? "swappy-explain" : "swappy-portfolio")
    }

    private func picks(_ proxy: ScrollViewProxy) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text("Quick picks").font(.display(22))
                Spacer()
                Button { first = (first + 3) % (Self.examples.count + Self.questions.count) } label: {
                    Label("More", systemImage: "arrow.clockwise").font(.display(15)).frame(minHeight: 44)
                }.accessibilityIdentifier("swappy-more")
            }
            VStack(spacing: 0) {
                ForEach(0..<3, id: \.self) { index in
                    let example = first == 0 ? Self.questions[index].1 : Self.examples[(first + index) % Self.examples.count]
                    if index > 0 { Divider().padding(.horizontal, 16) }
                    Button {
                        editing = false
                        text = example
                        withAnimation(reduced ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo("top", anchor: .top) }
                    } label: {
                        HStack(spacing: 12) {
                            if first == 0 {
                                Image(systemName: Self.questions[index].0).font(.headline).frame(width: 28)
                                Text(example).font(.display(16)).multilineTextAlignment(.leading)
                            } else if let draft = try? SwappyRequest(example).fallback() {
                                HStack(spacing: -8) {
                                    TokenBadge(asset: draft.from, size: 31)
                                    TokenBadge(asset: draft.to, size: 31)
                                }.accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(draft.amount) \(draft.from.ticker) → \(draft.to.ticker)").font(.display(17))
                                    Text("\(draft.from.chainMeta.name) to \(draft.to.chainMeta.name)")
                                        .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
                                }
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.right").font(.subheadline.bold()).frame(width: 30, height: 30)
                                .brutalCard(fill: [Palette.yellow, Palette.pink, Palette.cyan][index], radius: 15, shadow: 2)
                        }.padding(.horizontal, 15).padding(.vertical, 12).contentShape(Rectangle())
                    }.accessibilityLabel(example).accessibilityIdentifier("swappy-pick-\(index)")
                }
            }.brutalCard(fill: .white, radius: 21, shadow: 4)
        }.disabled(submitting)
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
                    }.brutalCard(fill: .white, radius: 22, shadow: 4)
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
                case .help(let message):
                    Text(message).padding(16).frame(maxWidth: .infinity, alignment: .leading)
                        .brutalCard(fill: .white, shadow: 3)
                    ActionButton(title: "Edit request", symbol: "pencil") { reply = nil }
                        .accessibilityIdentifier("swappy-edit")
                    if CoachRequest.parse(text, topic: topic) == nil {
                        Button("Use a swap example") { text = SwappyRequest.example; reply = nil }
                            .font(.display(17)).frame(maxWidth: .infinity, minHeight: 44)
                    }
                case .about:
                    Text("Try \"Build a weekly board for BTC and SOL with sentiment and news\" or \"What's trending?\". Edit and save a board to keep its layout on this device.")
                    Text("Try “How much SOL do I own?”, “Show my stablecoins”, “Largest network” or “Explain fees”. Answers use app data, not model guesses.")
                    Text("Ask about a market, then “Compare it with BTC” or “Alert me below $50”. Tap the topic to forget it. Closing Swappy clears context.")
                    Text("Try “What if SOL drops 10%?” in Practice. It uses sample prices. On supported devices, AI helps select chart metrics and lessons. Swapper calculates every figure.")
                    Text("Try \"Research SOL this month\" for a report with sources. \"Backtest SMA on BTC\" opens Strategy Lab. Simulations stay separate from your wallet.")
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
