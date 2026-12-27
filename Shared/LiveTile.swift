import SwiftUI

struct SwapIndicator: View {
    let glance: SwapGlance

    var body: some View {
        ZStack {
            if glance.stage > 0 {
                ForEach(0..<4, id: \.self) { index in
                    Circle().trim(from: 0.015, to: 0.235)
                        .stroke(lineWidth: 2)
                        .rotationEffect(.degrees(Double(index - 1) * 90))
                        .opacity(index < glance.stage ? 1 : 0.3)
                }
            }
            Image(systemName: glance.symbol)
                .font(.system(size: glance.stage > 0 ? 11 : 17, weight: .bold))
        }
        .frame(width: 20, height: 20).padding(2)
        .foregroundStyle(Palette.gold)
        .accessibilityElement(children: .ignore).accessibilityLabel(glance.title)
    }
}

struct LiveTile: View {
    let attributes: SwapAttributes
    let glance: SwapGlance
    var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: expanded ? 6 : 9) {
            if !expanded {
                HStack {
                    Label("Swapper", systemImage: "arrow.left.arrow.right").foregroundStyle(Palette.gold)
                    Spacer(minLength: 6)
                    Text(attributes.pair).minimumScaleFactor(0.7)
                }.font(.display(16)).lineLimit(1)
            }
            HStack(spacing: 8) {
                Label(glance.title, systemImage: glance.symbol).font(.display(expanded ? 16 : 19))
                    .lineLimit(2).minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                if glance.stage > 0 {
                    Text("\(glance.stage) / 4").font(.manrope(13, bold: true)).monospacedDigit()
                        .padding(.vertical, 3).padding(.horizontal, 8)
                        .foregroundStyle(Palette.black).background(Palette.gold, in: Capsule())
                        .accessibilityLabel("Stage \(glance.stage) of 4")
                }
            }
            if glance.stage > 0 {
                HStack(spacing: 5) {
                    ForEach(0..<4, id: \.self) { index in
                        Capsule().fill(index < glance.stage ? Palette.gold : Color.white.opacity(0.2))
                            .frame(height: 5)
                    }
                }.accessibilityHidden(true)
            }
            HStack(spacing: 6) {
                Text(attributes.route)
                Spacer(minLength: 0)
                Text("Checked \(glance.state.checkedAt, style: .time)").monospacedDigit()
            }.font(.manrope(12, bold: true)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(.white.opacity(0.82))
        }
        .foregroundStyle(.white)
    }
}
