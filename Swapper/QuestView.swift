import SwiftUI

struct QuestView: View {
    @ObservedObject var viewModel: SwapViewModel
    var onOpenDeposit: (String) -> Void
    var start: () -> Void
    @EnvironmentObject private var store: GameStore
    @State private var recovering = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("Activity").font(.display(34))
                    Spacer()
                    Sticker(text: "\(store.orders.filter { !$0.isTerminal }.count) ACTIVE", fill: Palette.cyan)
                }
                Button { recovering = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "magnifyingglass").font(.title3.bold())
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Recover a swap").font(.display(18))
                            Text("Order ID or deposit transaction").font(.footnote.weight(.medium))
                        }
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.headline)
                    }.padding(14).brutalCard(fill: Palette.mint, shadow: 4)
                }.buttonStyle(.plain).accessibilityIdentifier("recover-swap")
                if store.orders.isEmpty {
                    VStack(spacing: 18) {
                        CoinArt().frame(width: 165, height: 110)
                        Text("No swaps yet").font(.display(26))
                        Text("Create an order to track your deposit, route and delivery here.")
                            .font(.body.weight(.medium)).multilineTextAlignment(.center).foregroundStyle(Palette.muted)
                        ActionButton(title: "Start a swap", action: start)
                    }.padding(24).brutalCard()
                } else {
                    ForEach(store.orders) { order in
                        if let from = store.asset(id: order.fromId), let to = store.asset(id: order.toId) {
                            Button { onOpenDeposit(order.id) } label: {
                                VStack(alignment: .leading, spacing: 14) {
                                    HStack {
                                        StatusPill(status: order.status)
                                        Spacer()
                                        Text(order.createdAt, style: .date).font(.footnote.weight(.semibold))
                                    }
                                    if order.trackingOnly == true {
                                        Label("Recovered · Tracking only", systemImage: "eye.fill").font(.footnote.bold())
                                    }
                                    HStack(spacing: 12) {
                                        HStack(spacing: 5) {
                                            AssetBadge(asset: from, size: 34)
                                            AssetBadge(asset: to, size: 34)
                                        }
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text("\(from.ticker) → \(to.ticker)").font(.display(20))
                                            Text("\(from.chainMeta.name) → \(to.chainMeta.name)").font(.footnote.weight(.medium))
                                        }
                                        Spacer(); Image(systemName: "chevron.right").font(.headline)
                                    }
                                    if let venues = order.quotedVenues, !venues.isEmpty {
                                        HStack(spacing: 8) {
                                            VenueStrip(venues: venues, size: 24)
                                            Text("Quoted route").font(.footnote.bold()).foregroundStyle(Palette.muted)
                                        }
                                    }
                                    if let amount = order.amountOut, order.status == "refunded" {
                                        Text("Returned \(amount) \(from.ticker)").font(.mono(14))
                                    } else if let amount = order.amountOut, order.status == "delivered" {
                                        Text("Received \(amount) \(to.ticker)").font(.mono(14))
                                    } else {
                                        Text("Order: \(order.amountIn) \(from.ticker)").font(.mono(14))
                                    }
                                    if !order.isTerminal {
                                        SwapJourney(state: LiveSwap.content(order).state, compact: true)
                                    }
                                    if viewModel.pollErrors[order.orderId] != nil {
                                        Label("Update pending · Tap for details", systemImage: "wifi.exclamationmark")
                                            .font(.footnote.bold()).foregroundStyle(Palette.danger)
                                    }
                                }
                                .padding(18).brutalCard(fill: order.status == "delivered" ? Palette.mint : Palette.surface, shadow: 4)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(20).frame(maxWidth: 580).frame(maxWidth: .infinity)
        }
        .refreshable { await viewModel.pollActiveOrders() }
        .sheet(isPresented: $recovering) { RecoveryView() }
    }

}
