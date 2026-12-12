import SwiftUI

// Quest tracker (current order level-map) + quest log (all orders).

struct QuestView: View {
    @ObservedObject var viewModel: SwapViewModel
    var onOpenDeposit: (String) -> Void

    private var store: GameStore { viewModel.store }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                trackerCard
                historyCard
            }
            .padding(18)
        }
        .background(Palette.cream)
        .navigationTitle("Quests")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var focusOrder: LocalOrder? {
        store.activeOrder ?? store.orders.first
    }

    private var trackerCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Sticker(text: "CURRENT QUEST", fill: Palette.purple, foreground: .white)
            if let order = focusOrder {
                let fromA = store.asset(id: order.fromId)
                let toA = store.asset(id: order.toId)
                HStack(spacing: 10) {
                    TokenBadge(asset: fromA, size: 38)
                    Text("\(Amounts.formatted(order.amountIn, maxFrac: 6)) \(fromA?.ticker ?? "") → \(order.amountOut != nil ? Amounts.formatted(order.amountOut, maxFrac: 6) + " " : "≈ ")\(toA?.ticker ?? "")")
                        .font(.mono(13))
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)
                    TokenBadge(asset: toA, size: 38)
                }
                StatusPill(status: order.status)
                    .frame(maxWidth: .infinity)
                questMap(status: order.status)
                    .padding(.bottom, 18)
                if order.status == "underfunded" || order.status == "frozen" {
                    Text("Reach out to Rift support via rift.trade with this order id — Swapper cannot unfreeze it.")
                        .font(.caption.weight(.semibold)).foregroundColor(Palette.muted)
                }
                Text("order \(order.orderId)")
                    .font(.mono(10, weight: .medium))
                    .foregroundColor(Palette.muted)
                    .lineLimit(1).truncationMode(.middle)
                Button(order.status == "awaiting_deposit" ? "Open deposit panel" : "View details") {
                    onOpenDeposit(order.localId)
                }
                .buttonStyle(.brutal(fill: Palette.yellow))
                .frame(maxWidth: .infinity)
            } else {
                Text("No active quest. Create a swap and it will appear here as a level map.")
                    .font(.body.weight(.semibold)).foregroundColor(Palette.muted)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .brutalCard()
    }

    private func questMap(status: String) -> some View {
        let steps: [(key: String, label: String, icon: String)] = [
            ("awaiting_deposit", "Deposit", "◎"),
            ("funded", "Funded", "⬢"),
            ("executing", "Swapping", "⚡"),
            ("delivered", "Delivered", "★"),
        ]
        let currentIdx = steps.firstIndex { $0.key == status } ?? -1
        return HStack(alignment: .top, spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { idx, step in
                if idx > 0 {
                    Rectangle()
                        .fill((idx <= currentIdx || status == "delivered") ? Palette.lime : Color.white)
                        .frame(height: 6)
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(Palette.ink, lineWidth: 2))
                        .padding(.top, 20)
                }
                VStack(spacing: 3) {
                    ZStack {
                        Circle()
                            .fill(idx < currentIdx || status == "delivered" ? Palette.lime : (idx == currentIdx ? Palette.pink : Color.white))
                        Circle().stroke(Palette.ink, lineWidth: 3)
                        Text(step.icon)
                            .font(.system(size: 18, weight: .black))
                            .foregroundColor(idx == currentIdx ? .white : Palette.ink)
                    }
                    .frame(width: 44, height: 44)
                    .scaleEffect(idx == currentIdx ? 1.15 : 1.0)
                    Text(step.label)
                        .font(.system(size: 10, weight: .heavy, design: .rounded))
                        .foregroundColor(Palette.ink)
                }
                .frame(width: 52)
                .accessibilityLabel(step.label)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var historyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Sticker(text: "QUEST LOG", fill: Palette.yellow)
            if store.orders.isEmpty {
                Text("Your finished and in-flight swaps will be stamped here.")
                    .font(.body.weight(.semibold)).foregroundColor(Palette.muted)
            } else {
                ForEach(store.orders) { order in
                    Button {
                        onOpenDeposit(order.localId)
                    } label: {
                        HStack(spacing: 10) {
                            TokenBadge(asset: store.asset(id: order.fromId), size: 34)
                            Image(systemName: "arrow.right").font(.system(size: 12, weight: .black))
                            TokenBadge(asset: store.asset(id: order.toId), size: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(Amounts.formatted(order.amountIn, maxFrac: 6)) \(store.asset(id: order.fromId)?.ticker ?? "") → \(order.amountOut != nil ? Amounts.formatted(order.amountOut, maxFrac: 6) + " " : "≈ ")\(store.asset(id: order.toId)?.ticker ?? "")")
                                    .font(.mono(12))
                                    .foregroundColor(Palette.ink)
                                    .lineLimit(1)
                                Text(order.createdAt, style: .date)
                                    .font(.mono(10, weight: .medium)).foregroundColor(Palette.muted)
                            }
                            Spacer()
                            StatusPill(status: order.status)
                        }
                        .padding(10)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.ink, lineWidth: 3))
                        .shadow(color: Palette.ink, radius: 0, x: 3, y: 3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Order \(order.status)")
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .brutalCard()
    }
}
