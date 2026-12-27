import SwiftUI

struct SwappyExplainButton: View {
    let title: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack {
                Image("SwappyHello").resizable().scaledToFit().frame(width: 38).accessibilityHidden(true)
                Text(title).font(.display(17))
            }.frame(maxWidth: .infinity, minHeight: 46).brutalCard(fill: Palette.mint, radius: 16, shadow: 3)
        }.buttonStyle(.plain)
    }
}

private struct AnswerSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    var compact = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                content()
                ActionButton(title: "Done", symbol: "checkmark") { dismiss() }
                    .accessibilityIdentifier("swappy-done")
            }.padding(.horizontal, 22).padding(.vertical, 30)
        }
        .foregroundStyle(Palette.ink).tint(Palette.ink)
        .presentationBackground(Palette.cream).presentationDragIndicator(.visible)
        .presentationDetents([.height(compact ? 320 : 560), .large])
    }
}

private struct AnswerCard: View {
    let answer: SwappyAnswer
    let source: String

    var body: some View {
        HStack(spacing: 14) {
            Image("SwappyHello").resizable().scaledToFit().frame(width: 84).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(answer.title).font(.display(24)).accessibilityAddTraits(.isHeader)
                Text(source).font(.subheadline.weight(.medium)).foregroundStyle(Palette.muted)
            }
        }
        if !answer.lines.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(answer.lines.indices, id: \.self) { index in
                    if index != 0 { Divider() }
                    Text(answer.lines[index]).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .brutalCard(fill: Palette.surface, shadow: 3)
        }
        Text(answer.note).font(.subheadline.weight(.medium)).foregroundStyle(Palette.muted)
    }
}

struct SwappyInsights: View {
    let question: SwappyQuestion
    @ObservedObject var viewModel: SwapViewModel
    @EnvironmentObject private var wallets: WalletStore
    @Environment(\.scenePhase) private var scene
    @AppStorage(Preferences.hideBalances) private var hidden = false

    var body: some View {
        AnswerSheet(compact: question.needsBalances && (hidden || wallets.portfolioScope.accounts.isEmpty)) {
            if !question.needsBalances {
                TimelineView(.periodic(from: .now, by: 1)) { clock in
                    AnswerCard(answer: .quote(viewModel.quote, fees: question == .fees, now: clock.date),
                               source: "Swap screen · Rift estimate")
                }
            } else if hidden || scene != .active {
                AnswerCard(answer: SwappyAnswer(title: "Balances hidden", lines: [],
                    note: "Turn off Hide balances in Settings to check holdings."), source: "Privacy is on")
            } else {
                let scope = wallets.portfolioScope
                PortfolioAnswer(scope: scope, question: question).id(scope).privacySensitive()
            }
        }
    }
}

private struct PortfolioAnswer: View {
    let scope: PortfolioScope
    let question: SwappyQuestion
    @State private var request: UUID?
    @State private var answer: SwappyAnswer?

    var body: some View {
        let networks = scope.accounts.filter { account in
            AssetRegistry.all.contains { $0.chain == account.id && $0.walletSupported && question.matches($0) }
        }.map { $0.native.chainMeta.name }
        VStack(alignment: .leading, spacing: 17) {
            if networks.isEmpty {
                AnswerCard(answer: .portfolio(question, rows: [], prices: nil), source: "Portfolio")
            } else if let answer {
                AnswerCard(answer: answer, source: "Wallet snapshot · Just checked")
                checkButton("Refresh balances")
            } else if request != nil {
                HStack {
                    Image("SwappyThink").resizable().scaledToFit().frame(width: 82).accessibilityHidden(true)
                    ProgressView()
                    Text("Checking balances...").font(.display(18))
                }
            } else {
                AnswerCard(answer: SwappyAnswer(title: "Check balances?", lines: [networks.joined(separator: " · ")],
                    note: "Public network providers will receive your connected addresses on these networks. Coinbase provides USD prices without receiving wallet data. Nothing goes to Rift or the AI model."),
                    source: "Read only · No signing")
                checkButton("Check balances")
            }
        }.task(id: request) {
            guard request != nil else { return }
            var rows: [Holding] = []
            await scope.readHoldings(matching: question.matches) { rows.append($0) }
            guard !Task.isCancelled else { return }
            let prices = try? await MarketSnapshot.fetch()
            guard !Task.isCancelled else { return }
            answer = .portfolio(question, rows: rows, prices: prices)
            do { try await Task.sleep(for: .seconds(90)) } catch { return }
            answer = nil
            request = nil
        }
    }

    private func checkButton(_ title: String) -> some View {
        Button {
            answer = nil
            request = UUID()
        } label: {
            Text(title).frame(maxWidth: .infinity)
        }.buttonStyle(.brutal(fill: Palette.cyan))
    }
}

struct SwappyOrderExplanation: View {
    let localID: String
    @ObservedObject var viewModel: SwapViewModel
    @EnvironmentObject private var store: GameStore

    var body: some View {
        AnswerSheet(compact: true) {
            if let order = store.order(localId: localID) {
                AnswerCard(answer: .order(status: order.status,
                    pendingPayment: order.walletPending == true || order.submittedTx != nil || order.depositTx != nil,
                    refreshFailed: viewModel.pollErrors[order.orderId] != nil), source: "Activity · Rift order")
            } else { Text("This order is no longer in Activity.") }
        }
    }
}
