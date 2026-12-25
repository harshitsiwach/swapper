import BigInt
import Foundation

let perpStorageError = PerpError("Cannot verify local history. Check storage and reopen Perps.")

@MainActor
protocol PerpStorage {
    func read(_ key: String) throws -> Data?
    func write(_ key: String, previous: Data?, data: Data) throws
}

// Keep simulations and public recovery terms in independent, device-only files.
// A stale scene cannot replace newer state, even after an interrupted request.
@MainActor
struct PerpFiles: PerpStorage {
    private let directory: URL?

    init(directory: URL? = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
        .appendingPathComponent("Perps", isDirectory: true)) {
        self.directory = directory
    }

    // Created on the first write, including a pending exchange action.
    var hasHistory: Bool {
        guard let directory else { return true }
        return FileManager.default.fileExists(atPath: directory.path)
    }

    private func file(_ key: String) throws -> URL {
        guard let directory, key.range(of: #"^[a-z0-9-]{1,80}\z"#, options: .regularExpression) != nil else { throw perpStorageError }
        return directory.appendingPathComponent(key + ".json")
    }

    func read(_ key: String) throws -> Data? {
        let url = try file(key)
        do {
            let data = try Data(contentsOf: url)
            guard (1...98_304).contains(data.count) else { throw perpStorageError }
            return data
        } catch CocoaError.fileReadNoSuchFile { return nil }
        catch { throw perpStorageError }
    }

    func write(_ key: String, previous: Data?, data: Data) throws {
        guard (1...98_304).contains(data.count), var directory, try read(key) == previous else { throw perpStorageError }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            try data.write(to: file(key), options: [.atomic, .completeFileProtection])
            guard try read(key) == data else { throw perpStorageError }
        } catch { throw perpStorageError }
    }
}

struct PerpPosition: Codable, Equatable, Identifiable {
    var id: String { coin }
    let coin: String
    let side: PerpSide
    let leverage: Int
    var maxLeverage: Int
    let opened: Int
    var last: Int
    var size: BigInt
    var entry: BigInt
    var margin: BigInt
    var funding: BigInt
    var fees: BigInt
    var collateral: BigInt { margin + funding }
    private var sign: BigInt { side == .long ? 1 : -1 }
    var valid: Bool {
        perpCoin(coin) && perpLeverages.contains(leverage) && (leverage...100).contains(maxLeverage) &&
            opened > 0 && last >= opened && last < 8_640_000_000_000_000 &&
            size > 0 && size % BigInt(10).power(12) == 0 && entry > 0 && margin > 0 && fees >= 0 && collateral > 0 &&
            [size, entry, margin, funding, fees].allSatisfy { $0.bitWidth <= 144 }
    }
    func pnl(_ mark: BigInt) -> BigInt { sign * (mark - entry) * size / perpScale }
    var liquidation: BigInt {
        let maintenance = BigInt(2 * maxLeverage)
        let numerator = (entry * size - sign * collateral * perpScale) * maintenance
        return max(0, numerator / ((maintenance - sign) * size))
    }
    func near(_ mark: BigInt) -> Bool {
        side == .long ? mark * 100 <= liquidation * 105 : mark * 100 >= liquidation * 95
    }
    func close(_ s: PerpSnapshot, now: Int) throws -> PerpQuote {
        guard s.row.coin == coin, s.row.net == .mainnet else { throw PerpError() }
        return try s.ticket(PerpInput(side: side, leverage: leverage), now: now, close: size)
    }
}

extension PerpQuote {
    func position(_ now: Int) -> PerpPosition {
        PerpPosition(coin: row.coin, side: side, leverage: leverage, maxLeverage: row.maxLeverage, opened: now, last: now,
                     size: size, entry: price, margin: margin, funding: 0, fees: fee)
    }
}

struct PerpNote: Codable, Equatable {
    let time: Int
    let text: String
}

struct VirtualBook: Codable, Equatable {
    static let key = "paper-v1"
    var cash = 10_000 * perpScale
    var positions: [PerpPosition] = []
    var log: [PerpNote] = []

    var valid: Bool {
        cash >= 0 && cash.bitWidth <= 144 && positions.count <= 16 && Set(positions.map(\.coin)).count == positions.count &&
            positions.allSatisfy(\.valid) && log.count <= 80 &&
            log.allSatisfy { (1...360).contains($0.text.count) && $0.time > 0 && $0.time < 8_640_000_000_000_000 }
    }
    mutating func note(_ now: Int, _ text: String) {
        log = [PerpNote(time: now, text: text)] + log.prefix(79)
    }

    func equity(_ markets: [String: PerpMarket], now: Int) -> BigInt? {
        var value = cash
        for p in positions {
            guard let row = markets[p.coin], row.net == .mainnet, perpFresh(row.checked, now) else { return nil }
            value += max(0, p.collateral + p.pnl(row.mark))
        }
        return value
    }

    mutating func settle(_ markets: [String: PerpMarket], now: Int, includeFunding: Bool = true) {
        for i in positions.indices.reversed() {
            var p = positions[i]
            guard let row = markets[p.coin], row.net == .mainnet, perpFresh(row.checked, now), row.checked > p.last else { continue }
            let time = row.checked
            if includeFunding, time / 3_600_000 > p.last / 3_600_000 {
                if time - p.last <= 30_000 {
                    let cost = p.size * row.oracle * row.funding / (perpScale * perpScale)
                    let payment = p.side == .long ? -cost : cost
                    p.funding += payment
                    note(time, "\(p.coin) hourly funding estimate \(payment.perpUSD).")
                } else { note(time, "\(p.coin) funding skipped across a price gap.") }
            }
            p.last = time
            p.maxLeverage = row.maxLeverage
            let maintenance = perpCeil(p.size * row.mark, BigInt(2 * row.maxLeverage) * perpScale)
            if p.collateral <= 0 || p.collateral + p.pnl(row.mark) <= maintenance {
                positions.remove(at: i)
                note(time, "\(p.coin) \(p.side.rawValue) liquidated at \(row.mark.perpPrice). Lost \(p.margin.perpUSD) isolated margin.")
            } else { positions[i] = p }
        }
    }

    mutating func fill(_ q: PerpQuote, now: Int, installment: Bool = false) throws {
        guard q.row.net == .mainnet, q.rate == perpFee, perpFresh(q.time, now), q.expires > now else {
            throw PerpError("Paper price expired. Review again.")
        }
        let coin = q.row.coin
        let current = positions.first { $0.coin == coin }
        if q.closing {
            guard let p = current, p.side == q.side, p.size == q.size, p.leverage == q.leverage else {
                throw PerpError("Position changed. Review the close again.")
            }
            let proceeds = max(0, p.collateral + p.pnl(q.price) - q.fee)
            let net = proceeds - p.margin - p.fees
            cash += proceeds
            positions.removeAll { $0.coin == coin }
            note(now, "Closed \(coin) \(p.side.rawValue) at \(q.price.perpPrice). Net \(net.perpUSD) after fees and observed funding.")
            return
        }
        guard current != nil || positions.count < 16 else { throw PerpError("Close a position to make space.") }
        guard q.margin + q.fee <= cash else { throw PerpError("Not enough free paper cash for margin and fees.") }
        var p = current ?? q.position(now)
        if current != nil {
            guard installment, p.side == q.side, p.leverage == q.leverage else { throw PerpError("Close the existing position first.") }
            p.entry = (p.entry * p.size + q.price * q.size) / (p.size + q.size)
            p.size += q.size
            p.margin += q.margin
            p.fees += q.fee
            p.last = now
            positions.removeAll { $0.coin == coin }
        }
        positions.insert(p, at: 0)
        cash -= q.margin + q.fee
        note(now, "\(current == nil ? "Opened" : "Added") \(q.size.perpString) \(coin) \(q.side.rawValue) at \(q.price.perpPrice). " +
             "\(q.leverage)x isolated, \(q.fee.perpUSD) fee.")
    }
}
