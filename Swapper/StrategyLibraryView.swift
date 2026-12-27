import SwiftUI

struct StrategyLibraryView: View {
    @EnvironmentObject private var library: StrategyLibrary
    @State var showCopies: Bool
    @State private var removing: PracticeStrategy?
    @State private var failed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image("SwappyReady").resizable().scaledToFit().frame(width: 70).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(showCopies ? "Your strategies" : "Try a strategy").font(.display(24)).accessibilityAddTraits(.isHeader)
                        Text(showCopies ? "Choose a saved plan to edit or replay it on this iPhone."
                             : "Pick a Swapper plan to test with $10,000 in virtual cash. No real trades.")
                            .font(.subheadline.weight(.medium))
                    }
                }
                SwappyTabs(labels: ["Explore", "My copies"], selected: showCopies ? 1 : 0, prefix: "library") {
                    showCopies = $0 == 1
                }
                if !showCopies {
                    ForEach(PracticeStrategy.examples) { plan in card(plan, saved: false) }
                } else if let copies = library.copies {
                    if !copies.isEmpty { AgentLink() }
                    if copies.isEmpty {
                        Text("No copies yet").font(.display(21))
                        Text("Open a plan and tap Copy strategy to save its rules on this iPhone.")
                        ActionButton(title: "Explore strategies") { showCopies = false }
                    }
                    ForEach(copies) { plan in card(plan, saved: true) }
                } else {
                    Text("Couldn't read your copies. You can still explore plans without changing your saved data.")
                        .foregroundStyle(Palette.danger)
                }
                Label("Got a strategy code? Paste it into Ask Swappy to preview the plan.", systemImage: "doc.on.clipboard")
                    .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
            }.padding(20).frame(maxWidth: 580).frame(maxWidth: .infinity)
        }
        .background(Palette.cream).navigationTitle("Strategy library").navigationBarTitleDisplayMode(.inline)
        .alert("Remove this copy?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { item in
            Button("Remove", role: .destructive) { failed = !library.remove(item) }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text("\(item.query.rule.name) / \(item.summary). This removes its performance record, not your paper portfolio.")
        }
        .alert("Couldn't remove this copy", isPresented: $failed) {
            Button("OK") {}
        } message: { Text("Reopen the library and try again.") }
    }

    private func card(_ plan: PracticeStrategy, saved: Bool) -> some View {
        let query = plan.query
        return HStack(spacing: 8) {
            NavigationLink {
                StrategyEditor(initial: query, original: saved ? plan : nil)
            } label: {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        TokenBadge(asset: query.asset, size: 38).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(query.rule.name).font(.display(19))
                            Text(plan.summary).font(.mono(13)).foregroundStyle(Palette.muted)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.right").font(.headline).frame(width: 32, height: 32)
                            .brutalCard(fill: Palette.yellow, radius: 16, shadow: 2).accessibilityHidden(true)
                    }
                    Text(query.rule.explanation).font(.subheadline.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                }.multilineTextAlignment(.leading).padding(15).contentShape(Rectangle())
            }
            .accessibilityIdentifier(saved ? "strategy-copy-\(plan.code)" : "strategy-\(query.asset.ticker)")
            if saved {
                Button { removing = plan } label: {
                    Image(systemName: "trash").frame(width: 44, height: 44).foregroundStyle(Palette.danger)
                }
                .accessibilityLabel("Remove \(query.rule.name) for \(query.asset.ticker)")
                .accessibilityIdentifier("strategy-remove-\(plan.code)")
            }
        }.brutalCard(fill: Palette.surface, radius: 20, shadow: 4)
    }
}

struct StrategyActions: View {
    @EnvironmentObject private var library: StrategyLibrary
    let plan: PracticeStrategy
    @State var original: PracticeStrategy?
    @State private var failed = false
    @State private var seed: String?

    var body: some View {
        HStack(spacing: 12) {
            if let copies = library.copies {
                if let original, original != plan, copies.contains(plan) {
                    Text("Another copy already has these settings. Your original is unchanged.")
                        .font(.subheadline.weight(.medium))
                } else if copies.contains(plan) {
                    Label("Saved in My copies", systemImage: "checkmark.circle.fill")
                        .font(.headline).accessibilityIdentifier("strategy-saved")
                } else if original == nil && copies.count >= StrategyLibrary.limit {
                    Text("Remove a saved copy to make space.").font(.subheadline)
                } else {
                    Button {
                        if library.save(plan, replacing: original) {
                            original = plan
                            seed = plan.code
                        }
                        else { failed = true }
                    } label: {
                        Text(original == nil ? "Copy strategy" : "Save changes").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.brutal(fill: Palette.yellow)).accessibilityIdentifier("strategy-save")
                    .accessibilityHint("Saves these settings on this iPhone. No trades are placed.")
                }
            } else {
                Text("Can't read saved strategies. Preview only.").font(.subheadline)
            }
            Spacer(minLength: 0)
            ShareLink(item: plan.code) {
                Label("Share code", systemImage: "square.and.arrow.up")
                    .font(.subheadline.bold()).frame(minHeight: 44)
            }.accessibilityHint("Only the simulation settings are shared.").accessibilityIdentifier("strategy-share")
        }
        .alert("Couldn't save this strategy", isPresented: $failed) {
            Button("OK") {}
        } message: { Text("Reopen the library and check your copies before trying again.") }
        if library.copies?.contains(plan) == true {
            AgentLink().task(id: seed) {
                guard let seed, seed == plan.code else { return }
                _ = await library.refresh(only: seed)
                if !Task.isCancelled { self.seed = nil }
            }
        } else if original != nil {
            Text("Saving changes starts a new performance record.").font(.footnote.bold())
        } else {
            Text("Track from the time you copy. No trades or wallet access.").font(.footnote)
        }
    }
}

private struct AgentLink: View {
    var body: some View {
        NavigationLink { AgentDashboard() } label: {
            Label("Agent dashboard", systemImage: "chart.bar.fill").frame(maxWidth: .infinity)
        }.buttonStyle(.brutal(fill: Palette.cyan)).accessibilityIdentifier("strategy-agents")
    }
}
