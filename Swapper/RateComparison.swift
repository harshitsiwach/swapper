import BigInt
import SwiftUI

// Diagnostics are not executable quotes. Do not retain candidate order IDs or
// use the graph's preliminary rankings, gross leg outputs or failed attempts.
struct RouteCandidates: Decodable, Hashable {
    struct Path: Hashable {
        let steps: [RouteStep]
        var key: [String] { steps.map { "\($0.venue ?? ""):\($0.from ?? ""):\($0.to ?? "")" } }
        var venues: [String] { steps.compactMap(\.venue) }
        var via: String { steps.dropLast().compactMap(\.to).joined(separator: " → ") }
    }
    struct Alternative: Hashable {
        let path: Path
        let from, to, input, output: String
        let expires: Date
    }
    private struct Entry: Decodable {
        struct Net: Decodable {
            // The live API currently declares the format only on the parent.
            let format: String?
            let from, to, amount_in, estimated_amount_out, expires_at: String
            let route: [RouteStep]
        }
        let status: String
        let best: Bool
        let quote: Net?
    }
    private enum Key: String, CodingKey { case single_hop, multi_hop, candidates, routes }
    let results: [Alternative]

    init(from decoder: Decoder) throws {
        var rows: [Alternative] = []
        let root = try? decoder.container(keyedBy: Key.self)
        for (section, list) in [(Key.single_hop, Key.candidates), (.multi_hop, .routes)] {
            guard let group = try? root?.nestedContainer(keyedBy: Key.self, forKey: section),
                  var entries = try? group.nestedUnkeyedContainer(forKey: list) else { continue }
            while !entries.isAtEnd, let next = try? entries.superDecoder() {
                guard let entry = try? Entry(from: next), entry.status == "quoted", !entry.best,
                      let q = entry.quote, (q.format ?? "formatted") == "formatted",
                      let expiry = ISO8601Parser.date(q.expires_at) else { continue }
                let steps = q.route.filter(\.isVenue)
                guard !steps.isEmpty, steps.allSatisfy({ $0.venue?.isEmpty == false && $0.from != nil && $0.to != nil })
                else { continue }
                rows.append(Alternative(path: Path(steps: steps), from: q.from, to: q.to, input: q.amount_in,
                                        output: q.estimated_amount_out, expires: expiry))
            }
        }
        results = rows
    }
}

struct RateComparison: View {
    let quote: QuoteResponse
    let destination: Asset
    @EnvironmentObject private var market: MarketStore
    @AppStorage(Preferences.showUSD) private var showUSD = true
    @State private var expanded = false

    struct Row {
        let path: RouteCandidates.Path
        let units: BigUInt
        let selected: Bool
    }

    static func ranked(_ quote: QuoteResponse, decimals: Int, now: Date) -> [Row] {
        func units(_ text: String) -> BigUInt? {
            guard let value = try? Amounts.baseUnitsString(text, decimals: decimals) else { return nil }
            return BigUInt(value)
        }
        guard let selected = units(quote.estimatedAmountOut), let input = Amounts.canonical(quote.amountIn),
              (quote.expiresDate ?? .distantPast) > now else { return [] }
        let path = RouteCandidates.Path(steps: quote.venueSteps)
        var rows = [Row(path: path, units: selected, selected: true)]
        for item in quote.candidates?.results ?? [] {
            guard item.expires > now, item.path.key != path.key, AssetRegistry.sameID(item.from, quote.from),
                  AssetRegistry.sameID(item.to, quote.to), Amounts.canonical(item.input) == input,
                  let value = units(item.output) else { continue }
            rows.append(Row(path: item.path, units: value, selected: false))
        }
        var seen = Set<[String]>()
        return rows.sorted { $0.units > $1.units }.filter { seen.insert($0.path.key).inserted }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { clock in
            if let expiry = quote.expiresDate, expiry > clock.date {
                let rows = destination.decimals.map { Self.ranked(quote, decimals: $0, now: clock.date) } ?? []
                VStack(alignment: .leading, spacing: 8) {
                    if showUSD {
                        let impact = market.failed ? nil : market.snapshot?.impact(quote, at: clock.date)
                        LabeledContent("Price impact vs. reference", value: impact ?? "Unavailable").bold()
                        if impact != nil {
                            Text("Net output vs. Coinbase, including route costs. Not slippage or a wallet fee.")
                                .foregroundStyle(Palette.muted)
                        }
                    }
                    if let decimals = destination.decimals, rows.count > 1 {
                        Button { expanded.toggle() } label: {
                            HStack {
                                Text("Compare \(rows.count) routes").font(.display(17))
                                Spacer()
                                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }.accessibilityIdentifier("compare-routes")
                        let gap = Amounts.fromUnits(String(rows[0].units - rows[1].units), decimals: decimals)
                        Text(!rows[0].selected ? "A higher estimate was reported. Only Rift's selected route can be reviewed." :
                            gap == "0" ? "Best estimates tied" : "Best estimate: \(gap) \(destination.ticker) more than next")
                            .font(.subheadline.bold())
                        if expanded {
                            ForEach(rows.indices, id: \.self) { index in
                                let row = rows[index]
                                Divider()
                                HStack {
                                    VenueStrip(venues: row.path.venues, size: 22)
                                    Text(row.path.venues.map(RouteVenue.name).joined(separator: " → ")).bold()
                                    if row.selected { Sticker(text: "RIFT PICK", fill: Palette.lime) }
                                }
                                if !row.path.via.isEmpty { Text("Via \(row.path.via)").foregroundStyle(Palette.muted) }
                                Text("\(Amounts.fromUnits(String(row.units), decimals: decimals)) \(destination.ticker)")
                                    .font(.mono(13))
                            }
                            Text("Comparison only. Rift re-prices at execution.").foregroundStyle(Palette.muted)
                        }
                    } else {
                        Text("No comparable route returned.").foregroundStyle(Palette.muted)
                    }
                }.font(.footnote).padding(12).brutalCard(fill: Palette.mint, radius: 14, shadow: 2)
            }
        }
    }
}

extension MarketSnapshot {
    func impact(_ quote: QuoteResponse, at now: Date) -> String? {
        guard (0...90).contains(now.timeIntervalSince(checkedAt)), (quote.expiresDate ?? .distantPast) > now,
              let from = AssetRegistry.asset(id: quote.from)?.marketSymbol,
              let to = AssetRegistry.asset(id: quote.to)?.marketSymbol,
              let a = rates[from].flatMap(Self.scaled), let b = rates[to].flatMap(Self.scaled),
              let input = Self.scaled(quote.amountIn), let output = Self.scaled(quote.estimatedAmountOut) else { return nil }
        // Rates are tokens per dollar. Cross-multiply before rounding basis points.
        let reference = input * b
        let net = output * a
        let delta = reference > net ? reference - net : net - reference
        let bps = (delta * 10_000 + reference / 2) / reference
        let sign = net < reference ? "-" : net > reference ? "+" : ""
        if bps == 0 && delta > 0 { return sign + "<0.01%" }
        return "\(sign)\(bps / 100)." + (bps % 100 < 10 ? "0" : "") + "\(bps % 100)%"
    }
}
