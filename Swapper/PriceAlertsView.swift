import SwiftUI
import UserNotifications

struct PriceAlertsView: View {
    @EnvironmentObject private var store: GameStore
    @EnvironmentObject private var market: MarketStore
    @EnvironmentObject private var remote: RemoteUpdates
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scene
    @Environment(\.locale) private var locale
    @State private var selected: MarketPair
    @State private var target = ""
    @State private var direction = PriceAlert.Direction.above
    @State private var permission: UNAuthorizationStatus?
    @State private var message: String?
    @FocusState private var typing: Bool
    let swap: (SwapPair) -> Void

    init(initial: MarketPair, swap: @escaping (SwapPair) -> Void) {
        _selected = State(initialValue: initial)
        self.swap = swap
    }

    private var saved: [MarketPair] {
        store.savedPairs.map { MarketPair(fromId: $0.fromId, toId: $0.toId) }.filter(\.supported)
    }

    private var alert: PriceAlert? {
        guard let value = Amounts.canonical(target), MarketSnapshot.scaled(value) != nil else { return nil }
        return PriceAlert(id: UUID(), pair: selected, direction: direction, target: value)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    editor
                    permissions
                    if remote.available { serverUpdates }
                    if !market.alerts.isEmpty {
                        Sticker(text: "MY ALERTS", fill: Palette.cyan)
                        ForEach(market.alerts) { item in alertRow(item) }
                    }
                    Text("Coinbase reference prices, not Rift quotes. Swapper checks about once a minute while open. Background checks depend on iOS and can miss price moves. Alerts never place orders.")
                        .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
                }.padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Palette.cream)
            .navigationTitle("Price alerts").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .tint(Palette.ink)
        .task(id: scene) { permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus }
        .onChange(of: selected) { _, _ in target = ""; message = nil }
    }

    private var serverUpdates: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Check while closed", isOn: Binding(get: { remote.pricesEnabled }, set: remote.setPrices))
                .font(.headline).frame(minHeight: 44)
                .disabled(!remote.pricesEnabled && permission != .authorized && permission != .provisional)
            Text("Sends up to 64 active targets and a push token to Swapper's server. It checks about every 30 seconds for 30 days after your last sync. No wallet details are sent.")
                .font(.footnote).foregroundStyle(Palette.muted)
            if let status = remote.priceStatus {
                HStack {
                    Text(status).font(.footnote.bold())
                    Spacer()
                    Button("Sync") { remote.resume() }.font(.headline).frame(minWidth: 48, minHeight: 44)
                }
            }
        }.padding(16).brutalCard(fill: .white, shadow: 3)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 14) {
            Menu {
                Section("USD markets") {
                    ForEach(MarketPair.usdMarkets) { asset in
                        let pair = MarketPair(fromId: asset.id, toId: nil)
                        Button(pair.label) { selected = pair }
                    }
                }
                Section("Saved pairs") {
                    ForEach(saved) { pair in
                        Button("\(pair.label) · \(networkLabel(pair))") { selected = pair }
                    }
                }
            } label: {
                HStack {
                    TokenBadge(asset: selected.base, size: 38).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(selected.label).font(.display(21))
                        if selected.toId != nil { Text(networkLabel(selected)).font(.caption.bold()) }
                    }
                    Spacer()
                    Image(systemName: "chevron.down").font(.headline)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityIdentifier("alert-market")
            if let rate = market.snapshot?.rate(selected), !market.failed {
                Text("1 \(selected.base?.ticker ?? "") ≈ \(rate.display) \(selected.counter?.ticker ?? "USD")")
                    .font(.mono(14)).accessibilityIdentifier("market-rate")
            } else if market.loading {
                ProgressView("Checking price...")
            } else {
                Button("Price unavailable. Retry") { Task { await market.refresh(force: true) } }
                    .foregroundStyle(Palette.danger).frame(minHeight: 44)
            }
            Picker("Target direction", selection: $direction) {
                ForEach(PriceAlert.Direction.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            HStack {
                TextField("Target price", text: $target)
                    .keyboardType(.decimalPad).focused($typing)
                    .font(.display(23)).accessibilityIdentifier("alert-target")
                    .onChange(of: target) { _, value in
                        if locale.decimalSeparator == "," { target = value.replacingOccurrences(of: ",", with: ".") }
                    }
                if typing {
                    Button("Done") { typing = false }.font(.headline).frame(minWidth: 48, minHeight: 44)
                } else {
                    Text(selected.counter?.ticker ?? "USD").font(.mono(14))
                }
            }.brutalField()
            if !target.isEmpty && alert == nil {
                Text("Enter a positive price with up to 18 decimals.").foregroundStyle(Palette.danger).font(.footnote.bold())
            }
            ActionButton(title: "Set one-time alert", symbol: "bell.fill") {
                guard let alert else { return }
                typing = false
                if market.add(alert) {
                    target = ""
                    message = "Saved. Checks start with the next price update."
                } else { message = "You're already watching that target." }
            }
            .disabled(alert == nil || market.failed || market.snapshot?.rate(selected) == nil)
            .accessibilityIdentifier("save-alert")
            if let message { Text(message).font(.footnote.bold()) }
            Text("Save a pair on Swap to watch its rate here. Only distinct, supported currencies are available.")
                .font(.footnote).foregroundStyle(Palette.muted)
        }.padding(16).brutalCard(fill: .white, radius: 22, shadow: 4)
    }

    @ViewBuilder private var permissions: some View {
        if permission == .denied {
            Button("Notifications off · Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }.buttonStyle(.brutal(fill: Palette.pink))
        } else if permission == .notDetermined {
            Button {
                Task {
                    let center = UNUserNotificationCenter.current()
                    do { _ = try await center.requestAuthorization(options: [.alert, .sound]) }
                    catch { message = "Could not enable notifications. Try again." }
                    permission = await center.notificationSettings().authorizationStatus
                }
            } label: {
                Label("Enable iPhone notifications", systemImage: "bell.badge")
            }.buttonStyle(.brutal(fill: Palette.mint))
        }
    }

    private func alertRow(_ item: PriceAlert) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.summary).font(.headline)
                if item.pair.toId != nil { Text(networkLabel(item.pair)).font(.caption) }
                if let time = item.triggeredAt {
                    Text("Reached · \(time.formatted())").font(.footnote.bold())
                } else {
                    Text("Watching").font(.footnote.bold())
                }
                if let to = item.pair.toId {
                    Button("Open pair") {
                        dismiss()
                        swap(SwapPair(fromId: item.pair.fromId, toId: to))
                    }.font(.subheadline.bold()).frame(minHeight: 44)
                }
            }
            Spacer(minLength: 0)
            Button { market.remove(item); message = nil } label: {
                Image(systemName: "trash").frame(width: 44, height: 44)
            }.accessibilityLabel("Remove \(item.summary)")
        }.padding(14).brutalCard(fill: item.triggeredAt == nil ? .white : Palette.mint, shadow: 3)
    }

    private func networkLabel(_ pair: MarketPair) -> String {
        "\(pair.base?.chainMeta.name ?? "") → \(pair.counter?.chainMeta.name ?? "")"
    }
}
