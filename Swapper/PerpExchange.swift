import BigInt
import Foundation

private let expiredReview = PerpError("Review expired or the account, market or session changed. Review again.")
private let liveLocked = PerpError("Live trading is locked on this build.")
private let interruptedOrder = PerpError("Submission uncertain. Check the original action and your position. Do not resend.")

// Hyperliquid orderStatus: unknown statuses must not unlock a second order.
private let terminalOrderStatuses: Set<String> = [
    "filled", "canceled", "rejected", "scheduledCancel", "internalCancel", "marginCanceled",
    "vaultWithdrawalCanceled", "openInterestCapCanceled", "selfTradeCanceled", "reduceOnlyCanceled",
    "siblingFilledCanceled", "delistedCanceled", "liquidatedCanceled", "outcomeSettledCanceled",
    "tickRejected", "minTradeNtlRejected", "perpMarginRejected", "reduceOnlyRejected", "badAloPxRejected",
    "iocCancelRejected", "badTriggerPxRejected", "marketOrderNoLiquidityRejected",
    "positionIncreaseAtOpenInterestCapRejected", "positionFlipAtOpenInterestCapRejected",
    "tooAggressiveAtOpenInterestCapRejected", "openInterestIncreaseRejected", "insufficientSpotBalanceRejected",
    "oracleRejected", "perpMaxPositionRejected", "tooManyOpenOrdersRejected"
]

@MainActor
struct PerpSigner {
    let user: String
    let current: () -> Bool
    let chain: () async throws -> Int
    let sign: (Int, HyperAction, @escaping () -> Bool) async throws -> String
}

enum PerpAction { case open, close, isolate }

final class PerpReview: Identifiable {
    let account: PerpAccount
    let market: PerpMarket
    let leverage: Int
    let quote: PerpQuote?
    let expires: Int
    fileprivate let chain: Int
    fileprivate let previous: Data?

    fileprivate init(account: PerpAccount, snapshot: PerpSnapshot, leverage: Int, quote: PerpQuote?, chain: Int, previous: Data?) {
        self.account = account
        market = snapshot.row
        self.leverage = quote?.leverage ?? leverage
        self.quote = quote
        expires = min(account.checked, account.time, market.checked, snapshot.depth.time) + perpAge
        self.chain = chain
        self.previous = previous
    }
}

// Persist public matching terms, never a signature, credential or signed body.
struct PerpRecord: Codable, Equatable {
    let user: String
    let net: PerpNet
    let coin: String
    let id: String
    let leverage: Int
    let expires: Int
    let price: String
    let size: String
    let buy: Bool
    let closing: Bool
    var pending = true
    var message = interruptedOrder.message
    var setting: Bool { size.isEmpty }

    fileprivate func validate(user: String, net: PerpNet) throws {
        guard self.net == net, self.user == user, AddressValidator.isEVMAddress(user), perpWalletCoins.contains(coin),
              HyperAction.validID(id), (1...100).contains(leverage), expires > 0, (1...400).contains(message.count) else {
            throw perpStorageError
        }
        if setting {
            guard price.isEmpty, !buy, !closing, leverage <= 3 else { throw perpStorageError }
        } else {
            guard try perpUnits(size) > 0, try perpUnits(price) > 0 else { throw perpStorageError }
        }
    }

    fileprivate func receipt(_ data: Data) throws -> String {
        let reply = try perpObject(perpJSON(data))
        if reply["status"] as? String == "err", let error = reply["response"] as? String,
           !error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Hyperliquid rejected this action. Refresh your account before reviewing again."
        }
        guard try reply.string("status") == "ok" else { throw interruptedOrder }
        let response = try reply.object("response")
        if setting {
            guard try response.string("type") == "default" else { throw interruptedOrder }
            return "Requested \(leverage)x isolated for \(coin). Verify the setting before a separate order."
        }
        let statuses = try response.object("data").array("statuses")
        guard try response.string("type") == "order", statuses.count == 1 else { throw interruptedOrder }
        let result = try perpObject(statuses.first)
        guard result.count == 1 else { throw interruptedOrder }
        if let error = result["error"] as? String, !error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Rejected or unfilled. Check your position before a new review."
        }
        let fill = try result.object("filled")
        guard fill["cloid"] == nil || fill["cloid"] as? String == id else { throw interruptedOrder }
        let qty = try fill.positive("totalSz"), average = try fill.positive("avgPx"), oid = try fill.integer("oid")
        let requested = try perpUnits(size), limit = try perpUnits(price)
        guard oid >= 0, qty <= requested, buy ? average <= limit : average >= limit else { throw interruptedOrder }
        let title = qty < requested ? "Partial fill" : "Filled"
        return "\(title): \(qty.perpString) \(coin) at \(average.perpPrice). Order \(oid). Check the remaining position."
    }

    fileprivate func finalStatus(_ data: Data) throws -> String {
        let reply = try perpObject(perpJSON(data))
        guard try reply.string("status") == "order" else { throw interruptedOrder }
        let state = try reply.object("order"), order = try state.object("order"), status = try state.string("status")
        guard try order.string("cloid") == id, try order.string("coin") == coin,
              try order.string("side") == (buy ? "B" : "A"), try order.bool("reduceOnly") == closing,
              try order.string("tif") == "Ioc", try order.positive("origSz") == perpUnits(size),
              try order.positive("limitPx") == perpUnits(price), terminalOrderStatuses.contains(status) else {
            throw interruptedOrder
        }
        return "\(coin) order: \(status). Check the position for partial fills."
    }
}

@MainActor
final class PerpExchange {
    private static var dispatching = false
    private let net: PerpNet
    private let signer: PerpSigner
    private let files: PerpStorage
    private let foreground: () -> Bool
    private let feed: PerpFeed
    private let released: (PerpNet) async throws -> Bool
    private let send: (PerpNet, Data) async throws -> Data
    private let now: () -> Int
    private let makeID: () -> String
    private var revision = UUID()
    private var review: PerpReview?
    private var key: String { "\(net.rawValue)-\(signer.user)-v1" }

    init(net: PerpNet, signer: PerpSigner, files: PerpStorage, foreground: @escaping () -> Bool,
         feed: PerpFeed = Hyperliquid(), released: @escaping (PerpNet) async throws -> Bool = Hyperliquid().released,
         send: @escaping (PerpNet, Data) async throws -> Data = Hyperliquid().exchange, now: @escaping () -> Int = perpNow,
         makeID: @escaping () -> String = { "0x" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased() }) {
        self.net = net
        self.signer = signer
        self.files = files
        self.foreground = foreground
        self.feed = feed
        self.released = released
        self.send = send
        self.now = now
        self.makeID = makeID
    }

    func invalidate() {
        review = nil
        revision = UUID()
    }

    private func current(_ session: UUID) -> Bool {
        !Task.isCancelled && revision == session && foreground() && signer.current()
    }

    private func permit(_ session: UUID) async throws {
        guard current(session) else { throw expiredReview }
        guard try await released(net) else { throw liveLocked }
        guard current(session) else { throw expiredReview }
    }

    private func decode(_ data: Data?) throws -> PerpRecord? {
        guard let data else { return nil }
        do {
            let record = try JSONDecoder().decode(PerpRecord.self, from: data)
            try record.validate(user: signer.user, net: net)
            return record
        } catch { throw perpStorageError }
    }

    func record() throws -> PerpRecord? { try decode(files.read(key)) }

    func account(_ coin: String) async throws -> PerpAccount {
        let session = revision
        try await permit(session)
        let value = try await feed.account(net, user: signer.user, coin: coin, now: now)
        guard current(session) else { throw expiredReview }
        return value
    }

    private func snapshot(_ coin: String) async throws -> (PerpAccount, PerpSnapshot) {
        async let check = feed.account(net, user: signer.user, coin: coin, now: now)
        let prices = try await feed.snapshot(net, coin: coin, now: now)
        let account = try await check
        try account.check(prices, now: now())
        return (account, prices)
    }

    func prepare(_ coin: String, action: PerpAction, input: PerpInput) async throws -> PerpReview {
        invalidate()
        let session = revision
        try await permit(session)
        let previous = try files.read(key)
        guard try decode(previous)?.pending != true else { throw interruptedOrder }
        let chain = try await signer.chain()
        guard chain > 0, current(session) else { throw expiredReview }
        let (account, prices) = try await snapshot(coin)
        let quote: PerpQuote?
        switch action {
        case .isolate:
            try account.checkEntry(prices.row, leverage: input.leverage)
            guard account.setting != PerpSetting(isolated: true, leverage: input.leverage) else {
                throw PerpError("Already set. Refresh the account.")
            }
            quote = nil
        case .open:
            quote = try prices.ticket(input, now: now(), rate: account.rate)
        case .close:
            guard let position = account.position else { throw PerpError("Position no longer open.") }
            let close = PerpInput(side: position.side, leverage: position.setting.leverage)
            quote = try prices.ticket(close, now: now(), close: position.size, rate: account.rate)
        }
        if let quote { try account.checkOrder(quote) }
        guard current(session), try files.read(key) == previous else { throw expiredReview }
        let next = PerpReview(account: account, snapshot: prices, leverage: input.leverage, quote: quote,
                              chain: chain, previous: previous)
        review = next
        return next
    }

    @discardableResult
    func submit(_ r: PerpReview, onDispatch: () -> Void = {}) async throws -> PerpRecord {
        guard review === r else { throw expiredReview }
        review = nil
        guard !Self.dispatching else { throw PerpError("Another wallet action is in progress.") }
        Self.dispatching = true
        defer { Self.dispatching = false }
        let session = revision
        try await permit(session)
        guard try files.read(key) == r.previous, try await signer.chain() == r.chain, current(session) else { throw expiredReview }
        let nonce = now(), id = makeID()
        guard nonce >= r.account.checked, nonce < r.expires else { throw expiredReview }
        let action = try HyperAction(net: net, asset: r.market.id, leverage: r.leverage, quote: r.quote, id: id, nonce: nonce)
        let valid = { [self] in current(session) && (nonce..<(action.expires - 1000)).contains(now()) }
        let body: Data
        do {
            let signature = try await signer.sign(r.chain, action, valid)
            guard valid() else { throw expiredReview }
            body = try action.verifiedBody(signature: signature, user: signer.user)
        } catch {
            throw PerpError("Privy declined, expired or could not verify this signature. Nothing was submitted.")
        }
        let (account, prices) = try await snapshot(r.market.coin)
        try await permit(session)
        guard try await signer.chain() == r.chain, valid(), account.setting == r.account.setting,
              prices.row.id == r.market.id, prices.row.decimals == r.market.decimals,
              prices.row.maxLeverage == r.market.maxLeverage, prices.row.nextTier == r.market.nextTier else { throw expiredReview }
        try account.check(prices, now: now())
        if let q = r.quote {
            try account.checkOrder(q.reprice(prices, now: now(), deadline: action.expires))
            if q.closing, account.position?.entry != r.account.position?.entry { throw expiredReview }
        } else { try account.checkEntry(prices.row, leverage: r.leverage) }
        var record = PerpRecord(user: signer.user, net: net, coin: r.market.coin, id: id, leverage: r.leverage,
                                expires: action.expires, price: r.quote?.limit.perpString ?? "", size: r.quote?.size.perpString ?? "",
                                buy: r.quote?.buy ?? false, closing: r.quote?.closing ?? false)
        let pending = try JSONEncoder().encode(record)
        guard valid() else { throw expiredReview }
        try files.write(key, previous: r.previous, data: pending)
        // From here cancellation or a lost response is ambiguous. Do not retry.
        do {
            guard valid() else { throw expiredReview }
            try account.check(prices, now: now())
            onDispatch()
            let response = try await send(net, body)
            record.message = try record.receipt(response)
            record.pending = false
            try files.write(key, previous: pending, data: JSONEncoder().encode(record))
            return record
        } catch { throw interruptedOrder }
    }

    @discardableResult
    func reconcile(_ record: PerpRecord) async throws -> PerpRecord {
        guard !Self.dispatching else { throw PerpError("Another wallet action is in progress.") }
        Self.dispatching = true
        defer { Self.dispatching = false }
        let session = revision, previous = try files.read(key)
        guard current(session), try decode(previous) == record else { throw perpStorageError }
        var result = record
        if record.setting {
            let balance = try await feed.account(net, user: signer.user, coin: record.coin, now: now)
            guard balance.setting == PerpSetting(isolated: true, leverage: record.leverage) else {
                throw PerpError("Isolated leverage not yet verified.")
            }
            result.message = "Verified \(balance.setting.label) on \(record.coin). No order included."
        } else {
            let data = try await feed.info(net, ["type": "orderStatus", "user": signer.user, "oid": record.id])
            result.message = try record.finalStatus(data)
        }
        guard current(session) else { throw expiredReview }
        result.pending = false
        try files.write(key, previous: previous, data: JSONEncoder().encode(result))
        return result
    }
}
