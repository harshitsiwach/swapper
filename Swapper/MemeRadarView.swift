import Network
import SwiftUI

struct RadarNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(verbatim: text).font(.manrope(13)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
    }
}

private struct RadarChoices: View {
    let labels: [String]
    let selected: Int?
    let choose: (Int) -> Void

    var body: some View {
        HStack(spacing: 7) {
            ForEach(labels.indices, id: \.self) { index in
                let picked = selected == index
                Button { choose(index) } label: {
                    Text(labels[index]).multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(BrutalButtonStyle(fill: picked ? Palette.gold : Palette.surface,
                                              foreground: picked ? Palette.black : Palette.ink,
                                              horizontalPadding: 3, verticalPadding: 2, fontSize: 14))
                .accessibilityAddTraits(picked ? .isSelected : [])
            }
        }
    }
}

struct MemeRadarView: View {
    var trackingPaused = false

    private struct Request: Equatable {
        let feed: RadarFeed
        let attempt: Int
        let active: Bool
    }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @FocusState private var editing: Bool
    @State private var online: Bool?
    @State private var pins = Radar.saved()
    @StateObject private var paper = RadarPaperBook()
    @State private var storageError = ""
    @State private var reset = false
    @State private var term = ""
    @State private var invalid = false
    @State private var feed = RadarFeed.recent
    @State private var pump = false
    @State private var limit = 15
    @State private var attempt = 0
    @State private var rows: [RadarToken] = []
    @State private var loaded: Request?
    @State private var error = ""
    @State private var selected: RadarToken?

    private var titles: (Int?, String) {
        switch feed {
        case .recent: (0, "Newest pools")
        case .graduated: (1, "Graduated in 7d")
        case .older: (2, "Pools 30 days or older")
        case .trending: (3, "Trending over 1h")
        case .saved: (4, "Saved mints")
        case .paper: (5, "Paper exit watch")
        case .search: (nil, "Exact matches")
        }
    }

    private var watching: Bool {
        if case .saved = feed { return true }
        return false
    }

    private var request: Request {
        Request(feed: watching ? .saved(pins ?? []) : feed, attempt: attempt, active: online == true && scene == .active)
    }

    private var searching: Bool {
        guard case .search(let text) = feed else { return false }
        return loaded != request && Radar.query(term) == text
    }

    private func search() {
        guard request.active, !searching else { return }
        guard let query = Radar.query(term) else { invalid = true; editing = true; return }
        choose(.search(query), clearSearch: false)
        attempt += 1
    }

    private func choose(_ next: RadarFeed, clearSearch: Bool = true) {
        editing = false
        invalid = false
        if clearSearch { term = "" }
        if !next.discovery { pump = false }
        limit = 15
        feed = next
    }

    private func save(_ next: [String]) {
        guard Radar.valid(next), Radar.saved() == pins else {
            storageError = "Saved mints changed. Reopen Radar to try again."
            return
        }
        UserDefaults.standard.set(next, forKey: Radar.key)
        pins = Radar.saved()
        storageError = pins == next ? "" : "Could not save. Check device storage."
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 13) {
                        Image(systemName: "scope").font(.title).foregroundStyle(Palette.black)
                            .frame(width: 46, height: 46).background(Palette.gold, in: Circle()).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("SOLANA MAINNET / READ ONLY").font(.mono(12))
                            Text("High risk. Check the mint, not just the ticker. No live trading.").font(.manrope(15))
                        }
                    }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.receive, in: RoundedRectangle(cornerRadius: 16))
                    if trackingPaused { RadarNote("Order checks are paused. Return to Swap to resume tracking.") }
                    VStack(spacing: 8) {
                        RadarChoices(labels: ["New pools", "Graduated", "30d+ pools"], selected: titles.0) {
                            choose([.recent, .graduated, .older][$0])
                        }
                        RadarChoices(labels: ["Trending", "Saved (\(pins?.count ?? 0))", "Paper (\(paper.entries?.count ?? 0))"],
                                     selected: titles.0.map { $0 - 3 }) {
                            choose([.trending, .saved([]), .paper][$0])
                        }
                    }
                    if feed == .paper {
                        RadarPaperList(active: request.active).id(request.active)
                    } else {
                        searchForm
                        results
                        RadarNote("Pool age starts at the first reported pool, not token creation. A listing is not a safety check.")
                    }
                }.padding(18).frame(maxWidth: 580).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Palette.cream)
            .navigationTitle("Meme Radar").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close Radar").accessibilityIdentifier("radar-close")
                }
            }
            .navigationDestination(item: $selected) { token in
                RadarEvidence(token: token, pins: $pins, online: $online, storageError: $storageError, save: save)
            }
        }
        .environmentObject(paper)
        .foregroundStyle(Palette.ink).tint(Palette.ink).font(.manrope(16))
        .task {
            let monitor = NWPathMonitor()
            let (stream, changes) = AsyncStream.makeStream(of: Bool.self)
            monitor.pathUpdateHandler = { changes.yield($0.status == .satisfied) }
            monitor.start(queue: DispatchQueue(label: "swapper.radar.network"))
            defer { monitor.cancel() }
            for await value in stream { online = value }
        }
        .task(id: request) { await load(request) }
    }

    @ViewBuilder private var searchForm: some View {
        HStack {
            TextField("Ticker or full mint", text: $term).focused($editing).keyboardType(.asciiCapable)
                .autocorrectionDisabled().textInputAutocapitalization(.never).brutalField()
                .accessibilityLabel("Ticker or full Solana mint").accessibilityIdentifier("radar-search")
                .submitLabel(.search).onSubmit(search)
                .onChange(of: term) { _, _ in invalid = false }
            Button("Search", action: search).buttonStyle(BrutalButtonStyle(horizontalPadding: 11))
                .disabled(term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !request.active || searching)
        }
        if invalid { Text("Enter one ticker, a full mint or name: followed by a short name.").foregroundStyle(Palette.danger) }
        RadarNote("Use name: for an exact name. Jupiter receives searches and your mint IDs when you open Saved.")
        if pins == nil {
            Text("Could not read your saved mints.").foregroundStyle(Palette.danger)
            Button("Reset saved mints") { reset = true }.frame(minHeight: 44)
                .confirmationDialog("Remove this device's Radar list?", isPresented: $reset) {
                    Button("Reset", role: .destructive) { save([]) }
                }
        }
        if !storageError.isEmpty { Text(storageError).foregroundStyle(Palette.danger) }
    }

    private func load(_ key: Request) async {
        rows = []
        loaded = nil
        error = ""
        guard key.active, key.feed.path != nil else { return }
        do {
            let values = try await RadarClient.shared.load(key.feed)
            guard !Task.isCancelled, key == request else { return }
            rows = values
        } catch let issue {
            guard !Task.isCancelled, key == request else { return }
            error = ((issue as? RadarError) ?? .unavailable).message
        }
        loaded = key
    }

    @ViewBuilder private var results: some View {
        let empty = request.feed.path == nil
        let loading = !empty && request.active && loaded != request
        let matches = pump ? rows.filter { $0.launchpad == "pump.fun" } : rows
        HStack {
            Text(titles.1).font(.display(20)).accessibilityAddTraits(.isHeader)
            Spacer()
            if !empty {
                Button(error.isEmpty ? "Refresh" : "Retry") { attempt += 1 }
                    .font(.display(15)).frame(minWidth: 68, minHeight: 44).disabled(!request.active || loading)
            }
        }
        if feed.discovery {
            Toggle("Pump.fun only", isOn: $pump).font(.manrope(15, bold: true)).frame(minHeight: 44)
                .tint(Palette.positive).onChange(of: pump) { limit = 15 }
            if feed == .graduated || feed == .older {
                RadarNote("Among Jupiter's top 100 traded over 24h. Pool age and graduation are reported by Jupiter.")
            }
        }
        if empty {
            Text("Open a token and choose Save mint to follow it here.")
        } else if online == false {
            Text("Offline. Saved mints are still available. Reconnect for prices.")
        } else if loading || online == nil {
            RadarNote("Checking Jupiter...")
            VStack(spacing: 24) {
                ForEach(0..<3, id: \.self) { _ in
                    HStack {
                        Text("Token / Pool age").frame(maxWidth: .infinity, alignment: .leading)
                        Text("Liquidity").frame(width: 83, alignment: .trailing)
                        Text("1h move").frame(width: 76, alignment: .trailing)
                    }
                }
            }.padding(.vertical, 8).redacted(reason: .placeholder).accessibilityHidden(true)
        } else if !error.isEmpty {
            Text(error).foregroundStyle(Palette.danger)
        } else if request.active && matches.isEmpty && !watching {
            Text(pump ? "No Pump.fun matches. Turn off the filter or try another feed." : "No matches. Try another feed or a full mint.")
        } else if request.active, let first = matches.first {
            RadarNote("Checked \(first.checked.formatted(date: .omitted, time: .standard)) / \(matches.count) \(matches.count == 1 ? "result" : "results")")
            TimelineView(.periodic(from: .now, by: 10)) { clock in
                VStack(spacing: 0) {
                    HStack {
                        Text("Token / Pool age").frame(maxWidth: .infinity, alignment: .leading)
                        Text("Liquidity").frame(width: 83, alignment: .trailing)
                        Text("1h move").frame(width: 76, alignment: .trailing)
                    }.font(.manrope(13, bold: true)).foregroundStyle(Palette.muted).padding(.bottom, 10)
                    ForEach(matches.prefix(limit)) { token in
                        Divider()
                        Button { editing = false; selected = token } label: {
                            row(token, at: clock.date)
                        }.buttonStyle(.plain).accessibilityIdentifier("radar-row-\(token.id)")
                    }
                }
            }
            if matches.count > limit {
                Button("Show more tokens") { limit += 15 }.buttonStyle(BrutalButtonStyle())
            }
        }
        if watching, !loading, let pins {
            ForEach(pins.filter { id in !request.active || !rows.contains { $0.id == id } }, id: \.self) { id in
                VStack(alignment: .leading, spacing: 8) {
                    RadarNote("No current data")
                    Text(verbatim: id).font(.mono(13)).textSelection(.enabled)
                    Button("Remove") { save(pins.filter { $0 != id }) }.frame(minHeight: 44)
                        .accessibilityLabel("Remove \(id.prefix(5))...\(id.suffix(5))")
                }
            }
        }
    }

    private func row(_ token: RadarToken, at now: Date) -> some View {
        let fresh = !token.stale(now)
        return HStack {
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: token.symbol).font(.display(17))
                Text("\(token.id.prefix(5))...\(token.id.suffix(5)) / \(fresh ? RadarToken.age(of: token.pool, at: now) : "Unknown")").font(.mono(11))
                    .foregroundStyle(Palette.muted)
                if let launchpad = token.launchpad { RadarNote(launchpad) }
                if fresh, let date = token.graduated { RadarNote("Graduated \(RadarToken.age(of: date, at: now)) ago") }
                if !fresh { Text("Stale").foregroundStyle(Palette.warning) }
                if token.flagged { Text("Flagged").foregroundStyle(Palette.danger) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text((fresh ? token.liquidity : nil).map(IntelFigures.dollars) ?? "Unknown").frame(width: 83, alignment: .trailing)
            Text(Radar.percent(fresh ? token.move : nil)).frame(width: 76, alignment: .trailing)
                .foregroundStyle(direction(fresh ? token.move : nil))
        }.font(.manrope(14, bold: true)).monospacedDigit().padding(.vertical, 13).contentShape(Rectangle())
    }
}

private func direction(_ value: Decimal?) -> Color {
    guard let value, value != 0 else { return Palette.ink }
    return value > 0 ? Palette.positive : Palette.danger
}

private struct RadarEvidence: View {
    @Environment(\.scenePhase) private var scene
    @State var token: RadarToken
    @Binding var pins: [String]?
    @Binding var online: Bool?
    @Binding var storageError: String
    let save: ([String]) -> Void
    @State private var refreshing = false
    @State private var error = ""

    private var saved: Bool { pins?.contains(token.id) == true }
    private var full: Bool { pins?.count == Radar.limit && !saved }
    private var active: Bool { online == true && scene == .active }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 9) {
                    RadarNote("Solana / \(token.launchpad ?? "Token")")
                    Text(verbatim: token.symbol).font(.display(28)).accessibilityAddTraits(.isHeader)
                    if token.name != token.symbol { Text(verbatim: token.name) }
                    RadarNote("Mint, not a wallet. Tickers can repeat.")
                    Text(verbatim: token.id).font(.mono(12)).textSelection(.enabled)
                    HStack {
                        CopyButton(value: token.id, label: "Copy mint")
                        Spacer()
                        Link("Explorer", destination: URL(string: "https://explorer.solana.com/address/" + token.id)!)
                            .font(.display(15)).frame(minHeight: 44).underline()
                    }
                }.padding(16).background(Palette.receive, in: RoundedRectangle(cornerRadius: 16))
                HStack {
                    Button(saved ? "Unsave mint" : "Save mint") {
                        guard let pins else { return }
                        save(saved ? pins.filter { $0 != token.id } : [token.id] + pins)
                    }.buttonStyle(BrutalButtonStyle(fill: saved ? Palette.yellow : Palette.surface, horizontalPadding: 11))
                        .disabled(pins == nil || full).accessibilityIdentifier("radar-save")
                    Spacer()
                    Button(refreshing ? "Checking..." : "Refresh token") { refreshing = true }
                        .font(.display(15)).frame(minHeight: 44).disabled(!active || refreshing)
                }
                if full { RadarNote("Saved list full. Remove a mint to add another.") }
                if !storageError.isEmpty { Text(storageError).foregroundStyle(Palette.danger) }
                if token.flagged { Text("Jupiter flagged this mint as suspicious.").foregroundStyle(Palette.danger) }
                RadarNote("Jupiter Tokens V2 / Checked \(token.checked.formatted(date: .omitted, time: .standard))\nUpdated \(token.updated?.formatted() ?? "time unknown")")
                if !error.isEmpty { Text(error).foregroundStyle(Palette.danger) }
                TimelineView(.periodic(from: .now, by: 1)) { clock in
                    let enabled = active && !refreshing && error.isEmpty && !token.stale(clock.date)
                    VStack(alignment: .leading, spacing: 14) {
                        RadarNote(token.verification(clock.date))
                        if token.stale(clock.date) {
                            Text("Stale or undated data. Market figures are unknown. Refresh the token for Shield and Exit Preview.")
                                .foregroundStyle(Palette.warning)
                        } else {
                            evidence
                        }
                        RadarChecks(token: token, now: clock.date, enabled: enabled).id(enabled)
                    }
                }
            }.padding(18).frame(maxWidth: 580).frame(maxWidth: .infinity)
        }
        .navigationTitle("Token details").navigationBarTitleDisplayMode(.inline)
        .background(Palette.cream)
        .onChange(of: active) { _, value in if !value { refreshing = false } }
        .task(id: refreshing) {
            guard refreshing, active else { return }
            error = ""
            defer { if !Task.isCancelled { refreshing = false } }
            do {
                let rows = try await RadarClient.shared.load(.search(token.id))
                guard !Task.isCancelled else { return }
                guard let next = rows.first, next.decimals == token.decimals, next.program == token.program,
                      token.updated == nil || (next.updated ?? .distantPast) >= (token.updated ?? .distantPast)
                else { throw RadarError.unavailable }
                token = next
            } catch let issue {
                if !Task.isCancelled { error = ((issue as? RadarError) ?? .unavailable).message + " Showing the previous check." }
            }
        }
    }

    @ViewBuilder private func poolLink(_ label: String, _ address: String?) -> some View {
        if let address, let url = URL(string: "https://explorer.solana.com/address/" + address) {
            Link(destination: url) {
                Text("\(label) on Explorer: \(address.prefix(5))...\(address.suffix(5))")
                    .font(.manrope(15, bold: true)).underline().frame(minHeight: 44)
            }.accessibilityLabel("\(label) on Explorer: \(address)")
        }
    }

    private var evidence: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            if let n = token.price {
                fact("Price", n > 0 && n < 0.000000005 ? "<$0.00000001" : "$" + n.formatted(.number.precision(.fractionLength(2...8))))
            } else { fact("Price", "Unknown") }
            fact("Market cap", token.cap.map(IntelFigures.dollars))
            fact("Liquidity", token.liquidity.map(IntelFigures.dollars))
            fact("1h change", Radar.percent(token.move), direction(token.move))
            fact("1h volume", token.volume.map(IntelFigures.dollars))
            fact("1h buys / sells", "\(token.buys?.formatted() ?? "Unknown") / \(token.sells?.formatted() ?? "Unknown")")
            fact("Created", token.created?.formatted())
            fact("First pool", token.pool?.formatted())
            fact("Graduated", token.graduated?.formatted())
            poolLink("First pool", token.firstPoolId)
            poolLink("Graduation pool", token.graduatedPoolId)
            RadarNote("Dates from Jupiter. Missing graduation data does not mean a token is still on a bonding curve.")
            fact("Holders", token.holders?.formatted())
            fact("Developer holdings", Radar.percent(token.creator, signed: false))
            fact("Organic Score", token.score.map { "\($0.formatted(.number.precision(.fractionLength(0...2)))) / 100" })
            RadarNote("Jupiter scores trading activity, not token safety.")
        }
    }

    private func fact(_ label: String, _ value: String?, _ color: Color = Palette.ink) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(Palette.muted)
            Spacer()
            Text(value ?? "Unknown").font(.display(16)).foregroundStyle(color).multilineTextAlignment(.trailing)
        }.monospacedDigit().accessibilityElement(children: .combine)
    }
}

private struct RadarChecks: View {
    let token: RadarToken
    let now: Date
    let enabled: Bool
    @State private var checking = false
    @State private var snapshot: RadarShield?
    @State private var error = ""

    private func authority(_ label: String, _ jupiter: String, _ solana: String?) -> some View {
        let chain = solana ?? "Unknown"
        return GridRow {
            Text(label)
            Text(jupiter).foregroundStyle(jupiter == "Active" ? Palette.danger : Palette.ink)
            Text(chain).foregroundStyle(chain == "Active" ? Palette.danger : Palette.ink)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) authority. Jupiter: \(jupiter). Solana: \(chain).")
    }

    private var status: String {
        if !enabled { return "Reconnect and refresh the token to compare controls." }
        if checking { return "Reading the finalized mint..." }
        if !error.isEmpty { return error }
        guard let snapshot else { return "Solana has not been checked." }
        if snapshot.stale(now) { return "Solana check expired. Refresh the token to check again." }
        if !snapshot.matches { return snapshot.blocked ?? RadarError.shield.message }
        return "Solana mainnet / Finalized slot \(snapshot.slot) / \(snapshot.at.formatted(date: .omitted, time: .standard))"
    }

    var body: some View {
        let fresh = !token.stale(now)
        let reading = snapshot.flatMap { $0.matches && !$0.stale(now) ? $0 : nil }
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            Label("Swappy Shield", systemImage: "shield").font(.display(21)).accessibilityAddTraits(.isHeader)
            RadarNote("Top holders (Jupiter): \(Radar.percent(fresh ? token.concentration : nil, signed: false))")
            Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    Text("Authority").frame(maxWidth: .infinity, alignment: .leading).gridColumnAlignment(.leading)
                    Text("Jupiter")
                    Text("Solana")
                }.font(.manrope(14)).foregroundStyle(Palette.muted)
                Divider()
                authority("Mint", fresh ? token.mintControl : "Unknown", reading?.mintControl)
                authority("Freeze", fresh ? token.freezeControl : "Unknown", reading?.freezeControl)
            }.font(.manrope(16, bold: true))
            if let reading {
                VStack(alignment: .leading, spacing: 4) {
                    RadarNote([reading.program, "\(reading.decimals) decimals", reading.metadata].compactMap { $0 }.joined(separator: " / "))
                    Text(verbatim: "Mint supply: \(reading.supply) \(token.symbol)").font(.manrope(16, bold: true)).monospacedDigit()
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.well, in: RoundedRectangle(cornerRadius: 10))
            }
            RadarNote("Minting can increase supply. Freezing can stop transfers. Neither verification nor disabled controls guarantee safety.")
            if reading?.conflict(token) == true {
                Text("Sources disagree. The checks may have been taken at different times.")
                    .foregroundStyle(Palette.warning).accessibilityIdentifier("shield-conflict")
            }
            ForEach(reading?.extensions ?? [], id: \.self) { name in
                if let note = RadarShield.notes[name] { Text(note).foregroundStyle(Palette.warning) }
            }
            Text(verbatim: status).font(.manrope(14, bold: true)).monospacedDigit()
                .foregroundStyle(error.isEmpty && snapshot?.matches != false ? Palette.ink : Palette.warning)
                .accessibilityIdentifier("shield-status")
            Button {
                error = ""
                snapshot = nil
                checking = true
            } label: {
                Text(checking ? "Checking Solana..." : snapshot == nil ? "Check on Solana" : "Recheck on Solana")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(BrutalButtonStyle(fill: Palette.surface, verticalPadding: 2))
            .disabled(!enabled || checking || snapshot?.blocked != nil)
            .accessibilityIdentifier("shield-check")
            RadarNote("Swapper sends this mint and its slot number to Solana's public node. No wallet address is sent.")
            if token.flagged {
                Text("Exit Preview is unavailable for a flagged mint.").foregroundStyle(Palette.warning)
            } else if snapshot?.blocked != nil {
                Text("Exit Preview is unavailable for this mint.").foregroundStyle(Palette.warning)
            } else if snapshot?.conflict(token) == true {
                Text("Refresh the token and recheck the controls before previewing an exit.").foregroundStyle(Palette.warning)
            } else if enabled && !checking {
                RadarPreview(token: token, now: now)
            }
        }
        .task(id: checking) {
            guard enabled, checking else { return }
            do {
                let result = try await RadarClient.shared.shield(token)
                guard !Task.isCancelled else { return }
                snapshot = result
            } catch let issue {
                guard !Task.isCancelled else { return }
                error = (issue as? RadarError) == .solanaLimited ? RadarError.solanaLimited.message : RadarError.shield.message
            }
            checking = false
        }
    }
}

private struct RadarPreview: View {
    let token: RadarToken
    let now: Date
    @State private var index = 1
    @State private var checking = false
    @State private var result: RadarExit?
    @State private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Exit Preview").font(.display(21)).accessibilityAddTraits(.isHeader)
            Text("Jupiter receives the mint and amounts for two quotes. No wallet address is sent. Nothing is bought or sold.")
            RadarChoices(labels: Radar.sizes.map { "\($0) USDC" }, selected: index) { choice in
                checking = false
                result = nil
                index = choice
                error = ""
            }
            ActionButton(title: checking ? "Checking prices..." : "Check round trip", symbol: "arrow.left.arrow.right", busy: checking) {
                error = ""
                result = nil
                checking = true
            }.accessibilityIdentifier("radar-preview")
            if !error.isEmpty { Text(error).foregroundStyle(Palette.danger) }
            if let result {
                let tick = now < result.checked ? Date() : now
                if tick >= result.expires || tick < result.checked {
                    Text(RadarError.expired.message).foregroundStyle(Palette.warning)
                } else {
                    RadarNote("Estimated return on \(Radar.sizes[index]) USDC")
                    Text("\(result.returned) USDC").font(.display(26)).accessibilityIdentifier("radar-return")
                    Text("Difference: \(result.difference) USDC (\(result.change))").font(.display(16))
                    RadarNote("Return quote uses \(Amounts.fromUnits(result.units, decimals: token.decimals)) \(token.symbol).")
                    RadarNote("\(result.routes) / Checked \(result.checked.formatted(date: .omitted, time: .standard)) / Expires \(result.expires.formatted(date: .omitted, time: .standard))")
                    TrackRadarEntry(token: token, preview: result)
                }
            }
            RadarNote("Jupiter Swap V2 (Ultra). Separate quotes ignore your first trade's effect, slippage, network fees and rent. They do not prove you can sell.")
        }.monospacedDigit().padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.receive, in: RoundedRectangle(cornerRadius: 16))
            .task(id: checking) {
                guard checking else { return }
                let size = Radar.sizes[index]
                do {
                    let next = try await RadarClient.shared.preview(token.id, size: size)
                    guard !Task.isCancelled else { return }
                    result = next
                } catch let issue {
                    guard !Task.isCancelled else { return }
                    error = ((issue as? RadarError) ?? .unavailable).message
                }
                checking = false
            }
    }
}
