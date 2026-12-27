import BigInt
import SwiftUI

struct TradePracticeView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var trade: PracticeTrade
    @State private var step = 0
    @State private var chosen: Int?
    let start: TradeLesson
    let engine: String

    init(start: TradeLesson, engine: String, initial: PracticeTrade) {
        self.start = start
        self.engine = engine
        _trade = State(initialValue: initial)
    }

    private var lessons: [TradeLesson] { [start] + TradeLesson.allCases.filter { $0 != start } }
    private var lesson: TradeLesson { lessons[step] }
    private var pnl: String {
        (trade.netCents < 0 ? "-" : "+") + MarketRate.dollars(cents: BigUInt(abs(trade.netCents)), positive: trade.netCents != 0)
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                exercise.onChange(of: chosen) { _, answer in
                    guard answer != nil else { return }
                    if answer == lesson.correct { SwappyMemory.record(lesson) }
                    withAnimation(reduced ? nil : .easeOut(duration: 0.2)) {
                        proxy.scrollTo("practice-bottom", anchor: .bottom)
                    }
                }
            }
            .background(Palette.cream).navigationTitle("Trade lab").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() }.accessibilityIdentifier("practice-close") }
        }
        .foregroundStyle(Palette.ink).tint(Palette.ink).presentationDragIndicator(.visible)
    }

    private var exercise: some View {
        VStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    HStack(spacing: 12) {
                        Image(chosen == nil ? "SwappyHello" : chosen == lesson.correct ? "SwappyReady" : "SwappyThink")
                            .resizable().scaledToFit().frame(width: 86).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 6) {
                            Sticker(text: "PRACTICE ONLY", fill: Palette.pink)
                            Text("Try a price move").font(.display(23))
                            Text("Offline · No wallet or real funds").font(.footnote.bold())
                        }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Label("USDC on Base", systemImage: "arrow.up.right").font(.display(17))
                        choices(PracticeTrade.sizes, value: $trade.size) { "\($0)" }
                        HStack(spacing: 9) {
                            TokenBadge(asset: PulseQuery.asset("SOL"), size: 31)
                            Text("\(trade.received) SOL on Solana").font(.display(20))
                        }
                        Text("Example: 1 USDC = $1, 1 SOL = $50. A $1 route cost is included. Gas costs another $0.50 in ETH.")
                            .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
                        Line().stroke(Palette.ink, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])).frame(height: 1)
                        Text("If SOL moves by…").font(.display(17))
                        choices(PracticeTrade.moves, value: $trade.move) { ($0 > 0 ? "+" : "") + "\($0)%" }
                        HStack {
                            Text("After costs").font(.headline)
                            Spacer()
                            Text(pnl).font(.mono(22)).accessibilityIdentifier("practice-pnl")
                        }.padding(12).brutalCard(fill: trade.netCents < 0 ? Palette.pink : Palette.mint, radius: 14, shadow: 2)
                        Text("Break-even: about +\(trade.breakEven) before exit costs.").font(.caption.weight(.medium))
                    }.padding(16).brutalCard(fill: Palette.surface, radius: 22, shadow: 4)
                    VStack(alignment: .leading, spacing: 12) {
                        Text("CHECK \(step + 1)/3 · \(engine)").font(.mono(12))
                        Text(lesson.question).font(.display(19)).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 12) {
                            ForEach(lesson.options.indices, id: \.self) { index in
                                Button { chosen = index } label: {
                                    Text(lesson.options[index]).frame(maxWidth: .infinity)
                                }.buttonStyle(.brutal(fill: chosen != index ? Palette.surface : index == lesson.correct ? Palette.lime : Palette.pink))
                                    .accessibilityAddTraits(chosen == index ? .isSelected : [])
                                    .accessibilityIdentifier("practice-choice-\(index)")
                            }
                        }
                        if let chosen {
                            Text((chosen == lesson.correct ? "Correct! " : "Not quite. ") + lesson.reason)
                                .font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("practice-feedback")
                            if chosen == lesson.correct {
                                ActionButton(title: step == lessons.count - 1 ? "Finish practice" : "Next check") {
                                    if step == lessons.count - 1 { dismiss() } else { step += 1; self.chosen = nil }
                                }.accessibilityIdentifier("practice-next")
                            }
                        }
                    }.padding(16).brutalCard(fill: Palette.mint, radius: 22, shadow: 4)
                }.padding(20).frame(maxWidth: 580).id("practice-bottom")
            }
        }
    }

    private func choices(_ options: [Int], value: Binding<Int>, format: @escaping (Int) -> String) -> some View {
        HStack(spacing: 10) {
            ForEach(options, id: \.self) { option in
                Button { value.wrappedValue = option } label: {
                    Text(format(option)).frame(maxWidth: .infinity)
                }.buttonStyle(BrutalButtonStyle(fill: value.wrappedValue == option ? Palette.yellow : Palette.card,
                                               horizontalPadding: 5))
                    .accessibilityAddTraits(value.wrappedValue == option ? .isSelected : [])
                    .accessibilityIdentifier("practice-\(format(option))")
            }
        }
    }
}
