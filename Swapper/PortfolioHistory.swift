import BigInt
import CryptoKit
import Foundation

struct PortfolioScope: Hashable {
    let accounts: [WalletAccount]
    let bitcoin: BitcoinAddresses?

    func key(network: String?) -> String {
        let identities = accounts.filter { network == nil || $0.id == network }.map { account in
            let address = account.native.chainMeta.type == .evm ? account.address.lowercased() : account.address
            let extra = account.id == "bitcoin" ? bitcoin?.addresses.joined(separator: ",") ?? "" : ""
            return "\(account.id):\(address):\(extra)"
        }.sorted()
        return Data(SHA256.hash(data: Data(identities.joined(separator: "|").utf8))).base64EncodedString()
    }
}

struct PortfolioHistory: Codable {
    private(set) var series: [String: [ValuePoint]] = [:]

    mutating func record(_ rows: [Holding], scope: PortfolioScope, prices: MarketSnapshot,
                         checkedAt: Date, now: Date = Date()) {
        guard (0...90).contains(now.timeIntervalSince(prices.checkedAt)),
              (0...90).contains(now.timeIntervalSince(checkedAt)) else { return }
        var totals: [String: BigUInt] = [:]
        for account in scope.accounts {
            let network = rows.filter { $0.asset.chain == account.id }
            let expected = AssetRegistry.all.filter { $0.chain == account.id && $0.walletSupported }
            let total = Holding.totals(network, on: nil, prices: prices)
            guard !expected.isEmpty, network.count == expected.count, Set(network.map(\.asset)) == Set(expected),
                  !total.partial, let amount = total.micros else { continue }
            totals[account.id] = amount
        }
        // A failed chain must not draw a loss on the all-networks chart.
        if totals.count > 1 && totals.count == scope.accounts.count {
            totals["all"] = totals.values.reduce(0, +)
        }
        for (network, amount) in totals {
            let key = scope.key(network: network == "all" ? nil : network)
            var points = series[key] ?? []
            guard checkedAt > (points.last?.date ?? .distantPast) else { continue }
            points.append(ValuePoint(date: checkedAt, value: amount))
            series[key] = points
        }
        // Retain fine-grained observations for the day, hourly for a month,
        // then a daily close. Never backfill gaps with today's token quantities.
        series = series.compactMapValues { points in
            var buckets = Set<Int>()
            let retained = points.reversed().filter { point in
                let age = now.timeIntervalSince(point.date)
                guard age >= 0, age <= HistoryPeriod.year.duration else { return false }
                let interval = age <= 86_400 ? 300 : (age <= HistoryPeriod.month.duration ? 3_600 : 86_400)
                return buckets.insert(Int(point.date.timeIntervalSince1970) / interval * interval).inserted
                    || point.date == points.first?.date
            }
            return retained.isEmpty ? nil : Array(retained.reversed())
        }
    }
}

// Store values separately from preferences and wallet sessions. No addresses,
// tokens, transaction IDs or per-asset positions are written to this archive.
actor PortfolioArchive {
    static let shared = PortfolioArchive()
    private let url: URL

    init(url: URL = URL.applicationSupportDirectory.appending(path: "Portfolio-v1.json")) {
        self.url = url
    }

    func snapshot(scope: PortfolioScope, rows: [Holding], prices: MarketSnapshot?,
                  checkedAt: Date?) throws -> PortfolioHistory {
        try Task.checkCancellation()
        var history = PortfolioHistory()
        if FileManager.default.fileExists(atPath: url.path) {
            history = try JSONDecoder().decode(PortfolioHistory.self, from: Data(contentsOf: url))
        }
        if let prices, let checkedAt {
            let before = history.series
            history.record(rows, scope: scope, prices: prices, checkedAt: checkedAt)
            if history.series != before {
                try Task.checkCancellation()
                try write(history)
            }
        }
        return history
    }

    func clear() throws { try write(PortfolioHistory()) }

    private func write(_ history: PortfolioHistory) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var file = url
        try JSONEncoder().encode(history).write(to: file, options: [.atomic, .completeFileProtection])
        var options = URLResourceValues()
        options.isExcludedFromBackup = true
        try file.setResourceValues(options)
    }
}
