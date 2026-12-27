import SwiftUI

struct SwapJourney: View {
    let state: SwapAttributes.ContentState
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var mood: CoinMood {
        switch state.status {
        case "delivered": return .celebrating
        case "awaiting_deposit": return .happy
        case "pending", "funded", "executing": return .looking
        default: return .concerned
        }
    }

    private var caption: String {
        switch state.status {
        case "pending": return "Checking deposit"
        case "underfunded": return "Underfunded"
        case "frozen": return "Frozen"
        default: return state.title
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if state.stage == 0 {
                HStack {
                    Label(caption, systemImage: state.symbol).font(.display(19))
                    Spacer()
                    CoinArt(mood: mood).frame(width: 75, height: 50)
                }
            } else {
                if !compact {
                    HStack {
                        Text(caption).font(.display(19))
                        Spacer()
                        Sticker(text: "\(state.stage) / 4", fill: state.stage == 4 ? Palette.lime : Palette.yellow)
                    }
                }
                GeometryReader { geometry in
                    let step = geometry.size.width / 4
                    let width = CGFloat(state.stage - 1) * step
                    let top: CGFloat = compact ? 0 : 48
                    ZStack(alignment: .topLeading) {
                        Capsule().fill(Palette.cream).frame(width: step * 3, height: 7)
                            .overlay(Capsule().stroke(Palette.edge, lineWidth: 1.5))
                            .offset(x: step / 2, y: top + 8)
                        Capsule().fill(Palette.cyan).frame(width: width, height: 7)
                            .offset(x: step / 2, y: top + 8)
                        ForEach(1...4, id: \.self) { index in
                            VStack(spacing: 5) {
                                let done = index < state.stage || state.stage == 4
                                Circle().fill(done ? Palette.lime : index == state.stage ? Palette.yellow : Palette.surface)
                                    .frame(width: 23, height: 23)
                                    .overlay(Circle().stroke(Palette.edge, lineWidth: 2))
                                    .overlay {
                                        if done { Image(systemName: "checkmark").font(.system(size: 12, weight: .black)) }
                                        else { Text("\(index)").font(.mono(12)) }
                                    }
                                if !compact {
                                    Text(["Deposit", "Received", "Swap", "Delivered"][index - 1])
                                        .font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.7)
                                }
                            }
                            .frame(width: step)
                            .offset(x: CGFloat(index - 1) * step, y: top)
                        }
                        if !compact {
                            CoinArt(mood: mood).frame(width: 72, height: 48)
                                .offset(x: step / 2 + width - 40)
                        }
                    }
                    // Only a change of confirmed stage moves the coin, never elapsed time.
                    .animation(reduced ? nil : .easeInOut(duration: 0.35), value: state.stage)
                }
                .frame(height: compact ? 23 : 99)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state.stage == 0 ? caption : "\(caption), stage \(state.stage) of 4")
        .accessibilityIdentifier("swap-journey")
    }
}
