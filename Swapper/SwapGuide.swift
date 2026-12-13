import SwiftUI

// Practice never touches a live quote, order or wallet, even when replayed mid-swap.
struct SwapGuide: View {
    var isReplay = false
    let finish: () -> Void

    private enum Page: Int { case welcome, quote, network, deposit }
    private static let samples = [
        (eth: "0.01", usdc: "15"), (eth: "0.05", usdc: "75"), (eth: "0.1", usdc: "150")
    ]
    @State private var page = Page.welcome
    @State private var sample = 1
    @State private var network: String?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.verticalSizeClass) private var heightClass
    @AccessibilityFocusState private var readingTitle: Bool

    var body: some View {
        VStack(spacing: 0) {
            if page != .welcome { navigation }
            GeometryReader { space in
                ScrollView {
                    VStack(spacing: 24) {
                        switch page {
                        case .welcome: welcome
                        case .quote: quote
                        case .network: networkCheck
                        case .deposit: deposit
                        }
                    }
                    .padding(.horizontal, 24).padding(.vertical, 20)
                    .frame(maxWidth: .infinity, minHeight: space.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .id(page)
                .transition(.opacity)
            }
            footer
        }
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        .background(PaperBackground(softEdge: page != .welcome || textSize > .large || heightClass == .compact)
            .ignoresSafeArea())
        .foregroundStyle(Palette.ink)
        .tint(Palette.ink)
        .onChange(of: page) { readingTitle = true }
        .accessibilityAction(.escape) { finish() }
    }

    private var welcome: some View {
        Group {
            WelcomeOrbit().frame(maxWidth: textSize.isAccessibilitySize || heightClass == .compact ? 220 : 390)
            VStack(spacing: 0) {
                Text("Welcome to")
                    .font(.system(.largeTitle, design: .rounded, weight: .black))
                Text("Swapper!")
                    .font(.display(68).italic()).tracking(-3)
                    .lineLimit(1).minimumScaleFactor(0.65)
                    .padding(.horizontal, 8)
                    .shadow(color: Palette.pink, radius: 0, x: 3, y: 4)
                    .rotationEffect(.degrees(-4))
            }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            .accessibilityFocused($readingTitle)
            Text("Practice swapping tokens across networks. No wallet or funds needed.")
                .font(.system(.body, design: .rounded, weight: .semibold))
                .lineSpacing(3).multilineTextAlignment(.center).frame(maxWidth: 320)
        }
    }

    private var navigation: some View {
        HStack {
            Button {
                switch page {
                case .welcome, .quote: go(to: .welcome)
                case .network: go(to: .quote)
                case .deposit: go(to: .network)
                }
            } label: {
                Image(systemName: "arrow.left").font(.headline.bold()).frame(width: 44, height: 44)
                    .brutalCard(fill: .white, radius: 22, shadow: 2)
            }
            .accessibilityLabel("Back")
            Spacer()
            VStack(spacing: 6) {
                Text("PRACTICE \(page.rawValue)/3").font(.mono(12)).tracking(0.6)
                HStack(spacing: 4) {
                    ForEach(1...3, id: \.self) { index in
                        Capsule().fill(index <= page.rawValue ? Palette.pink : .white)
                            .frame(width: 36, height: 9)
                            .overlay(Capsule().strokeBorder(Palette.ink, lineWidth: 1.5))
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Practice step \(page.rawValue) of 3")
            Spacer()
            Button(isReplay ? "Close" : "Skip", action: finish)
                .font(.display(16)).frame(minWidth: 44, minHeight: 44)
                .keyboardShortcut(.cancelAction)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 24).padding(.vertical, 12)
    }

    private func heading(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(.largeTitle, design: .rounded, weight: .black))
                .accessibilityAddTraits(.isHeader).accessibilityFocused($readingTitle)
            Text(detail).font(.system(.body, design: .rounded, weight: .semibold)).lineSpacing(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var quote: some View {
        Group {
            heading("Try a quote", "Pick an amount of ETH to send on Ethereum. Watch the USDC estimate change on Base.")
            VStack(spacing: 0) {
                VStack(spacing: 12) {
                    exampleRow("You send", amount: Self.samples[sample].eth, assetID: "ethereum.eth")
                    HStack(spacing: 12) {
                        ForEach(Self.samples.indices, id: \.self) { i in
                            let value = Self.samples[i]
                            Button {
                                sample = i
                                AccessibilityNotification.Announcement("Estimated receipt: \(value.usdc) USDC on Base").post()
                            } label: {
                                HStack(spacing: 4) {
                                    if sample == i {
                                        Image(systemName: "checkmark").font(.system(size: 12, weight: .black))
                                    }
                                    Text(value.eth).font(.mono(16))
                                }
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(sample == i ? Palette.yellow : Palette.card, in: Capsule())
                                    .overlay(Capsule().strokeBorder(Palette.ink, lineWidth: 2))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(value.eth) ETH")
                            .accessibilityAddTraits(sample == i ? .isSelected : [])
                            .accessibilityIdentifier("practice-\(value.eth)")
                        }
                    }
                }
                .padding(20).padding(.bottom, 12)
                Rectangle().frame(height: 2)
                    .overlay {
                        Image(systemName: "arrow.down").font(.headline.bold())
                            .frame(width: 36, height: 36)
                            .brutalCard(fill: Palette.pink, radius: 12, shadow: 2)
                    }.zIndex(1).accessibilityHidden(true)
                exampleRow("Estimated receipt", amount: Self.samples[sample].usdc, assetID: "base.usdc")
                    .padding(20).padding(.top, 12).background(Palette.mint)
            }
            .brutalCard(fill: .white, radius: 24, shadow: 5)
            tip("clock", "This is a sample rate. Live quotes expire. Tap Review swap to check the latest estimate. The final amount can still change.")
        }
    }

    private func exampleRow(_ label: String, amount: String, assetID: String) -> some View {
        let asset = AssetRegistry.asset(id: assetID)
        return HStack(spacing: 14) {
            TokenBadge(asset: asset, size: 46).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(label) on \(asset?.chainMeta.name ?? "")")
                    .font(.subheadline.bold()).foregroundStyle(Palette.muted)
                Text("\(amount) \(asset?.ticker ?? "")")
                    .font(.system(.title, design: .rounded, weight: .black))
            }
            Spacer(minLength: 0)
        }.accessibilityElement(children: .combine)
    }

    private var networkCheck: some View {
        Group {
            heading("Check the network", "You want \(Self.samples[sample].usdc) USDC on Base. Which network should your receiving wallet support?")
            VStack(spacing: 16) {
                ForEach(["ethereum", "base"], id: \.self) { id in
                    let selected = network == id
                    Button {
                        network = id
                        AccessibilityNotification.Announcement(feedback).post()
                    } label: {
                        HStack(spacing: 16) {
                            NetworkBadge(chainId: id, size: 40).accessibilityHidden(true)
                            Text(AssetRegistry.chain(id: id).name)
                                .font(.system(.title3, design: .rounded, weight: .black))
                            Spacer()
                            Image(systemName: selected ? (id == "base" ? "checkmark.circle.fill" : "xmark.circle.fill") : "circle")
                                .font(.title2.bold()).accessibilityHidden(true)
                        }
                        .padding(16)
                        .brutalCard(fill: selected ? (id == "base" ? Palette.mint : Palette.yellow) : .white, shadow: 4)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("practice-\(id)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            tip(network == "base" ? "checkmark.circle.fill" : "lightbulb.fill", feedback)
                .frame(minHeight: 92, alignment: .top)
        }
    }

    private var feedback: String {
        switch network {
        case "base": return "Correct! Use a Base address to receive USDC. An optional refund address goes on Ethereum, where you sent the ETH."
        case "ethereum": return "Ethereum is the sending network. Try the network where you want the USDC to arrive."
        default: return "Pick a network to continue. A token can exist on more than one network, so check both names."
        }
    }

    private var deposit: some View {
        Group {
            heading("Send only once", "Creating an order doesn't move money. You decide when to send the deposit.")
            VStack(alignment: .leading, spacing: 20) {
                instruction("wallet.pass.fill", Palette.cyan, "Connect your wallet",
                            "Tap Connect and choose your wallet. Never share your recovery phrase.")
                instruction("doc.text.fill", Palette.yellow, "Review the order",
                            "Check the recipient. Tap Create order for a one-time deposit address.")
                instruction("checkmark.shield.fill", Palette.pink, "Approve in your wallet",
                            "Check the token, network, amount and address. Keep enough for fees. Deposits are final.")
                instruction("clock.arrow.circlepath", Palette.lime, "Track it in Activity",
                            "If it's pending, check your wallet and order status. Don't pay twice.")
            }
            .padding(20).brutalCard(fill: .white, radius: 24, shadow: 5)
        }
    }

    private func instruction(_ icon: String, _ fill: Color, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.headline).frame(width: 38, height: 38)
                .brutalCard(fill: fill, radius: 12, shadow: 2).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(.headline, design: .rounded, weight: .heavy))
                Text(detail).font(.subheadline).foregroundStyle(Palette.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func tip(_ icon: String, _ text: String) -> some View {
        Label(text, systemImage: icon).font(.body.weight(.medium)).lineSpacing(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore).accessibilityLabel(text)
    }

    private var footer: some View {
        VStack(spacing: 12) {
            switch page {
            case .welcome:
                ActionButton(title: "Try a practice swap") { go(to: .quote) }.accessibilityIdentifier("start-guide")
                Button(isReplay ? "Close tutorial" : "Skip to live quotes", action: finish)
                    .font(.system(.body, design: .rounded, weight: .bold))
                    .frame(minHeight: 44)
                    .keyboardShortcut(.cancelAction)
            case .quote:
                ActionButton(title: "Check the network") { go(to: .network) }.accessibilityIdentifier("guide-next")
            case .network:
                ActionButton(title: "Continue") { go(to: .deposit) }.disabled(network != "base")
            case .deposit:
                ActionButton(title: isReplay ? "Done" : "Explore live quotes", symbol: isReplay ? "checkmark" : "arrow.right",
                             action: finish)
                    .accessibilityIdentifier("finish-guide")
            }
        }
        .padding(.horizontal, 24).padding(.top, 12).padding(.bottom, 16)
    }

    private func go(to destination: Page) {
        withAnimation(reduced ? nil : .easeInOut(duration: 0.2)) { page = destination }
    }
}

private struct WelcomeOrbit: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var arrived = false

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            ZStack {
                Ellipse()
                    .stroke(Palette.ink, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [5, 9]))
                    .frame(width: w * 0.95, height: h * 0.74)
                    .rotationEffect(.degrees(-17))
                CoinArt()
                    .frame(width: w * 0.68, height: w * 0.45)
                    .offset(x: arrived ? -w * 0.04 : -w * 0.32)
                token("ethereum.eth", size: w * 0.19).position(x: w * 0.14, y: h * 0.26)
                token("solana.sol", size: w * 0.15).position(x: w * 0.72, y: h * 0.11)
                token("base.usdc", size: w * 0.2).position(x: w * 0.9, y: h * 0.57)
                token("bitcoin.btc", size: w * 0.16).position(x: w * 0.3, y: h * 0.9)
            }
            .frame(width: w, height: h)
        }
        .aspectRatio(1.22, contentMode: .fit)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(reduced ? nil : .spring(response: 0.5, dampingFraction: 0.7)) { arrived = true }
        }
    }

    private func token(_ id: String, size: CGFloat) -> some View {
        TokenBadge(asset: AssetRegistry.asset(id: id), size: size)
            .overlay(Circle().stroke(Palette.ink, lineWidth: 3))
            .compositingGroup().shadow(color: Palette.ink, radius: 0, x: 3, y: 4)
    }
}
