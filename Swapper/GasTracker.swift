import SwiftUI
import UserNotifications

struct FeeNetwork: Identifiable, Hashable {
    let id: String
    var name: String { AssetRegistry.chain(id: id).name }
    var unit: String {
        switch id {
        case "bitcoin": return "sat/vB"
        case "solana": return "micro-lamports/CU"
        default: return "gwei"
        }
    }
    private var places: Int { EVMNetwork.all[id] == nil ? 0 : 9 }
    func text(_ raw: UInt64) -> String { Amounts.fromUnits(String(raw), decimals: places) }
    func threshold(_ text: String) -> UInt64? {
        guard let units = try? Amounts.baseUnitsString(text, decimals: places) else { return nil }
        return UInt64(units)
    }
    static let all = (["ethereum", "base", "arbitrum", "bitcoin", "solana"] +
        EVMNetwork.all.keys.filter { !["ethereum", "base", "arbitrum"].contains($0) }.sorted()).map(Self.init)
}

@MainActor
final class GasTracker: ObservableObject {
    struct Watch: Codable {
        let id: UUID
        let limit: UInt64
        var hit: UInt64?
    }
    struct Sample {
        let value: UInt64
        let time: Date
    }
    @Published private(set) var watches: [String: Watch]
    @Published private(set) var samples: [String: Sample] = [:]
    @Published private(set) var loading = Set<String>()
    @Published private(set) var lastHit: String?
    private let defaults: UserDefaults
    private let key = "swapper.gas.v1"
    var active: [FeeNetwork] { FeeNetwork.all.filter { watches[$0.id].map { $0.hit == nil } == true } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        watches = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([String: Watch].self, from: $0) } ?? [:]
    }

    func set(_ network: FeeNetwork, limit: UInt64?) {
        watches[network.id] = limit.map { Watch(id: UUID(), limit: $0) }
        save()
    }

    func clear() {
        watches = [:]
        lastHit = nil
        save()
    }

    private func save() { defaults.set(try? JSONEncoder().encode(watches), forKey: key) }

    func record(_ value: UInt64, network: FeeNetwork, watchID: UUID?) -> String? {
        samples[network.id] = Sample(value: value, time: Date())
        guard let current = watches[network.id], watchID == current.id, current.hit == nil,
              value <= current.limit else { return nil }
        watches[network.id]?.hit = value
        save()
        return "\(network.name) is at \(network.text(value)) \(network.unit)"
    }

    func refresh(_ networks: [FeeNetwork], background: Bool = false) async {
        await withTaskGroup(of: Void.self) { group in
            for network in networks {
                group.addTask { await self.load(network, background: background) }
            }
        }
    }

    private func load(_ network: FeeNetwork, background: Bool) async {
        guard loading.insert(network.id).inserted else { return }
        defer { loading.remove(network.id) }
        let id = watches[network.id]?.id
        do {
            let value = try await ChainRPC.feeRate(network.id)
            try Task.checkCancellation()
            guard let message = record(value, network: network, watchID: id), let id else { return }
            if !background { lastHit = message; return }
            let content = UNMutableNotificationContent()
            content.title = "Fee target reached"
            content.body = message
            content.sound = .default
            try? await UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: id.uuidString, content: content, trigger: nil))
        } catch {
            if !Task.isCancelled { samples[network.id] = nil }
        }
    }
}

struct GasView: View {
    @EnvironmentObject private var gas: GasTracker
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @State private var selected: FeeNetwork?
    @State private var input = ""
    @State private var permission: String?
    private let initial: FeeNetwork?
    private var networks: [FeeNetwork] { initial.map { [$0] } ?? FeeNetwork.all }

    init(initial: FeeNetwork? = nil, target: String = "") {
        self.initial = initial
        _selected = State(initialValue: initial)
        _input = State(initialValue: target)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(initial == nil ? "Tap a network to set a one-time alert at or below your target." :
                            "Review this one-time target. Nothing is saved until you confirm.")
                        .font(.headline)
                    Text("Rates, not total fees. EVM gas per unit, Bitcoin ~30 min rate, Solana median recent priority fee per compute unit.")
                        .font(.footnote).foregroundStyle(Palette.muted)
                    ForEach(networks) { network in
                        VStack(alignment: .leading, spacing: 8) {
                            Button {
                                selected = selected == network ? nil : network
                                input = gas.watches[network.id].map { network.text($0.limit) } ?? ""
                            } label: {
                                HStack {
                                    NetworkBadge(chainId: network.id, size: 30)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(network.name).font(.display(18))
                                        if let sample = gas.samples[network.id] {
                                            Text("\(network.text(sample.value)) \(network.unit)").font(.mono(13))
                                            Text(sample.time, style: .time).font(.caption).foregroundStyle(Palette.muted)
                                        } else {
                                            Text(gas.loading.contains(network.id) ? "Checking..." : "Unavailable").font(.footnote)
                                        }
                                    }
                                    Spacer()
                                    Image(systemName: gas.watches[network.id] == nil ? "bell.badge" : "bell.fill")
                                }.frame(minHeight: 44).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityIdentifier("gas-\(network.id)")
                            if let watch = gas.watches[network.id] {
                                Text(watch.hit.map { "Reached at \(network.text($0)) \(network.unit)" }
                                    ?? "Alert at ≤ \(network.text(watch.limit)) \(network.unit)").font(.footnote.bold())
                            }
                            if selected == network {
                                TextField("Target in \(network.unit)", text: $input)
                                    .keyboardType(.decimalPad).brutalField().accessibilityIdentifier("gas-limit")
                                let limit = network.threshold(input.replacingOccurrences(of: ",", with: "."))
                                if !input.isEmpty && limit == nil { Text("Enter a positive rate in \(network.unit).").font(.footnote) }
                                if let limit, let sample = gas.samples[network.id], sample.value <= limit,
                                   (0...90).contains(Date().timeIntervalSince(sample.time)) {
                                    Text("This rate already meets your target. The alert could fire on the next check.")
                                        .font(.footnote.bold()).foregroundStyle(Palette.danger)
                                        .accessibilityIdentifier("gas-already-met")
                                }
                                HStack {
                                    Button(gas.watches[network.id] == nil ? "Set alert" : "Replace alert") {
                                        guard let limit else { return }
                                        gas.set(network, limit: limit)
                                        selected = nil
                                        Task { await gas.refresh([network]) }
                                    }.buttonStyle(.brutal(fill: Palette.cyan)).disabled(limit == nil)
                                        .accessibilityIdentifier("save-gas-alert")
                                    if gas.watches[network.id] != nil {
                                        Button("Remove") { gas.set(network, limit: nil); selected = nil }.buttonStyle(.brutal())
                                    }
                                }
                            }
                        }.padding(14).brutalCard(fill: selected == network ? Palette.mint : Palette.surface, shadow: 3)
                    }
                    Text("Swapper checks every minute while open. iOS controls background checks, so brief drops can be missed.")
                        .font(.footnote)
                    Button("Enable notifications") {
                        Task {
                            let ok = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                            permission = ok == true ? "Notifications enabled." : "Allow notifications in iPhone Settings."
                        }
                    }.buttonStyle(.brutal(fill: Palette.yellow))
                    if let permission { Text(permission).font(.footnote) }
                }.padding(20)
            }
            .refreshable { await gas.refresh(networks) }
            .background(Palette.cream).navigationTitle(initial == nil ? "Gas tracker" : "Review gas alert").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .task(id: scene) {
                guard scene == .active else { return }
                while !Task.isCancelled {
                    await gas.refresh(networks)
                    do { try await Task.sleep(for: .seconds(60)) } catch { break }
                }
            }
        }.tint(Palette.ink)
    }
}
