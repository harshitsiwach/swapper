import SwiftUI
import UniformTypeIdentifiers

private struct ReportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    let bytes: Data

    init(_ report: ResearchReport) { bytes = Data(report.text.utf8) }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        bytes = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

struct SwappyResearchView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query: ResearchQuery
    @State private var attempt = 0
    @State private var report: ResearchReport?
    @State private var exporting = false
    @State private var message: String?
    private let remember: (ResearchQuery) -> Void

    init(initial: ResearchQuery, remember: @escaping (ResearchQuery) -> Void = { _ in }) {
        _query = State(initialValue: initial)
        self.remember = remember
    }

    private struct Request: Equatable {
        let query: ResearchQuery
        let attempt: Int
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        SwappyMarketPicker(asset: Binding(get: { query.asset }, set: { asset in
                            if asset != query.asset { query = ResearchQuery(asset: asset, period: query.period) }
                        })).accessibilityIdentifier("research-market")
                        Text("vs").font(.mono(15))
                        SwappyMarketPicker(asset: Binding(get: { query.benchmark }, set: { benchmark in
                            query = ResearchQuery(asset: query.asset, period: query.period, benchmark: benchmark)
                        }), excluding: query.asset).accessibilityIdentifier("research-comparison")
                    }.frame(maxWidth: .infinity)
                    HistoryPicker(period: $query.period)
                    if let report, report.query == query {
                        coverage(report)
                        ForEach(report.facts.indices, id: \.self) { index in
                            evidence(report.facts[index], index: index, market: index == 0 ? report.market : nil)
                        }
                    } else {
                        HStack(spacing: 12) {
                            Image("SwappyThink").resizable().scaledToFit().frame(width: 68).accessibilityHidden(true)
                            ProgressView("Checking public sources...")
                        }.padding(14).frame(maxWidth: .infinity).brutalCard(fill: Palette.mint)
                    }
                }.padding(20).frame(maxWidth: 580)
            }
            .background(Palette.cream).navigationTitle("Deep research").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close research").accessibilityIdentifier("research-close")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { attempt += 1 } label: { Image(systemName: "arrow.clockwise") }
                        .disabled(report == nil).accessibilityLabel("Refresh report")
                }
            }
        }.foregroundStyle(Palette.ink).tint(Palette.ink).buttonStyle(.plain)
            .presentationBackground(Palette.cream).presentationDragIndicator(.visible)
            .task(id: Request(query: query, attempt: attempt)) {
                let selection = query
                message = nil
                report = nil
                remember(selection)
                let result = await selection.load()
                guard !Task.isCancelled, selection == query else { return }
                report = result
            }
            .fileExporter(isPresented: $exporting, document: report.map(ReportDocument.init), contentType: .plainText,
                          defaultFilename: "Swappy-\(query.asset.ticker)-\(query.period.rawValue)") { result in
                switch result {
                case .success: message = "Report saved."
                case .failure: message = "Couldn't save this report. Check storage and try again."
                }
            }
    }

    private func coverage(_ report: ResearchReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image("SwappyReady").resizable().scaledToFit().frame(width: 60).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Sticker(text: "READ ONLY", fill: Palette.yellow)
                    Text(report.providers == 1 ? "1 provider cited" : "\(report.providers) providers cited")
                        .font(.display(20)).accessibilityIdentifier("research-coverage")
                    Text("Snapshot / \(report.checked.formatted(date: .abbreviated, time: .shortened))").font(.caption.bold())
                }
            }
            if !report.missing.isEmpty { Text("Unavailable: " + report.missing.joined(separator: ", ")).font(.subheadline.bold()) }
            if let note = report.note { Text(note).font(.subheadline) }
            Text(ResearchReport.limits).font(.footnote)
            if report.canExport {
                ActionButton(title: "Save report (.txt)", symbol: "square.and.arrow.down") { exporting = true }
                    .accessibilityIdentifier("research-save")
            } else {
                Text("No recent \(query.asset.ticker) price, volume or matching headline. Retry or choose another market.").font(.headline)
                ActionButton(title: "Retry sources", symbol: "arrow.clockwise") { attempt += 1 }
            }
            if let message { Text(message).font(.footnote.bold()) }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).brutalCard(fill: Palette.mint, shadow: 4)
    }

    private func evidence(_ fact: ResearchReport.Fact, index: Int, market: PulseReading?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Sticker(text: "\(index + 1)", fill: Palette.cyan)
                Text(fact.title).font(.display(19)).accessibilityAddTraits(.isHeader)
            }
            Text(verbatim: fact.body).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            if let market {
                HistoryChart(points: market.points, label: "\(market.asset.ticker) USD", format: { $0.price }).frame(height: 168)
            }
            Divider()
            HStack {
                Link(destination: fact.url) {
                    let name = fact.source == "CoinGecko" ? "Data powered by CoinGecko" : fact.source
                    Label("[\(index + 1)] \(name)", systemImage: "arrow.up.right").frame(minHeight: 44)
                }
                if market != nil {
                    Spacer()
                    Link("USD rates", destination: ReferencePrices.url).frame(minHeight: 44)
                }
            }.font(.subheadline.bold())
            if let published = fact.published {
                Text("Published \(published.formatted(date: .abbreviated, time: .shortened))").font(.caption.bold())
            }
            Text("Checked \(fact.checked.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(Palette.muted)
            if let market {
                Text("USD rates checked \(market.last.date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(Palette.muted)
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).brutalCard(fill: Palette.surface, radius: 20, shadow: 4)
    }
}
