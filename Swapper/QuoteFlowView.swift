import SwiftUI

/// Live quote card with the single-line traceable route flow:
/// YOU SEND -> venue -> ... -> Delivery (horizontally scrollable).
struct QuoteFlowView: View {
    @ObservedObject var viewModel: SwapViewModel
    var onReview: () -> Void

    @State private var bounce = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Sticker(text: "LIVE QUOTE", fill: Palette.cyan)
                Spacer()
                Text(viewModel.quoteMode == "optimal" ? "OPTIMAL · ~10s" : "FAST · ~1.5s")
                    .font(.mono(11))
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .foregroundColor(Palette.lime)
                    .background(Palette.ink)
                    .clipShape(Capsule())
            }

            if viewModel.quoteLoading {
                loadingState
            } else if let error = viewModel.quoteError {
                errorState(error)
            } else if let quote = viewModel.quote {
                quoteState(quote)
            } else if viewModel.sameAssetError() {
                errorState(.http(status: 400, message: "Pick a different destination — swapping a token for itself goes nowhere."))
            } else {
                emptyState
            }
        }
        .padding(16)
        .brutalCard(fill: .white, radius: 18, shadow: 6)
    }

    private var loadingState: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .fill([Palette.pink, Palette.yellow, Palette.cyan][i])
                        .frame(width: 16, height: 16)
                        .overlay(Circle().stroke(Palette.ink, lineWidth: 2.5))
                        .offset(y: bounce ? -12 : 0)
                        .animation(.easeInOut(duration: 0.35).repeatForever(autoreverses: true).delay(Double(i) * 0.12), value: bounce)
                }
            }
            .onAppear { bounce = true }
            Text("Asking 30+ venues who wants your business…")
                .font(.body.weight(.bold))
                .foregroundColor(Palette.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
    }

    private func errorState(_ error: RiftError) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(error.friendlyTitle.uppercased())
                .font(.display(15))
            Text(error.friendlyMessage)
                .font(.body.weight(.semibold))
            if error.isRetryable {
                Button("Try again") {
                    Task { await viewModel.fetchQuote(mode: "fast") }
                }
                .buttonStyle(.brutal(fill: Palette.yellow))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: 0xFFE3E3))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.ink, lineWidth: 3))
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            TokenBadge(asset: viewModel.fromAsset, size: 54)
            Text(viewModel.amount.isEmpty ? "Pick a fighter, then dial in an amount to summon a quote." : "Dial in an amount to summon a quote.")
                .font(.body.weight(.semibold))
                .foregroundColor(Palette.muted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
    }

    private func quoteState(_ quote: QuoteResponse) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 2) {
                Text("YOU RECEIVE ≈").font(.system(size: 12, weight: .heavy, design: .rounded)).foregroundColor(Palette.muted)
                Text("\(Amounts.formatted(quote.estimatedAmountOut, maxFrac: 8)) \(viewModel.toAsset?.ticker ?? "")")
                    .font(.mono(28))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text("for \(Amounts.formatted(quote.amountIn, maxFrac: 8)) \(viewModel.fromAsset?.ticker ?? "")\(quote.estimatedExecutionCost != nil ? " · exec cost ≈ \(Amounts.formatted(quote.estimatedExecutionCost, maxFrac: 8)) \(viewModel.toAsset?.ticker ?? "")" : "")")
                    .font(.mono(12, weight: .medium))
                    .foregroundColor(Palette.muted)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)

            routeFlow(quote)

            TimelineView(.periodic(from: Date(), by: 1)) { context in
                expiryRow(quote: quote, now: context.date)
            }

            HStack(spacing: 12) {
                if viewModel.quoteMode == "fast" {
                    Button("Get optimal quote") {
                        Task { await viewModel.fetchQuote(mode: "optimal") }
                    }
                    .buttonStyle(.brutal(fill: Palette.cyan))
                }
                Button("Review & swap →") { onReview() }
                    .buttonStyle(.brutal(fill: Palette.yellow))
                    .disabled(isExpired(quote))
                    .opacity(isExpired(quote) ? 0.5 : 1)
                    .frame(maxWidth: .infinity)
            }

            Text("Quotes are indicative — Rift re-prices at execution and fills at the best available rate. No slippage setting exists; your order always executes.")
                .font(.caption.weight(.semibold))
                .foregroundColor(Palette.muted)
        }
    }

    private func isExpired(_ quote: QuoteResponse) -> Bool {
        guard let expiry = quote.expiresDate else { return false }
        return Date() > expiry
    }

    @ViewBuilder
    private func expiryRow(quote: QuoteResponse, now: Date) -> some View {
        if let expiry = quote.expiresDate {
            let remaining = expiry.timeIntervalSince(now)
            let expired = remaining <= 0
            let progress = max(0, min(1, remaining / 600))
            let mm = Int(max(0, remaining)) / 60
            let ss = Int(max(0, remaining)) % 60
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: progress)
                    .tint(expired ? Palette.red : Palette.lime)
                    .background(Color.white)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(Palette.ink, lineWidth: 2))
                Text(expired ? "Quote expired — re-quote to continue" : "Quote lives \(mm):\(String(format: "%02d", ss))")
                    .font(.mono(12))
                    .foregroundColor(expired ? Palette.red : Palette.ink)
            }
        }
    }

    // MARK: single-line route flow

    private func routeFlow(_ quote: QuoteResponse) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .center, spacing: 0) {
                // Source node
                VStack(spacing: 4) {
                    TokenBadge(asset: viewModel.fromAsset, size: 40)
                    Text("\(Amounts.formatted(quote.amountIn, maxFrac: 6)) \(viewModel.fromAsset?.ticker ?? "")")
                        .font(.mono(12))
                        .lineLimit(1)
                    Text(viewModel.fromAsset?.chainMeta.name ?? "")
                        .font(.mono(10, weight: .medium)).foregroundColor(Palette.muted)
                    Text("YOU SEND")
                        .font(.display(8))
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Palette.orange).foregroundColor(.white)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Palette.ink, lineWidth: 2))
                }
                .padding(12)
                .frame(minWidth: 118)
                .background(Color(hex: 0xFFF8DC))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Palette.ink, lineWidth: 3))
                .shadow(color: Palette.ink, radius: 0, x: 4, y: 4)
                .rotationEffect(.degrees(-1))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("You send \(Amounts.formatted(quote.amountIn)) \(viewModel.fromAsset?.ticker ?? "")")

                ForEach(Array(quote.venueSteps.enumerated()), id: \.offset) { index, step in
                    RouteConnector()
                    VStack(spacing: 4) {
                        VenueBadge(venue: step.venue ?? "?", size: 40)
                        Text((step.venue ?? "?").replacingOccurrences(of: "_", with: " "))
                            .font(.display(11))
                            .lineLimit(1)
                        Text("\(Amounts.formatted(step.amountOut, maxFrac: 6)) \(AssetRegistry.shortAssetLabel(step.to))")
                            .font(.mono(11))
                            .lineLimit(1)
                        Text("\(AssetRegistry.shortAssetLabel(step.from)) → \(AssetRegistry.shortAssetLabel(step.to))")
                            .font(.mono(9, weight: .medium)).foregroundColor(Palette.muted)
                            .lineLimit(1)
                    }
                    .padding(12)
                    .frame(minWidth: 118)
                    .background(Palette.card)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Palette.ink, lineWidth: 3))
                    .shadow(color: Palette.ink, radius: 0, x: 4, y: 4)
                    .overlay(alignment: .topLeading) {
                        Text("\(index + 1)")
                            .font(.display(11))
                            .foregroundColor(.white)
                            .frame(width: 24, height: 24)
                            .background(Palette.pink)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(Palette.ink, lineWidth: 2))
                            .offset(x: -8, y: -10)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Hop \(index + 1): \(step.venue ?? "") converts \(AssetRegistry.shortAssetLabel(step.from)) to \(AssetRegistry.shortAssetLabel(step.to))")
                    .transition(.scale.combined(with: .opacity))
                }

                RouteConnector()

                // Delivery node
                VStack(spacing: 4) {
                    NetworkBadge(chainId: viewModel.toAsset?.chain ?? "", size: 40)
                    Text("Delivery ✓").font(.display(11))
                    Text("\(Amounts.formatted(quote.estimatedAmountOut, maxFrac: 6)) \(viewModel.toAsset?.ticker ?? "")")
                        .font(.mono(11))
                        .lineLimit(1)
                    Text("to your address")
                        .font(.mono(10, weight: .medium)).foregroundColor(Palette.muted)
                }
                .padding(12)
                .frame(minWidth: 118)
                .background(Palette.lime)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Palette.ink, lineWidth: 3))
                .shadow(color: Palette.ink, radius: 0, x: 4, y: 4)
                .rotationEffect(.degrees(1))
                .accessibilityLabel("Delivery of approximately \(Amounts.formatted(quote.estimatedAmountOut)) \(viewModel.toAsset?.ticker ?? "") to your address")
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 4)
        }
        .accessibilityElement(children: .contain)
    }
}

/// Animated dashed connector between route nodes.
struct RouteConnector: View {
    @State private var phase: CGFloat = 0

    var body: some View {
        ZStack {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 6))
                path.addLine(to: CGPoint(x: 38, y: 6))
            }
            .stroke(Palette.pink, style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [9, 7], dashPhase: phase))
            .frame(width: 38, height: 12)
            Text("›")
                .font(.system(size: 20, weight: .black, design: .rounded))
                .foregroundColor(Palette.pink)
                .offset(x: 14)
        }
        .frame(width: 38, height: 14)
        .onAppear {
            withAnimation(.linear(duration: 0.7).repeatForever(autoreverses: false)) {
                phase = 16
            }
        }
        .accessibilityHidden(true)
    }
}
