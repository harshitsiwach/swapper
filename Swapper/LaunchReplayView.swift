import SwiftUI

struct LaunchReplayView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var guess: Bool?
    private let rows = SwappyIntelligence.shared?.launches ?? []

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if rows.indices.contains(index) {
                            let row = rows[index]
                            HStack {
                                Sticker(text: "SWAPPY INTELLIGENCE", fill: Palette.yellow)
                                Spacer()
                                Text("Case \(index + 1) / \(rows.count)").font(.mono(13))
                            }.id("start")
                            Text("Pump.fun / \(row.timestamp) / Historical").font(.footnote).foregroundStyle(Palette.muted)
                            readings(row)
                            Text("Did SOL reserves fall by half in the next 15 minutes?")
                                .font(.display(21)).accessibilityAddTraits(.isHeader)
                            if let guess {
                                answer(guess, row)
                                ActionButton(title: index == rows.count - 1 ? "Start over" : "Next launch") {
                                    self.guess = nil
                                    index = (index + 1) % rows.count
                                    proxy.scrollTo("start", anchor: .top)
                                }.accessibilityIdentifier("launch-next")
                            } else {
                                Text("Start from the amount at 60 seconds, not the peak. Make your call to reveal the low and Swappy's estimate.")
                                Button("Yes, by 50% or more") { guess = true }
                                    .buttonStyle(BrutalButtonStyle(fill: Palette.surface))
                                    .accessibilityIdentifier("launch-yes")
                                Button("No, stayed above half") { guess = false }
                                    .buttonStyle(BrutalButtonStyle(fill: Palette.surface))
                                    .accessibilityIdentifier("launch-no")
                            }
                            Text("Historical exercise only. Reserves are not a sell quote, a price forecast or a safety check.")
                                .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
                            method
                        } else {
                            Text("The historical sample is unavailable. Close this screen and try Practice instead.")
                        }
                    }.padding(20).frame(maxWidth: 580)
                }
            }
            .navigationTitle("Launch replay").navigationBarTitleDisplayMode(.inline)
            .background(Palette.cream)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close replay").accessibilityIdentifier("launch-close")
                }
            }
        }.foregroundStyle(Palette.ink).tint(Palette.ink)
    }

    private func readings(_ row: LaunchReading) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("First minute").font(.display(19))
            Text("Buys: \(row.sample.buys) / Sells: \(row.sample.sells)").font(.subheadline.bold())
            bar("Peak reserve", units: row.peak, peak: row.peak, color: Palette.ink)
            bar("At 60 seconds", units: row.reserve, peak: row.peak, color: Palette.positive)
            bar("Next 15 min low", units: guess == nil ? nil : row.low, peak: row.peak, color: Palette.danger)
            Text("The largest buy made up \((row.sample.largest + 50) / 100)% of buy volume. Last trade: \(row.sample.idle)s before the cutoff.")
                .font(.footnote).foregroundStyle(Palette.muted)
        }.padding(16).background(Palette.well, in: RoundedRectangle(cornerRadius: 16))
    }

    private func bar(_ label: String, units: Int?, peak: Int, color: Color) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text(label).font(.subheadline.bold())
                Spacer()
                Text(units.map(LaunchReading.amount) ?? "Hidden").font(.mono(14))
            }
            GeometryReader { geo in
                if let units {
                    let ratio = CGFloat(min(units, peak) * 10000 / peak) / 10000
                    Rectangle().fill(color).frame(width: max(1, geo.size.width * ratio))
                }
            }.frame(height: 12).background(Palette.surface).clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Palette.edge))
                .accessibilityHidden(true)
        }.accessibilityElement(children: .combine)
    }

    private func answer(_ guess: Bool, _ row: LaunchReading) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(guess == row.halved ? "You called it." : "Not this time.").font(.display(21))
            Text(row.halved ? "Reserves reached half or less." : "No recorded trade reached half.")
            Text("The low was \(LaunchReading.amount(row.low)).")
            Divider()
            Text("\(row.estimate)%").font(.display(32)).accessibilityIdentifier("launch-estimate")
            Text("Swappy's estimated chance of a drop of at least 50%.").font(.subheadline)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.mint, in: RoundedRectangle(cornerRadius: 16))
    }

    private var method: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 12) {
                Text("Reserves are the SOL held by the token's bonding curve. Swappy uses the first minute: reserves, drop from peak, buy and sell counts, the largest buy's share and time since the last trade.")
                Text("About 80% of 10,687 training cases reached half or less. Swappy estimated at least a 50% chance for all 7,264 later test cases, including 1,606 where the drop never appeared.")
                Text("These ten later launches exclude known feed gaps and cases with no later trade. Quiet launches can be risky too.")
                NavigationLink("Data and model licenses") {
                    ScrollView {
                        if let url = Bundle.main.url(forResource: "swappy_notices", withExtension: "txt"),
                           let notices = try? String(contentsOf: url, encoding: .utf8) {
                            Text(verbatim: notices).font(.footnote).textSelection(.enabled).padding(16)
                        }
                    }.background(Palette.cream).navigationTitle("Sources and licenses")
                }.font(.headline).frame(minHeight: 44)
            }.padding(.top, 8).font(.subheadline)
        } label: {
            Text("How Swappy scored this").font(.display(16)).frame(minHeight: 44)
        }
    }
}
