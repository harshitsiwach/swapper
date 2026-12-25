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
        Group {
            if page == .welcome { welcome } else { lesson }
        }
        .foregroundStyle(Palette.ink)
        .tint(Palette.ink)
        .onChange(of: page) { readingTitle = true }
        .accessibilityAction(.escape) { finish() }
    }

    private var lesson: some View {
        VStack(spacing: 0) {
            navigation
            GeometryReader { space in
                ScrollView {
                    VStack(spacing: 24) {
                        switch page {
                        case .welcome: EmptyView()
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
        .background(PaperBackground(softEdge: true).ignoresSafeArea())
    }

    private var welcome: some View {
        GeometryReader { space in
            let top = space.safeAreaInsets.top
            let height = space.size.height + top
            let wide = heightClass == .compact && space.size.width > 560 && !textSize.isAccessibilitySize
            let small = wide || height < 720 || textSize > .large
            let artHeight = wide ? height : min(640, max(250, height * (small ? 0.46 : 0.52)))
            let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            ScrollView {
                layout {
                    LandingScene(isReplay: isReplay, wide: wide, insets: space.safeAreaInsets, finish: finish)
                        .frame(width: wide ? space.size.width * 0.5 : nil, height: artHeight)
                    welcomeCopy(small: small)
                        .frame(maxWidth: .infinity, minHeight: wide ? height : height - artHeight)
                }
            }
            .ignoresSafeArea(.container, edges: .top)
            .scrollClipDisabled()
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(PaperBackground(softEdge: true).overlay(Palette.cream.opacity(0.38)).ignoresSafeArea())
    }

    private func welcomeCopy(small: Bool) -> some View {
        VStack(spacing: small ? 12 : 20) {
            VStack(spacing: -6) {
                Text("HI, I'M").font(.display(small ? 34 : 46)).tracking(-1)
                    .shadow(color: Palette.cyan, radius: 0, x: 2, y: 2)
                Text("SWAPPY!").font(.display(small ? 55 : 72)).tracking(-2.5)
                    .foregroundStyle(Palette.pink)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .shadow(color: Palette.ink, radius: 0, x: 1.5, y: 1.5)
                    .shadow(color: Palette.ink, radius: 0, x: -1.5, y: 1.5)
                    .shadow(color: Palette.ink, radius: 0, x: 1.5, y: -1.5)
                    .shadow(color: Palette.ink, radius: 0, x: -1.5, y: -1.5)
                    .shadow(color: Palette.ink, radius: 0, x: 3, y: 3)
                    .rotationEffect(.degrees(-3))
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("Hi, I'm Swappy!")
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($readingTitle)
            Text("I'll show you how to swap tokens across networks in three quick steps.")
                .font(.system(.body, design: .rounded, weight: .semibold))
                .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            ActionButton(title: "Try a practice swap") { go(to: .quote) }
                .accessibilityIdentifier("start-guide")
            Label("No wallet or real money needed.", systemImage: "checkmark.shield.fill")
                .font(.system(.subheadline, design: .rounded, weight: .bold)).foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24).padding(.vertical, small ? 14 : 24)
        .frame(maxWidth: 460)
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
            case .welcome: EmptyView()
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

private struct LandingScene: View {
    let isReplay: Bool
    let wide: Bool
    let insets: EdgeInsets
    let finish: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var take = 0

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let cap = insets.top + 56
            let width = min(size.width * 0.96, (size.height - cap - 18) * 1.2)
            // Extend only the sky behind the camera and home indicator in landscape.
            Image("LandingSky").resizable()
                .frame(width: size.width + insets.leading + (wide ? 0 : insets.trailing),
                       height: size.height + (wide ? insets.bottom : 0))
                .clipShape(LandingEdge(wide: wide))
                .shadow(color: Palette.ink, radius: 0, x: wide ? 3 : 0, y: wide ? 0 : 3)
                .offset(x: -insets.leading)
                .accessibilityHidden(true)
            Group {
                if reduced {
                    stage(width, Pose())
                } else {
                    KeyframeAnimator(initialValue: Pose(), trigger: take) { pose in
                        stage(width, pose)
                    } keyframes: { _ in
                        KeyframeTrack(\.height) {
                            MoveKeyframe(-0.39)
                            LinearKeyframe(0.08, duration: 0.34, timingCurve: .easeIn)
                            CubicKeyframe(0.14, duration: 0.06)
                            CubicKeyframe(-0.06, duration: 0.27)
                            CubicKeyframe(0.02, duration: 0.25)
                            CubicKeyframe(0, duration: 0.24)
                        }
                        KeyframeTrack(\.tilt) {
                            MoveKeyframe(-22)
                            CubicKeyframe(7, duration: 0.34)
                            CubicKeyframe(-7, duration: 0.33)
                            CubicKeyframe(3, duration: 0.25)
                            CubicKeyframe(0, duration: 0.24)
                        }
                        KeyframeTrack(\.scale) {
                            MoveKeyframe(CGSize(width: 0.6, height: 0.6))
                            CubicKeyframe(CGSize(width: 0.95, height: 1.06), duration: 0.34)
                            CubicKeyframe(CGSize(width: 1.1, height: 0.82), duration: 0.06)
                            CubicKeyframe(CGSize(width: 0.97, height: 1.04), duration: 0.27)
                            CubicKeyframe(CGSize(width: 1, height: 1), duration: 0.25)
                        }
                        KeyframeTrack(\.pad) {
                            LinearKeyframe(1, duration: 0.36)
                            CubicKeyframe(0.93, duration: 0.07)
                            CubicKeyframe(1.025, duration: 0.16)
                            CubicKeyframe(1, duration: 0.22)
                        }
                        KeyframeTrack(\.burst) {
                            MoveKeyframe(0)
                            LinearKeyframe(0, duration: 0.4)
                            LinearKeyframe(1.06, duration: 0.32, timingCurve: .easeOut)
                            CubicKeyframe(1, duration: 0.18)
                        }
                    }
                    .onAppear { take += 1 }
                }
            }
            .position(x: size.width / 2, y: (size.height + cap - 18) / 2)
            .accessibilityHidden(true).allowsHitTesting(false)
            HStack {
                Text("SWAPPER").font(.display(19)).foregroundStyle(Palette.yellow)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Palette.ink, in: RoundedRectangle(cornerRadius: 12))
                    .compositingGroup()
                    .shadow(color: Palette.pink, radius: 0, x: 3, y: 3)
                    .shadow(color: Palette.cyan, radius: 0, x: 3, y: 3)
                    .rotationEffect(.degrees(-3))
                Spacer()
                Button(action: finish) {
                    HStack(spacing: 6) {
                        Text(isReplay ? "Close" : "Skip intro")
                        Image(systemName: isReplay ? "xmark" : "chevron.forward.2").accessibilityHidden(true)
                    }
                    .font(.display(15)).padding(.horizontal, 14).frame(minHeight: 44)
                    .brutalCard(fill: Palette.card, radius: 24, shadow: 3)
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.leading, 20).padding(.trailing, wide ? 38 : 20)
            .padding(.top, insets.top + 6)
            if !reduced {
                Button { take += 1 } label: {
                    Image(systemName: "arrow.counterclockwise").font(.system(size: 20, weight: .heavy))
                        .frame(width: 44, height: 44).brutalCard(fill: Palette.card, radius: 22, shadow: 3)
                }
                .position(x: size.width - 43, y: size.height - (wide ? 34 : 62))
                .accessibilityLabel("Replay landing animation")
            }
        }
        .buttonStyle(.plain)
    }

    private struct Pose {
        var height: CGFloat = 0
        var tilt = 0.0
        var scale = CGSize(width: 1, height: 1)
        var pad: CGFloat = 1
        var burst: CGFloat = 1
    }

    private func stage(_ w: CGFloat, _ pose: Pose) -> some View {
        let h = w * 5 / 6
        return ZStack {
            Image("Launchpad").resizable()
                .scaleEffect(x: 1 + (1 - pose.pad) / 2, y: pose.pad, anchor: .bottom)
            token("ETH", size: w * 0.16, tilt: -16, spread: pose.burst, x: -w * 0.375, y: -h * 0.314)
            token("BTC", size: w * 0.16, tilt: 11, spread: pose.burst, x: w * 0.34, y: -h * 0.344)
            token("SOL", size: w * 0.14, tilt: -14, spread: pose.burst, x: -w * 0.385, y: h * 0.174)
            token("USDC", size: w * 0.15, tilt: 17, spread: pose.burst, x: w * 0.375, y: h * 0.14)
            Image(pose.burst > 0 ? "SwappyReady" : "SwappyThink").resizable().scaledToFit()
                .frame(width: w * 0.6)
                .scaleEffect(x: pose.scale.width, y: pose.scale.height, anchor: .bottom)
                .rotationEffect(.degrees(pose.tilt))
                .offset(y: h * (pose.height - 0.105))
        }
        .frame(width: w, height: h)
    }

    private func token(_ ticker: String, size: CGFloat, tilt: Double, spread: CGFloat, x: CGFloat, y: CGFloat) -> some View {
        Image("Token" + ticker).renderingMode(ticker == "BTC" ? .template : .original)
            .resizable().scaledToFit().foregroundStyle(.white)
            .scaleEffect(ticker == "USDC" ? 1.1 : 0.76)
            .frame(width: size, height: size)
            .background(ticker == "BTC" ? Color(hex: 0xF7931A) : ticker == "SOL" ? Palette.ink : Color.white)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(.white, lineWidth: size * 0.085))
            .overlay(Circle().strokeBorder(Palette.ink, lineWidth: size * 0.05))
            .compositingGroup().shadow(color: Palette.ink, radius: 0, x: 1, y: 3)
            .rotationEffect(.degrees(tilt - 65 * (1 - spread)))
            .scaleEffect(spread).opacity(min(1, spread * 2))
            .offset(x: x * spread, y: y * spread)
    }
}

private struct LandingEdge: Shape {
    let wide: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: .zero)
        path.addLine(to: CGPoint(x: wide ? rect.maxX * 0.94 : rect.maxX, y: 0))
        path.addLine(to: CGPoint(x: rect.maxX, y: wide ? rect.maxY : rect.maxY * 0.94))
        path.addLine(to: CGPoint(x: 0, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
