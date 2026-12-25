import SwiftUI

struct QuoteFlowView: View {
    @ObservedObject var viewModel: SwapViewModel
    var onReview: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !viewModel.store.ordersReadable {
                Text("Can't read saved orders. Check storage and restart Swapper before starting another swap.")
                    .font(.subheadline.bold()).foregroundStyle(Palette.danger)
            } else if let issue = viewModel.inputError {
                Text(issue).font(.subheadline.bold()).foregroundStyle(Palette.muted)
            } else if let error = viewModel.quoteError {
                VStack(alignment: .leading, spacing: 6) {
                    Label(error.friendlyTitle, systemImage: "exclamationmark.circle.fill").font(.headline)
                    Text(error.friendlyMessage).font(.subheadline)
                }.foregroundStyle(Palette.danger)
                ActionButton(title: "Try again", symbol: "arrow.clockwise", action: refresh)
            } else if let quote = viewModel.quote, let asset = viewModel.toAsset {
                RouteDetails(quote: quote, destination: asset, onRefresh: refresh)
                let expiry = quote.expiresDate ?? .distantPast
                TimelineView(.periodic(from: .now, by: 1)) { time in
                    if expiry > time.date {
                        ActionButton(title: "Review swap", action: onReview).accessibilityIdentifier("review-swap")
                    } else {
                        ActionButton(title: "Refresh expired quote", symbol: "arrow.clockwise", action: refresh)
                    }
                }
            } else {
                // Reserve the collapsed route row so Review never replaces Ask Swappy mid-tap.
                HStack {
                    Capsule().fill(Palette.ink.opacity(0.10)).frame(width: 150, height: 18)
                    Spacer()
                    Capsule().fill(Palette.ink.opacity(0.10)).frame(width: 64, height: 18)
                }
                .frame(height: 44).accessibilityHidden(true)
                ActionButton(title: "Finding a route", busy: true) {}
            }
        }
    }

    private func refresh() { viewModel.refreshEstimate() }
}

struct RouteDetails: View {
    let quote: QuoteResponse
    let destination: Asset
    var onRefresh: (() -> Void)?
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let venues = quote.venues
        let expiry = quote.expiresDate ?? .distantPast
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Button {
                    withAnimation(reduced ? nil : .snappy(duration: 0.22)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 9) {
                        if venues.isEmpty {
                            NetworkBadge(chainId: destination.chain, size: 30)
                        } else {
                            VenueStrip(venues: venues)
                        }
                        ViewThatFits(in: .horizontal) {
                            Text("Route details").fixedSize()
                            Text("Route").fixedSize()
                            Color.clear.frame(width: 0, height: 1)
                        }.font(.system(.subheadline, design: .rounded, weight: .heavy))
                        Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption.bold())
                    }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .accessibilityIdentifier("route-details")
                .accessibilityLabel("Route details")
                .accessibilityValue((expanded ? "Expanded. " : "Collapsed. ") + venues.map(RouteVenue.name).joined(separator: ", "))
                TimelineView(.periodic(from: .now, by: 1)) { time in
                    let seconds = max(0, Int(ceil(expiry.timeIntervalSince(time.date))))
                    HStack(spacing: 5) {
                        Circle().fill(seconds > 0 ? Palette.lime : Palette.red).frame(width: 9, height: 9)
                            .overlay(Circle().stroke(Palette.ink, lineWidth: 1.3))
                        Text(seconds > 0 ? String(format: "%d:%02d", seconds / 60, seconds % 60) : "Expired")
                            .font(.mono(13))
                    }.fixedSize().accessibilityLabel(seconds > 0 ? "Quote expires in \(seconds) seconds" : "Quote expired")
                }
                if let onRefresh {
                    Button(action: onRefresh) {
                        Image(systemName: "arrow.clockwise").font(.headline.bold()).frame(width: 44, height: 44)
                    }.accessibilityLabel("Refresh quote")
                }
            }
            if expanded {
                VStack(alignment: .leading, spacing: 14) {
                    if quote.route.isEmpty {
                        Text("Rift didn't provide a breakdown for this quote.").font(.subheadline)
                    }
                    ForEach(Array(quote.route.enumerated()), id: \.offset) { index, step in
                        if index > 0 { Divider().padding(.leading, 50) }
                        RouteLeg(step: step, destination: destination)
                    }
                    if onRefresh != nil {
                        Divider()
                        QuoteCosts(quote: quote, destination: destination)
                    }
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .brutalCard(fill: .white, radius: 18, shadow: 3)
                .padding(.bottom, 6)
            }
        }.foregroundStyle(Palette.ink)
    }
}

struct QuoteCosts: View {
    let quote: QuoteResponse
    let destination: Asset

    var body: some View {
        let delivery = quote.route.last { $0.stepType == "delivery" }
        VStack(alignment: .leading, spacing: 8) {
            Text("Included in your estimate").font(.subheadline.bold())
                .accessibilityIdentifier("included-costs")
            cost("Rift execution", amount: delivery?.executionCost ?? quote.estimatedExecutionCost)
            cost("Swapper fee", amount: delivery?.integratorFee ?? "0")
            Label("The deposit network fee is separate. Check it in your wallet before approving.",
                  systemImage: "wallet.pass")
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }.font(.footnote.weight(.medium))
    }

    private func cost(_ title: String, amount: String?) -> some View {
        LabeledContent(title) {
            if let amount, let value = Amounts.canonical(amount) {
                Text("\(value) \(destination.ticker)").font(.mono(13)).textSelection(.enabled)
            } else if let amount, amount.range(of: #"^0+(\.0+)?$"#, options: .regularExpression) != nil {
                Text("None").bold()
            } else {
                Text("Not itemized").bold()
            }
        }.foregroundStyle(Palette.ink)
    }
}

private struct RouteLeg: View {
    let step: RouteStep
    let destination: Asset

    var body: some View {
        let delivery = step.stepType == "delivery"
        let output = delivery ? destination : step.to.flatMap { AssetRegistry.asset(id: $0) }
        let ticker = output?.ticker ?? AssetRegistry.shortAssetLabel(step.to)
        HStack(alignment: .center, spacing: 12) {
            if delivery {
                AssetBadge(asset: destination, size: 38)
            } else {
                VenueBadge(venue: step.venue ?? "", size: 38).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(delivery ? "Delivery on \(destination.chainMeta.name)" : RouteVenue.name(step.venue ?? ""))
                    .font(.system(.headline, design: .rounded, weight: .heavy))
                if !delivery, let from = step.from, let to = step.to {
                    Text("\(label(from)) → \(label(to))")
                        .font(.footnote.weight(.semibold)).foregroundStyle(Palette.muted)
                }
                if let amount = step.amountOut {
                    Text("\(amount) \(ticker)").font(.mono(12)).textSelection(.enabled)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if !delivery, let to = step.to {
                if let output {
                    AssetBadge(asset: output, size: 28)
                } else if let id = AssetRegistry.parseAssetId(to) {
                    if let icon = RouteToken.icons[to.lowercased()] {
                        RoundIcon(name: icon, size: 28).accessibilityHidden(true)
                    } else {
                        NetworkBadge(chainId: id.chain, size: 24).accessibilityHidden(true)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(delivery ? "route-delivery" : "route-venue")
    }

    private func label(_ id: String) -> String {
        guard let parts = AssetRegistry.parseAssetId(id) else { return id }
        let symbol = AssetRegistry.asset(id: id)?.ticker ?? AssetRegistry.shortAssetLabel(id)
        return "\(symbol) · \(AssetRegistry.chain(id: parts.chain).name)"
    }
}
