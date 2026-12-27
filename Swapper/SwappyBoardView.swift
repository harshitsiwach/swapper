import SwiftUI

struct SwappyBoardView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var library: BoardLibrary?
    @State private var saved: SavedBoard?
    @State private var board: MarketBoard
    @State private var editing = false
    @State private var creating = false
    @State private var reset = false
    @State private var lab: Asset?
    @State private var research: Asset?
    @State private var attempt = 0
    @State private var engine: String
    let followUp: (PulseQuery) -> Void

    init(initial: MarketBoard?, engine: String, followUp: @escaping (PulseQuery) -> Void) {
        let library = BoardLibrary.restore(UserDefaults.standard.data(forKey: BoardLibrary.key))
        let saved = initial == nil ? library?.entries.first : nil
        _library = State(initialValue: library)
        _saved = State(initialValue: saved)
        _board = State(initialValue: initial ?? saved?.board ?? MarketBoard(assets: SwappyMemory.read()?.assets ?? MarketBoard().assets))
        _engine = State(initialValue: engine)
        self.followUp = followUp
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    controls
                    if library == nil {
                        Text("Couldn't read your saved boards. This preview won't replace them.").foregroundStyle(Palette.danger)
                        Button("Reset saved boards") { reset = true }.frame(minHeight: 44)
                    }
                    if board.intelFirst { intelligence }
                    BoardPrices(board: $board, attempt: attempt, engine: engine, followUp: followUp,
                                backtest: { lab = $0 }, research: { research = $0 })
                    if !board.intelFirst { intelligence }
                    Label("Only the layout and board name are saved here. Prices are references, not quotes. Intel is cached for up to 5 minutes.",
                          systemImage: "lock.fill").font(.footnote).foregroundStyle(Palette.muted)
                }
                .padding(.horizontal, 20).padding(.vertical, 14).frame(maxWidth: 580).frame(maxWidth: .infinity)
            }
            .background(Palette.cream).navigationTitle("Swappy Boards").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close boards").accessibilityIdentifier("boards-close")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { attempt += 1 } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Refresh board").accessibilityIdentifier("boards-refresh")
                }
            }
        }
        .foregroundStyle(Palette.ink).tint(Palette.ink).buttonStyle(.plain)
        .presentationBackground(Palette.cream).presentationDragIndicator(.visible)
        .sheet(item: $lab) { asset in StrategyLabView(initial: LabQuery(asset: asset, period: .week)) }
        .sheet(item: $research) { asset in SwappyResearchView(initial: ResearchQuery(asset: asset, period: board.period)) }
        .sheet(isPresented: $editing) {
            if let library {
                BoardEditor(library: library, original: creating ? nil : saved,
                            initial: creating ? MarketBoard(assets: SwappyMemory.read()?.assets ?? MarketBoard().assets) : board) { entry, updated in
                    guard BoardLibrary.restore(UserDefaults.standard.data(forKey: BoardLibrary.key)) == library,
                          let encoded = try? updated.encode() else { return false }
                    UserDefaults.standard.set(encoded, forKey: BoardLibrary.key)
                    self.library = updated
                    show(entry ?? updated.entries.first)
                    editing = false
                    return true
                }
            }
        }
        .alert("Reset saved boards?", isPresented: $reset) {
            Button("Remove all boards", role: .destructive) {
                UserDefaults.standard.removeObject(forKey: BoardLibrary.key)
                library = BoardLibrary()
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Only saved board layouts will be removed.") }
    }

    private func show(_ entry: SavedBoard?, intelFirst: Bool = false) {
        saved = entry
        board = entry?.board ?? MarketBoard(intelFirst: intelFirst)
        engine = "Local commands"
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Menu {
                Button { creating = true; editing = true } label: { Label("New board", systemImage: "plus") }
                    .disabled(library == nil)
                Button("Market mix") { show(nil) }
                Button("Market intel") { show(nil, intelFirst: true) }
                if let library, !library.entries.isEmpty {
                    Section("Saved on this device") {
                        ForEach(library.entries) { entry in Button(entry.name) { show(entry) } }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(saved?.name ?? board.title).font(.display(19)).lineLimit(2).minimumScaleFactor(0.8)
                    Image(systemName: "chevron.down").font(.caption.bold())
                }.frame(minHeight: 44)
            }.accessibilityIdentifier("board-picker")
            Spacer(minLength: 0)
            Button { creating = false; editing = true } label: {
                Label(saved == nil ? "Edit & save" : saved?.board == board ? "Edit" : "Save changes", systemImage: "pencil")
                    .font(.display(15)).padding(.horizontal, 12).frame(minHeight: 44)
                    .brutalCard(fill: Palette.cyan, radius: 15, shadow: 2)
            }.disabled(library == nil).accessibilityIdentifier("board-edit")
        }
    }

    @ViewBuilder private var intelligence: some View {
        if !board.sections.isEmpty {
            Text("Market intel").font(.display(23)).accessibilityAddTraits(.isHeader)
            ForEach(board.sections, id: \.self) { section in
                MarketIntelCard(section: section, assets: board.assets, attempt: attempt)
            }
        }
    }
}

struct BoardChoices: View {
    let labels: [String]
    let selected: Int
    let select: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(labels.indices, id: \.self) { index in
                Button { select(index) } label: {
                    Text(labels[index]).font(.display(15)).lineLimit(1).minimumScaleFactor(0.76)
                        .foregroundStyle(index == selected ? Palette.yellow : Palette.ink)
                        .frame(maxWidth: .infinity, minHeight: 44).background(index == selected ? Palette.ink : .clear, in: Capsule())
                        .contentShape(Rectangle())
                }.accessibilityAddTraits(index == selected ? .isSelected : [])
                    .accessibilityIdentifier("board-\(labels[index])")
            }
        }.padding(3).brutalCard(fill: Palette.surface, radius: 26, shadow: 2)
    }
}

private struct BoardPrices: View {
    @Environment(\.scenePhase) private var scene
    @Binding var board: MarketBoard
    let attempt: Int
    let engine: String
    let followUp: (PulseQuery) -> Void
    let backtest: (Asset) -> Void
    let research: (Asset) -> Void
    @State private var snapshot: PulseSnapshot?
    @State private var expanded: Asset?
    @State private var retry = 0

    private struct Request: Equatable {
        let assets: [Asset]
        let period: HistoryPeriod
        let active: Bool
        let attempt, retry: Int
    }
    private var request: Request {
        Request(assets: board.assets, period: board.period, active: scene == .active, attempt: attempt, retry: retry)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(snapshot == nil ? "SwappyThink" : "SwappyHello").resizable().scaledToFit()
                    .frame(width: 66).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 7) {
                    Sticker(text: engine == "Local commands" ? "SWAPPY'S READ" : engine.uppercased(), fill: Palette.pink)
                    if let snapshot {
                        Text(PulseReading.boardBrief(board, readings: snapshot.rows))
                            .font(.manrope(17, bold: true)).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("board-brief")
                    } else {
                        Text("Checking Coinbase prices...").font(.headline)
                    }
                }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading).brutalCard(fill: Palette.mint, radius: 21, shadow: 4)
            BoardChoices(labels: PulseLens.allCases.map(\.label), selected: PulseLens.allCases.firstIndex(of: board.lens) ?? 0) {
                board.lens = PulseLens.allCases[$0]
            }
            VStack(spacing: 0) {
                HStack {
                    Text("USD prices").font(.display(19))
                    Spacer()
                    BoardChoices(labels: ["1D", "1W"], selected: board.period == .day ? 0 : 1) {
                        board.period = $0 == 0 ? .day : .week
                    }.frame(width: 118)
                }.padding(.horizontal, 14).padding(.vertical, 9).background(Palette.yellow)
                ForEach(board.assets) { asset in
                    Divider()
                    market(asset, snapshot?.rows.first { $0.asset == asset })
                }
            }.brutalCard(fill: Palette.surface, radius: 22, shadow: 4)
            if let snapshot {
                if snapshot.rows.count < board.assets.count {
                    Button("Retry missing prices") { retry += 1 }.buttonStyle(.brutal(fill: Palette.pink))
                }
                if let checked = snapshot.checked {
                    Text("Coinbase at \(checked.formatted(date: .omitted, time: .shortened)). Tap a market to explore.")
                        .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
                }
            }
        }.task(id: request) { await load(request) }
    }

    private func market(_ asset: Asset, _ row: PulseReading?) -> some View {
        let open = expanded == asset
        return VStack(alignment: .leading, spacing: 8) {
            Button { expanded = open ? nil : asset } label: {
                HStack(spacing: 9) {
                    TokenBadge(asset: asset, size: 32).accessibilityHidden(true)
                    Text(asset.ticker).font(.display(17))
                    if let row {
                        if !open { Sparkline(points: row.points).frame(maxWidth: 90).frame(height: 34) }
                        Spacer(minLength: 0)
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(row.last.price).font(.mono(15)).lineLimit(1).minimumScaleFactor(0.75)
                            ChangeBadge(text: row.value(board.lens))
                        }.layoutPriority(1)
                        Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption.bold())
                    } else {
                        Spacer()
                        Text(snapshot == nil ? "Loading price" : "Unavailable").font(.subheadline)
                            .redacted(reason: snapshot == nil ? .placeholder : [])
                    }
                }.frame(minHeight: 46).contentShape(Rectangle())
            }.disabled(row == nil).accessibilityIdentifier("board-market-\(asset.ticker)")
                .accessibilityHint(open ? "Hide chart" : "Show chart and practice options")
            if open, let row {
                HistoryChart(points: row.points, label: "\(asset.ticker) USD", format: { $0.price }).frame(height: 175)
                Text("Low \(row.low.price)   High \(row.high.price)").font(.footnote.bold())
                Text(board.lens.explanation).font(.footnote).foregroundStyle(Palette.muted)
                HStack(spacing: 10) {
                    Button { followUp(PulseQuery(assets: [asset], period: board.period, lens: board.lens)) } label: {
                        Text("Ask Swappy").frame(maxWidth: .infinity)
                    }.buttonStyle(.brutal(fill: Palette.cyan)).accessibilityIdentifier("board-follow-up")
                    Button { backtest(asset) } label: { Text("1W backtest").frame(maxWidth: .infinity) }
                        .buttonStyle(.brutal(fill: Palette.pink)).accessibilityIdentifier("board-backtest")
                }
                Button { research(asset) } label: {
                    Label("Research \(asset.ticker)", systemImage: "doc.text.magnifyingglass").frame(maxWidth: .infinity)
                }.buttonStyle(.brutal(fill: Palette.mint)).padding(.bottom, 8).accessibilityIdentifier("board-research")
            }
        }.padding(.vertical, 10).padding(.horizontal, 14)
    }

    private func load(_ key: Request) async {
        snapshot = nil
        expanded = nil
        guard key.active else { return }
        while !Task.isCancelled {
            let value = await PulseSnapshot.load(assets: key.assets, period: key.period)
            guard key == request, !Task.isCancelled else { return }
            snapshot = value
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
        }
    }
}

private struct BoardEditor: View {
    @Environment(\.dismiss) private var dismiss
    let library: BoardLibrary
    let original: SavedBoard?
    let commit: (SavedBoard?, BoardLibrary) -> Bool
    @State private var draft: MarketBoard
    @State private var name: String
    @State private var deleting = false
    @State private var failed = false

    init(library: BoardLibrary, original: SavedBoard?, initial: MarketBoard,
         commit: @escaping (SavedBoard?, BoardLibrary) -> Bool) {
        self.library = library
        self.original = original
        self.commit = commit
        _draft = State(initialValue: initial)
        _name = State(initialValue: original?.name ?? initial.title)
    }

    private var issue: String? { library.issue(name.trimmingCharacters(in: .whitespaces), replacing: original) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Board name").font(.display(19))
                    TextField("Board name", text: $name).autocorrectionDisabled().submitLabel(.done)
                        .padding(14).brutalCard(fill: Palette.surface, radius: 14, shadow: 2).accessibilityIdentifier("board-name")
                    if let issue { Text(issue).font(.footnote).foregroundStyle(Palette.danger) }
                    Text("Markets").font(.display(19))
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 12) {
                        ForEach(PulseQuery.supported) { asset in
                            let on = draft.assets.contains(asset)
                            Button {
                                let automatic = original == nil && name == draft.title
                                if on { draft.assets.removeAll { $0 == asset } } else { draft.assets.append(asset) }
                                if automatic { name = draft.title }
                            } label: {
                                HStack(spacing: 5) {
                                    TokenBadge(asset: asset, size: 22).accessibilityHidden(true)
                                    Text(asset.ticker).font(.display(15)).lineLimit(1).minimumScaleFactor(0.8)
                                    if on { Image(systemName: "checkmark").font(.caption.bold()) }
                                }.frame(maxWidth: .infinity, minHeight: 48)
                                    .brutalCard(fill: on ? Palette.lime : Palette.surface, radius: 14, shadow: 2)
                            }.accessibilityIdentifier("board-select-\(asset.ticker)").accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                    Text(draft.assets.isEmpty ? "Choose at least one market." : "Markets appear in the order you select them.")
                        .font(.footnote).foregroundStyle(draft.assets.isEmpty ? Palette.danger : Palette.muted)
                    HStack {
                        Text("Price window").font(.display(19))
                        Spacer()
                        BoardChoices(labels: ["1D", "1W"], selected: draft.period == .day ? 0 : 1) {
                            draft.period = $0 == 0 ? .day : .week
                        }.frame(width: 122)
                    }
                    BoardChoices(labels: PulseLens.allCases.map(\.label), selected: PulseLens.allCases.firstIndex(of: draft.lens) ?? 0) {
                        draft.lens = PulseLens.allCases[$0]
                    }
                    Text("Market intel").font(.display(19))
                    VStack(spacing: 0) {
                        ForEach(BoardSection.allCases, id: \.self) { section in
                            Toggle(isOn: toggle(section)) {
                                VStack(alignment: .leading) {
                                    Text(section.title).font(.headline)
                                    Text(section.source).font(.caption).foregroundStyle(Palette.muted)
                                }
                            }.frame(minHeight: 56).accessibilityIdentifier("board-section-\(section.rawValue)")
                            Divider()
                        }
                        Toggle("Show intel first", isOn: $draft.intelFirst).frame(minHeight: 52).disabled(draft.sections.isEmpty)
                    }.padding(.horizontal, 14).padding(.vertical, 5).brutalCard(fill: Palette.surface, radius: 18, shadow: 3)
                    Text("Saved on this device, without the request or market data.").font(.footnote).foregroundStyle(Palette.muted)
                    if failed { Text("Boards changed. Close and reopen Swappy Boards to reload them.").foregroundStyle(Palette.danger) }
                    if original != nil {
                        Button("Delete board", role: .destructive) { deleting = true }
                            .font(.headline).foregroundStyle(Palette.danger).frame(minHeight: 44)
                    }
                }.padding(20).frame(maxWidth: 580).frame(maxWidth: .infinity)
            }.scrollDismissesKeyboard(.interactively).background(Palette.cream)
                .navigationTitle(original == nil ? "New board" : "Edit board").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: { Image(systemName: "xmark") }
                            .accessibilityLabel("Cancel").accessibilityIdentifier("board-cancel")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save", action: save).disabled(!draft.valid || issue != nil).accessibilityIdentifier("board-save")
                    }
                }
        }.foregroundStyle(Palette.ink).tint(Palette.ink).buttonStyle(.plain)
            .alert("Delete this board?", isPresented: $deleting) {
                Button("Delete", role: .destructive) {
                    if let original { failed = !commit(nil, library.removing(original)) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("This removes only the saved layout.") }
    }

    private func toggle(_ section: BoardSection) -> Binding<Bool> {
        Binding(get: { draft.sections.contains(section) }, set: { on in
            if on { draft.sections.append(section) } else { draft.sections.removeAll { $0 == section } }
            if draft.sections.isEmpty { draft.intelFirst = false }
        })
    }

    private func save() {
        let entry = SavedBoard(name: name.trimmingCharacters(in: .whitespaces), board: draft)
        guard let updated = library.saving(entry, replacing: original) else { return }
        failed = !commit(entry, updated)
    }
}
