import SwiftUI

// Achievements, API endpoint setting, and reset. Progress is local-only.

struct AwardsView: View {
    @ObservedObject var viewModel: SwapViewModel

    @State private var endpoint: String = UserDefaults.standard.string(forKey: RiftClient.baseURLKey) ?? ""
    @State private var savedNote: Bool = false
    @State private var confirmReset: Bool = false

    private var store: GameStore { viewModel.store }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                XpHud(store: store)
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .brutalCard()

                achievementsCard
                settingsCard
                aboutCard
            }
            .padding(18)
        }
        .background(Palette.cream)
        .navigationTitle("Awards")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Reset all Swapper progress?", isPresented: $confirmReset) {
            Button("Reset everything", role: .destructive) {
                store.resetAll()
                viewModel.quote = nil
                viewModel.quoteError = nil
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This clears your order history, XP, achievements, and custom assets from this phone. On-chain orders are unaffected.")
        }
    }

    private var achievementsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Sticker(text: "ACHIEVEMENTS", fill: Palette.pink, foreground: .white)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(GameLogic.achievements) { a in
                    let unlocked = GameLogic.unlocked(a, stats: store.stats)
                    VStack(spacing: 4) {
                        Text(unlocked ? "★" : "☆")
                            .font(.system(size: 26, weight: .black))
                            .foregroundColor(unlocked ? Palette.ink : Palette.muted)
                        Text(a.name.uppercased())
                            .font(.system(size: 10, weight: .black, design: .rounded))
                            .foregroundColor(Palette.ink)
                            .multilineTextAlignment(.center)
                        Text(a.desc)
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(Palette.muted)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .padding(.horizontal, 6)
                    .background(unlocked ? Palette.yellow : Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.ink, lineWidth: 3))
                    .shadow(color: Palette.ink, radius: 0, x: unlocked ? 3 : 0, y: unlocked ? 3 : 0)
                    .opacity(unlocked ? 1 : 0.6)
                    .rotationEffect(.degrees(unlocked ? -1 : 0))
                    .accessibilityLabel("\(a.name): \(unlocked ? "unlocked" : "locked"). \(a.desc)")
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .brutalCard()
    }

    private var settingsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Sticker(text: "API ENDPOINT", fill: Palette.cyan)
            Text("Default talks straight to the Rift API. Override only if you front it with your own proxy (e.g. https://…/rift).")
                .font(.caption.weight(.semibold)).foregroundColor(Palette.muted)
            TextField(RiftClient.defaultBaseURL, text: $endpoint)
                .font(.mono(13, weight: .semibold))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .padding(12)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Palette.ink, lineWidth: 3))
            HStack(spacing: 10) {
                Button("Save endpoint") {
                    let trimmed = endpoint.trimmingCharacters(in: .whitespaces)
                    UserDefaults.standard.set(trimmed.isEmpty ? nil : trimmed, forKey: RiftClient.baseURLKey)
                    savedNote = true
                }
                .buttonStyle(.brutal(fill: Palette.lime))
                if savedNote {
                    Text("Saved ✓").font(.body.weight(.bold))
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .brutalCard()
    }

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("SWAPPER ★ BUILT ON RIFT — 0 ADDED FEES ★ YOUR KEYS, YOUR COINS")
                .font(.display(12))
            Text("Swapper is a native front-end for the Rift Router API. Orders execute inside Rift's TEE execution engine across its integrated venues. Always confirm addresses before sending deposits — on-chain transfers cannot be reversed. XP and achievements are cosmetic and stored only on this phone.")
                .font(.caption.weight(.semibold))
                .foregroundColor(Palette.muted)
            Text("Deposits in this native build are guided: you send from your own wallet app (MetaMask, Phantom, an exchange…) to the order's deposit address, and Swapper tracks it. In-app signing (WalletConnect/Reown) is the next integration step — see README.")
                .font(.caption.weight(.semibold))
                .foregroundColor(Palette.muted)
            Button("Reset all progress") { confirmReset = true }
                .buttonStyle(.brutal(fill: Palette.red, foreground: .white))
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .brutalCard()
    }
}
