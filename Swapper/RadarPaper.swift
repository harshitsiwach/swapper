import SwiftUI

// Store a virtual cost and exact quantity, never a price or a reusable quote.
struct RadarPosition: Codable, Equatable, Identifiable {
    let mint, program, symbol, units: String
    let decimals, size: Int
    let opened: Date
    var id: String { mint }

    var valid: Bool {
        guard Radar.mint(mint), Radar.programs[program] != nil, symbol.intelLabel(limit: 18) == symbol,
              (0...18).contains(decimals), Radar.sizes.contains(size), units.utf8.count <= 20,
              let amount = UInt64(units), amount > 0, String(amount) == units else { return false }
        return (1...253_402_300_799).contains(opened.timeIntervalSince1970)
    }

    init?(_ token: RadarToken, preview: RadarExit, now: Date = Date()) {
        guard !token.flagged, !token.stale(now), preview.mint == token.id,
              now >= preview.checked, now < preview.expires, preview.expires.timeIntervalSince(preview.checked) <= 30
        else { return nil }
        mint = token.id
        program = token.program
        symbol = token.symbol
        decimals = token.decimals
        size = preview.size
        units = preview.units
        opened = now
        guard valid else { return nil }
    }
}

@MainActor
final class RadarPaperBook: ObservableObject {
    static let key = Radar.key + ".paper"
    @Published private(set) var entries: [RadarPosition]?
    @Published private(set) var error = ""
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        entries = Self.read(defaults)
    }

    private static func read(_ defaults: UserDefaults) -> [RadarPosition]? {
        guard let raw = defaults.object(forKey: key) else { return [] }
        guard let data = raw as? Data, data.count <= 16384,
              let list = try? JSONDecoder().decode([RadarPosition].self, from: data),
              Radar.valid(list.map(\.mint)), list.allSatisfy(\.valid) else { return nil }
        return list
    }

    func track(_ token: RadarToken, preview: RadarExit) {
        guard let entries, let position = RadarPosition(token, preview: preview) else {
            error = "Check the round trip again before recording."
            return
        }
        save([position] + entries)
    }

    func remove(_ entry: RadarPosition) {
        if let entries { save(entries.filter { $0 != entry }) }
    }

    func resetUnreadable() {
        if entries == nil { save([]) }
    }

    private func save(_ list: [RadarPosition]) {
        guard Self.read(defaults) == entries, Radar.valid(list.map(\.mint)), list.allSatisfy(\.valid),
              let data = try? JSONEncoder().encode(list) else {
            error = "Paper positions changed. Reopen Radar to try again."
            return
        }
        defaults.set(data, forKey: Self.key)
        entries = Self.read(defaults)
        error = entries == list ? "" : "Could not save. Check device storage."
    }
}

struct TrackRadarEntry: View {
    @EnvironmentObject private var book: RadarPaperBook
    let token: RadarToken
    let preview: RadarExit

    var body: some View {
        if let entries = book.entries {
            if entries.contains(where: { $0.mint == token.id }) {
                Text("Tracked on paper. Open Paper to recheck this exit.").font(.manrope(15, bold: true))
                    .accessibilityIdentifier("radar-tracked")
            } else if entries.count >= Radar.limit {
                RadarNote("Paper is full. Remove a position to add another.")
            } else {
                RadarNote("Save this quantity and virtual cost on this device. No purchase or wallet.")
                Button("Track on paper") { book.track(token, preview: preview) }
                    .buttonStyle(BrutalButtonStyle()).accessibilityIdentifier("radar-track")
                if !book.error.isEmpty { Text(book.error).foregroundStyle(Palette.danger) }
            }
        } else { RadarNote("Open Paper to check local storage.") }
    }
}

struct RadarPaperList: View {
    @EnvironmentObject private var book: RadarPaperBook
    @State private var reset = false
    let active: Bool

    var body: some View {
        Text("Paper exit watch").font(.display(21)).accessibilityAddTraits(.isHeader)
        RadarNote("Virtual entries stay on this device. Each check sends the mint to Solana and the mint and original quantity to Jupiter. No wallet or trades.")
        if !book.error.isEmpty { Text(book.error).foregroundStyle(Palette.danger) }
        if let entries = book.entries {
            if entries.isEmpty { Text("Open a token, check its round trip, then choose Track on paper.") }
            ForEach(entries) { entry in
                RadarPaperRow(entry: entry, active: active) { book.remove(entry) }
            }
        } else {
            Text("Could not read your paper positions.").foregroundStyle(Palette.danger)
            Button("Reset paper positions") { reset = true }.frame(minHeight: 44)
                .confirmationDialog("Remove unreadable paper entries? Saved mints stay.", isPresented: $reset, titleVisibility: .visible) {
                    Button("Reset", role: .destructive) { book.resetUnreadable() }
                }
        }
        RadarNote("Jupiter Swap V2 (Ultra). Estimates exclude slippage, network fees and rent. A quote does not guarantee a sale.")
    }
}

private struct RadarPaperRow: View {
    let entry: RadarPosition
    let active: Bool
    let remove: () -> Void
    @State private var confirming = false
    @State private var checking = false
    @State private var result: RadarExit?
    @State private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(verbatim: entry.symbol).font(.display(19))
                Spacer()
                Text("\(entry.size) virtual USDC").font(.manrope(15, bold: true))
            }
            RadarNote("\(Amounts.fromUnits(entry.units, decimals: entry.decimals)) \(entry.symbol) at entry / \(entry.opened.formatted())")
            Text(verbatim: entry.mint).font(.mono(12)).textSelection(.enabled)
                .accessibilityLabel("Mint: \(entry.mint)")
            if !active { RadarNote("Reconnect to check an exit.") }
            if !error.isEmpty { Text(error).foregroundStyle(Palette.warning) }
            if let result {
                TimelineView(.periodic(from: .now, by: 1)) { clock in
                    VStack(alignment: .leading, spacing: 6) {
                        if clock.date >= result.expires || clock.date < result.checked {
                            RadarNote("Estimate expired. Check again.")
                        } else {
                            RadarNote("Estimated exit")
                            Text("\(result.returned) USDC").font(.display(26)).accessibilityIdentifier("radar-paper-return")
                            Text("From entry: \(result.difference) USDC (\(result.change))").font(.display(16))
                            RadarNote("\(result.routes) / Checked \(result.checked.formatted(date: .omitted, time: .standard)) / Expires \(result.expires.formatted(date: .omitted, time: .standard))")
                        }
                    }
                }
            }
            HStack {
                Button(checking ? "Checking exit..." : "Check paper exit") {
                    result = nil
                    error = ""
                    checking = true
                }.buttonStyle(BrutalButtonStyle(fill: Palette.gold, foreground: Palette.black, horizontalPadding: 12))
                    .disabled(checking || !active).accessibilityIdentifier("radar-paper-check")
                Spacer()
                Button("Remove") { confirming = true }.frame(minHeight: 44)
                    .confirmationDialog("Remove this paper position? This does not sell anything.", isPresented: $confirming, titleVisibility: .visible) {
                        Button("Remove position", role: .destructive, action: remove)
                    }
            }
        }.padding(14).monospacedDigit().background(Palette.receive, in: RoundedRectangle(cornerRadius: 16))
        .task(id: checking) {
            guard active, checking else { return }
            do {
                let next = try await RadarClient.shared.paperExit(entry)
                guard !Task.isCancelled else { return }
                result = next
            } catch let issue {
                guard !Task.isCancelled else { return }
                error = ((issue as? RadarError) ?? .paper).message
            }
            checking = false
        }
    }
}
