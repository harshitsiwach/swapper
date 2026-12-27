import SwiftUI

struct SwappyMemoryView: View {
    let original: SwappyMemory?
    @Environment(\.dismiss) private var dismiss
    @State private var draft: SwappyMemory
    @State private var reset = false
    @State private var issue = false

    init(original: SwappyMemory?) {
        self.original = original
        _draft = State(initialValue: original ?? SwappyMemory())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Image("SwappyHello").resizable().scaledToFit().frame(width: 85).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 6) {
                            Sticker(text: original == nil ? "OFF" : "ON DEVICE", fill: Palette.mint)
                            Text("Your Swappy").font(.display(24))
                        }
                    }
                    Text("Save your markets, briefing style and completed practice checks on this device. No prompts, addresses, balances or trading permissions.")
                    Text("Favorite markets").font(.display(19))
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 12) {
                        ForEach(PulseQuery.supported) { asset in
                            let picked = draft.favorites.contains(asset.id)
                            Button {
                                if picked { draft.favorites.removeAll { $0 == asset.id } }
                                else { draft.favorites.append(asset.id) }
                            } label: {
                                VStack(spacing: 5) {
                                    TokenBadge(asset: asset, size: 28).accessibilityHidden(true)
                                    Text(asset.ticker).font(.display(15))
                                }.frame(maxWidth: .infinity, minHeight: 70)
                                    .brutalCard(fill: picked ? Palette.yellow : Palette.surface, radius: 16, shadow: 2)
                            }.accessibilityAddTraits(picked ? .isSelected : [])
                                .accessibilityIdentifier("memory-\(asset.ticker)")
                        }
                    }
                    Text(draft.valid ? draft.assets.map(\.ticker).joined(separator: " / ") : "Choose at least one market.")
                        .font(.mono(13)).foregroundStyle(draft.valid ? Palette.muted : Palette.danger)
                    Text("Briefing style").font(.display(19))
                    BoardChoices(labels: ["Guided", "Quick"], selected: draft.guided ? 0 : 1) { draft.guided = $0 == 0 }
                    Text(draft.guided ? "Include a short lesson on risk." : "Focus on the numbers and headlines.").font(.subheadline)
                    Label("\(draft.learned.count) of 3 practice checks complete", systemImage: "graduationcap.fill")
                        .font(.headline).padding().frame(maxWidth: .infinity, alignment: .leading)
                        .brutalCard(fill: Palette.mint, shadow: 2)
                    if issue { Text("Couldn't save. Close and try again.").foregroundStyle(Palette.danger) }
                    ActionButton(title: original == nil ? "Enable memory" : "Save changes", symbol: "checkmark") {
                        guard original == SwappyMemory.read(), SwappyMemory.save(draft) else { issue = true; return }
                        dismiss()
                    }.disabled(!draft.valid).opacity(draft.valid ? 1 : 0.5).accessibilityIdentifier("memory-save")
                    if original != nil {
                        Button("Turn off and erase memory") { reset = true }
                            .frame(maxWidth: .infinity, minHeight: 46).foregroundStyle(Palette.danger)
                            .accessibilityIdentifier("memory-forget")
                    }
                }.padding(20).frame(maxWidth: 560)
            }
            .background(Palette.cream).navigationTitle("Swappy Memory").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.accessibilityIdentifier("memory-cancel")
                }
            }
            .confirmationDialog("Erase preferences and practice progress? Your boards and paper trades will stay.",
                                isPresented: $reset, titleVisibility: .visible) {
                Button("Erase memory", role: .destructive) {
                    if SwappyMemory.save(nil) { dismiss() } else { issue = true }
                }
            }
        }.foregroundStyle(Palette.ink).tint(Palette.ink).buttonStyle(.plain)
            .presentationBackground(Palette.cream).presentationDragIndicator(.visible)
    }
}
