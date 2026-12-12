import SwiftUI

// App shell: brutalist header with XP HUD, three tabs (Swap / Quests / Awards),
// toast stack, delivered celebration overlay, and the central polling loop.

struct ContentView: View {
    @EnvironmentObject var store: GameStore
    @EnvironmentObject var viewModel: SwapViewModel

    @State private var tab: Int = 0
    @State private var depositLocalId: String?

    var body: some View {
        VStack(spacing: 0) {
            header
            TabView(selection: $tab) {
                NavigationStack {
                    SwapView(viewModel: viewModel) { localId in
                        depositLocalId = localId
                    }
                }
                .tabItem {
                    Label("Swap", systemImage: "arrow.left.arrow.right")
                }
                .tag(0)

                NavigationStack {
                    QuestView(viewModel: viewModel) { localId in
                        depositLocalId = localId
                    }
                }
                .tabItem {
                    Label("Quests", systemImage: "map.fill")
                }
                .tag(1)

                NavigationStack {
                    AwardsView(viewModel: viewModel)
                }
                .tabItem {
                    Label("Awards", systemImage: "star.fill")
                }
                .tag(2)
            }
            .tint(Palette.pink)
        }
        .background(Palette.cream)
        .overlay(alignment: .top) { toastStack }
        .overlay { celebrationOverlay }
        .task {
            // Central polling loop: sequential, rate-limit friendly (the
            // RiftClient throttle spaces requests at ~1/s keyless).
            while !Task.isCancelled {
                await viewModel.pollActiveOrders()
                viewModel.checkAchievements()
                do {
                    try await Task.sleep(nanoseconds: 9_000_000_000)
                } catch {
                    return
                }
            }
        }
        .onAppear { viewModel.checkAchievements() }
        .sheet(item: depositBinding) { wrapper in
            DepositView(viewModel: viewModel, localId: wrapper.id)
                .presentationDetents([.large])
        }
    }

    private var depositBinding: Binding<IdentifiableID?> {
        Binding(
            get: { depositLocalId.map(IdentifiableID.init) },
            set: { depositLocalId = $0?.id }
        )
    }

    private var header: some View {
        VStack(spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Text("SWAPPER")
                    .font(.display(24))
                    .foregroundColor(Palette.yellow)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Palette.ink)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Palette.ink, lineWidth: 3))
                    .shadow(color: Palette.pink, radius: 0, x: 4, y: 4)
                    .rotationEffect(.degrees(-2))
                Spacer()
            }
            XpHud(store: store)
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(Palette.cream)
    }

    private var toastStack: some View {
        VStack(spacing: 10) {
            ForEach(viewModel.toasts) { toast in
                HStack(alignment: .top, spacing: 10) {
                    Text(toast.message)
                        .font(.body.weight(.bold))
                        .foregroundColor(Palette.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        viewModel.dismissToast(toast)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .black))
                            .foregroundColor(Palette.ink)
                    }
                    .accessibilityLabel("Dismiss")
                }
                .padding(12)
                .background(backgroundColor(for: toast.type))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.ink, lineWidth: 3))
                .shadow(color: Palette.ink, radius: 0, x: 4, y: 4)
                .rotationEffect(.degrees(-1))
                .transition(.move(edge: .top).combined(with: .opacity))
                .onTapGesture { viewModel.dismissToast(toast) }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: viewModel.toasts.count)
    }

    private func backgroundColor(for type: Toast.ToastType) -> Color {
        switch type {
        case .success: return Palette.lime
        case .error: return Color(hex: 0xFFD9D9)
        case .info: return Palette.cyan
        }
    }

    @ViewBuilder
    private var celebrationOverlay: some View {
        if viewModel.celebration {
            ZStack {
                Color.ink.opacity(0.25).ignoresSafeArea()
                VStack(spacing: 8) {
                    Text("★ ★ ★").font(.system(size: 34, weight: .black)).foregroundColor(Palette.yellow)
                    Text("DELIVERED!")
                        .font(.display(34))
                        .foregroundColor(Palette.ink)
                        .padding(.horizontal, 20).padding(.vertical, 10)
                        .background(Palette.lime)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Palette.ink, lineWidth: 3))
                        .shadow(color: Palette.ink, radius: 0, x: 6, y: 6)
                    Text("Quest complete. XP banked.")
                        .font(.body.weight(.bold)).foregroundColor(Palette.ink)
                }
                .scaleEffect(viewModel.celebration ? 1 : 0.7)
                .transition(.scale.combined(with: .opacity))
            }
            .animation(.spring(response: 0.45, dampingFraction: 0.65), value: viewModel.celebration)
            .allowsHitTesting(false)
        }
    }
}

private struct IdentifiableID: Identifiable {
    let id: String
}
