import SwiftUI

struct SwappyView: View {
    private enum Reply: Identifiable {
        case about, help(String), ready(SwapDraft, String)

        var id: String {
            switch self {
            case .about: "How I work"
            case .help: "One more detail"
            case .ready: "Draft ready!"
            }
        }

        var avatar: String {
            switch self {
            case .about: "SwappyHello"
            case .help: "SwappyHelp"
            case .ready: "SwappyReady"
            }
        }

        var caption: String {
            switch self {
            case .about: Swappy.status
            case .help: "No quote requested"
            case .ready(_, let engine): engine + " · On device"
            }
        }

        var height: CGFloat {
            switch self {
            case .about: 485
            case .help: 345
            case .ready: 535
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
    @State private var first = 0
    @FocusState private var editing: Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header.id("top")
                    hero
                    composer
                    HStack(spacing: 12) {
                        shortcut("My portfolio", .portfolio, Palette.yellow)
                        shortcut("Explain quote", .quote, Palette.mint)
                    }.disabled(submitting)
                    picks(proxy)
                    Label("Your words stay on this device. Only the pair and amount go to Rift when you ask for a quote.",
                          systemImage: "lock.fill")
                        .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted).padding(.top, 4)
                }.padding(.horizontal, 21).padding(.top, 10).padding(.bottom, 26)
                    .frame(maxWidth: 580).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(PaperBackground().ignoresSafeArea())
        }
        .foregroundStyle(Palette.ink).tint(Palette.ink).buttonStyle(.plain)
        .sheet(item: $reply, onDismiss: {
            if let accepted { viewModel.useDraft(accepted); dismiss() }
        }) { response in
            popup(response)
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
                let response = try await Swappy.prepare(text)
                guard !Task.isCancelled else { return }
                reply = .ready(response.draft, response.engine)
            } catch {
                guard !Task.isCancelled else { return }
                reply = .help(error.localizedDescription)
            }
            submitting = false
        }
    }

    private var header: some View {
        HStack(spacing: 13) {
            Button { dismiss() } label: {
                Image(systemName: "arrow.left").font(.headline.bold()).frame(width: 44, height: 44)
                    .brutalCard(fill: Palette.cream, radius: 22, shadow: 3)
            }.accessibilityLabel("Back to swap")
            Text("Swappy").font(.display(29)).lineLimit(1).minimumScaleFactor(0.75)
                .shadow(color: Palette.pink, radius: 0, y: 3).rotationEffect(.degrees(-3))
            Spacer(minLength: 0)
            Button {
                editing = false
                reply = .about
            } label: {
                Label("On device", systemImage: "lock.fill").font(.display(14))
                    .padding(.horizontal, 12).padding(.vertical, 8)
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
                .frame(maxWidth: 155, maxHeight: 130).accessibilityHidden(true)
                .rotationEffect(.degrees(attentive ? -6 : 0))
                .animation(reduced ? nil : .easeOut(duration: 0.2), value: attentive)
        }
    }

    private var composer: some View {
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let intent = SwappyQuestion.parse(text)
        let label = empty ? "Use this example" : intent == nil ? "Prepare draft" : "Ask Swappy"
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label("YOUR REQUEST", systemImage: "pencil").font(.mono(13)).tracking(1)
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
                    Text(SwappyRequest.example).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true).allowsHitTesting(false).accessibilityHidden(true)
                }
                TextField("Swap or question", text: $text, prompt: Text(""), axis: .vertical)
                    .lineLimit(2...5).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($editing).accessibilityHint(SwappyRequest.example)
                    .accessibilityIdentifier("swappy-input")
            }
            .font(.system(size: 19, weight: .medium, design: .rounded))
            .frame(maxWidth: .infinity, minHeight: 66, alignment: .topLeading)
            .contentShape(Rectangle()).onTapGesture { editing = true }
            Button {
                editing = false
                if empty { text = SwappyRequest.example }
                else if let intent { question = intent }
                else { submitting = true }
            } label: {
                HStack {
                    if submitting { ProgressView().tint(Palette.ink) }
                    Text(submitting ? "Reading your swap..." : label)
                    if !submitting { Image(systemName: "arrow.right") }
                }.frame(maxWidth: .infinity, minHeight: 28)
            }.buttonStyle(BrutalButtonStyle(fill: Palette.cyan, fontSize: 19))
                .accessibilityIdentifier(empty ? "swappy-example" : intent == nil ? "swappy-prepare" : "swappy-ask")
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
                Button { first = (first + 3) % Self.examples.count } label: {
                    Label("More", systemImage: "arrow.clockwise").font(.display(15)).frame(minHeight: 44)
                }.accessibilityIdentifier("swappy-more")
            }
            VStack(spacing: 0) {
                ForEach(0..<3, id: \.self) { index in
                    let example = Self.examples[first + index]
                    if let draft = try? SwappyRequest(example).fallback() {
                        if index > 0 { Divider().padding(.horizontal, 16) }
                        Button {
                            editing = false
                            text = example
                            withAnimation(reduced ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo("top", anchor: .top) }
                        } label: {
                            HStack(spacing: 12) {
                                HStack(spacing: -8) {
                                    TokenBadge(asset: draft.from, size: 31)
                                    TokenBadge(asset: draft.to, size: 31)
                                }.accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(draft.amount) \(draft.from.ticker) → \(draft.to.ticker)").font(.display(17))
                                    Text("\(draft.from.chainMeta.name) to \(draft.to.chainMeta.name)")
                                        .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "arrow.up.right").font(.subheadline.bold()).frame(width: 30, height: 30)
                                    .brutalCard(fill: [Palette.yellow, Palette.pink, Palette.cyan][index], radius: 15, shadow: 2)
                            }.padding(.horizontal, 15).padding(.vertical, 12).contentShape(Rectangle())
                        }.accessibilityLabel(example).accessibilityIdentifier("swappy-pick-\(index)")
                    }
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
                    Button("Edit request") { reply = nil }.font(.display(17))
                        .frame(maxWidth: .infinity, minHeight: 44).accessibilityIdentifier("swappy-edit")
                case .help(let message):
                    Text(message).padding(16).frame(maxWidth: .infinity, alignment: .leading)
                        .brutalCard(fill: .white, shadow: 3)
                    ActionButton(title: "Edit request", symbol: "pencil") { reply = nil }
                        .accessibilityIdentifier("swappy-edit")
                    Button("Use an example instead") { text = SwappyRequest.example; reply = nil }
                        .font(.display(17)).frame(maxWidth: .infinity, minHeight: 44)
                case .about:
                    Text("Try “How much SOL do I own?”, “Show my stablecoins”, “Largest network” or “Explain fees”. Answers use app data, not model guesses.")
                    Text("For a swap, include an amount, token symbols and their networks. Voice input is optional and stays on device.")
                    Text("Tap “Get live quote” to send only the pair and amount to Rift. I can't access keys, sign or send payments.")
                        .padding(16).brutalCard(fill: Palette.mint, shadow: 3)
                    ActionButton(title: "Got it", symbol: "checkmark") { reply = nil }
                }
            }.padding(.horizontal, 22).padding(.top, 28).padding(.bottom, 15)
        }
        .font(.body.weight(.medium)).foregroundStyle(Palette.ink).tint(Palette.ink)
        .presentationBackground(Palette.cream).presentationDragIndicator(.visible)
        .presentationDetents([.height(response.height), .large])
    }
}
