import SwiftUI

struct AwardsView: View {
    @EnvironmentObject private var store: GameStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("Awards").font(.display(34))
                    Spacer()
                    CoinArt(mood: store.xp > 0 ? .celebrating : .happy).frame(width: 90, height: 60)
                }
                XpHud(store: store).padding(16).brutalCard(shadow: 4)
                let stats = store.stats
                let count = GameLogic.achievements.filter { GameLogic.unlocked($0, stats: stats) }.count
                VStack(alignment: .leading, spacing: 16) {
                    Sticker(text: "\(count) / \(GameLogic.achievements.count) UNLOCKED", fill: Palette.pink)
                    ForEach(GameLogic.achievements) { award in
                        let earned = GameLogic.unlocked(award, stats: stats)
                        HStack(spacing: 12) {
                            Image(systemName: earned ? "star.fill" : "lock.fill")
                                .font(.headline).frame(width: 44, height: 44)
                                .brutalCard(fill: earned ? Palette.yellow : Palette.cream, radius: 13, shadow: earned ? 3 : 0)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(award.name).font(.display(16))
                                Text(award.desc).font(.subheadline).foregroundStyle(Palette.muted)
                            }
                            Spacer(minLength: 0)
                        }
                        .accessibilityElement(children: .combine).accessibilityValue(earned ? "Unlocked" : "Locked")
                    }
                }.padding(18).brutalCard(fill: Palette.surface, shadow: 4)
                VStack(alignment: .leading, spacing: 12) {
                    Text("About Swapper").font(.display(20))
                    Text("Rift routes your swap. Swapper adds no fee. XP and awards are just for fun and stay on this device with your order history.")
                        .font(.subheadline)
                    Link("How Rift works", destination: URL(string: "https://www.rift.trade/docs")!).font(.headline)
                    Text("Manage local data in Settings.").font(.footnote)
                }.padding(18).frame(maxWidth: .infinity, alignment: .leading).brutalCard(shadow: 4)
            }.padding(20).frame(maxWidth: 580).frame(maxWidth: .infinity)
        }
    }
}
