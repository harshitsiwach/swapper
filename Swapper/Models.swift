import BigInt
import Foundation

// MARK: - Chains

enum ChainType: String, Codable {
    case evm
    case bitcoin
    case hyperliquid
    case solana
}

struct ChainMeta: Hashable, Codable {
    let id: String          // Rift chain name, e.g. "ethereum"
    let name: String        // Display name
    let type: ChainType
    let accentHex: UInt32
    let nativeSymbol: String
}

// MARK: - Assets

enum AssetKind: String, Codable, CaseIterable {
    case native, stable, token, vault, stock
}

struct Asset: Codable, Identifiable, Hashable {
    let id: String            // Rift asset id: "<chain>.<asset>"
    let chain: String
    let riftSymbol: String
    let ticker: String
    let name: String
    let kind: AssetKind
    let decimals: Int?
    let address: String?      // ERC-20 contract or SPL mint (nil for native)
    var custom: Bool = false

    var chainMeta: ChainMeta { AssetRegistry.chain(id: chain) }

    var isNative: Bool {
        address == nil && chainMeta.nativeSymbol == riftSymbol.lowercased()
    }

    var walletSupported: Bool {
        !custom && (isNative || address != nil) && AssetRegistry.asset(id: id) == self &&
        (id == "bitcoin.btc" || chainMeta.type == .solana || EVMNetwork.all[chain] != nil)
    }
}

// MARK: - Rift API

enum RiftValue {
    static func validID(_ id: String?) -> Bool {
        guard let id, id.utf8.count == 36, UUID(uuidString: id) != nil else { return false }
        return id.contains { $0 != "0" && $0 != "-" }
    }

    static func assetName(_ id: String) -> Bool {
        id.utf8.count <= 128 && id.range(of: #"^[A-Za-z0-9_-]+\.[A-Za-z0-9_.-]+\z"#, options: .regularExpression) != nil
    }

    static func amount(_ raw: String?, in asset: String, allowZero: Bool = false) -> String? {
        guard let raw, raw.utf8.count <= 100, raw == raw.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if allowZero, raw.range(of: #"^0+(\.0+)?$"#, options: .regularExpression) != nil { return "0" }
        guard let value = Amounts.canonical(raw) else { return nil }
        if let decimals = AssetRegistry.asset(id: asset)?.decimals,
           (try? Amounts.baseUnitsString(value, decimals: decimals)) == nil { return nil }
        return value
    }

    // Route quantities are formatted strings. Compare exact units even for an
    // intermediate token whose on-chain precision isn't in our registry.
    static func reconciles(_ gross: String, net: String, cost: String) -> Bool {
        let digits = [gross, net, cost].map { $0.split(separator: ".") }
        let places = digits.map { $0.count == 2 ? $0[1].count : 0 }
        let scale = places.max() ?? 0
        let units = zip(digits, places).compactMap { parts, precision in
            BigUInt(parts.joined() + String(repeating: "0", count: scale - precision))
        }
        return units.count == 3 && units[0] == units[1] + units[2]
    }
}

struct QuoteRequest: Encodable, Equatable {
    var format: String = "formatted"
    let from: String
    let to: String
    let amountIn: String
    var quoteMode: String = "fast"
    var includeCandidates: Bool?
    var integratorId: String? = "swapper"

    enum CodingKeys: String, CodingKey {
        case format, from, to
        case amountIn = "amount_in"
        case quoteMode = "quote_mode"
        case includeCandidates = "include_candidates"
        case integratorId = "integrator_id"
    }
}

struct RouteStep: Decodable, Hashable {
    let stepType: String      // "venue" | "delivery"
    let venue: String?
    let from: String?
    let to: String?
    let amountIn: String?
    let amountOut: String?
    let executionCost: String?
    let integratorFee: String?

    enum CodingKeys: String, CodingKey {
        case stepType = "type"
        case venue, from, to
        case amountIn = "amount_in"
        case amountOut = "amount_out"
        case executionCost = "execution_cost"
        case integratorFee = "integrator_fee"
    }

    var isVenue: Bool { stepType == "venue" }
}

struct QuoteResponse: Decodable, Hashable {
    let id: String
    let from: String
    let to: String
    let amountIn: String
    let estimatedAmountOut: String
    let estimatedExecutionCost: String?
    let route: [RouteStep]
    let expiresAt: String
    var candidates: RouteCandidates?
    var format: String?
    var quoteMode: String?
    var integratorFeeBps: Int?
    var integratorFeeRecipient: String?
    var integratorFee: String?
    var integratorFeeTx: String?

    enum CodingKeys: String, CodingKey {
        case id, from, to, route, format
        case amountIn = "amount_in"
        case estimatedAmountOut = "estimated_amount_out"
        case estimatedExecutionCost = "estimated_execution_cost"
        case candidates = "quote_candidates"
        case expiresAt = "expires_at"
        case quoteMode = "quote_mode"
        case integratorFeeBps = "integrator_fee_bps"
        case integratorFeeRecipient = "integrator_fee_recipient"
        case integratorFee = "integrator_fee"
        case integratorFeeTx = "integrator_fee_tx"
    }

    var venueSteps: [RouteStep] { route.filter { $0.isVenue } }
    var venues: [String] { venueSteps.map { $0.venue ?? "" } }
    var expiresDate: Date? { ISO8601Parser.date(expiresAt) }

    func matches(_ request: QuoteRequest, now: Date = Date()) -> Bool {
        guard RiftValue.validID(id), format == "formatted", format == request.format,
              quoteMode == nil || quoteMode == request.quoteMode, (expiresDate ?? .distantPast) > now,
              integratorFeeBps == nil, integratorFeeRecipient == nil, integratorFee == nil, integratorFeeTx == nil,
              AssetRegistry.sameID(from, request.from), AssetRegistry.sameID(to, request.to),
              !AssetRegistry.sameID(from, to), let input = RiftValue.amount(amountIn, in: from),
              input == Amounts.canonical(request.amountIn),
              let net = RiftValue.amount(estimatedAmountOut, in: to),
              let cost = RiftValue.amount(estimatedExecutionCost, in: to, allowZero: true),
              let delivery = route.last, delivery.stepType == "delivery" else { return false }
        var asset = from
        var amount = input
        for step in route.dropLast() {
            guard step.isVenue, let venue = step.venue, !venue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let source = step.from, AssetRegistry.sameID(asset, source),
                  let target = step.to, RiftValue.assetName(target),
                  RiftValue.amount(step.amountIn, in: source) == amount,
                  let output = RiftValue.amount(step.amountOut, in: target) else { return false }
            asset = target
            amount = output
        }
        return AssetRegistry.sameID(asset, to) && RiftValue.amount(delivery.amountIn, in: to) == amount &&
            RiftValue.amount(delivery.amountOut, in: to) == net &&
            RiftValue.amount(delivery.executionCost, in: to, allowZero: true) == cost &&
            RiftValue.amount(delivery.integratorFee, in: to, allowZero: true) == "0" &&
            RiftValue.reconciles(amount, net: net, cost: cost)
    }
}

struct CreateOrderRequest: Encodable {
    let quoteId: String
    let toAddress: String
    var refundAddress: String?
    let quoteExpiresAt: Date

    enum CodingKeys: String, CodingKey {
        case quoteId = "quote_id"
        case toAddress = "to_address"
        case refundAddress = "refund_address"
    }

    func encode(to encoder: Encoder) throws {
        // RiftClient encodes the body only after waiting in the keyless queue.
        guard quoteExpiresAt > Date() else { throw RiftError.http(status: 410, message: "Quote expired.") }
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(quoteId, forKey: .quoteId)
        try c.encode(toAddress, forKey: .toAddress)
        if let refundAddress, !refundAddress.isEmpty {
            try c.encode(refundAddress, forKey: .refundAddress)
        }
    }
}

struct OrderResponse: Decodable {
    let id: String
    let quoteId: String?
    let from: String
    let to: String
    let amountIn: String
    let amountOut: String?
    let payoutTx: String?
    let depositAddress: String
    let depositTx: String?
    let toAddress: String?
    let refundAddress: String?
    let status: String
    let depositDeadline: String?
    let createdAt: String?
    var format: String?
    var vaultId: String?
    var integratorFeeBps: Int?
    var integratorFeeRecipient: String?
    var integratorFee: String?
    var integratorFeeTx: String?

    enum CodingKeys: String, CodingKey {
        case id, from, to, status, format
        case quoteId = "quote_id"
        case amountIn = "amount_in"
        case amountOut = "amount_out"
        case payoutTx = "payout_tx"
        case depositAddress = "deposit_address"
        case depositTx = "deposit_tx"
        case toAddress = "to_address"
        case refundAddress = "refund_address"
        case depositDeadline = "deposit_deadline"
        case createdAt = "created_at"
        case vaultId = "vault_id"
        case integratorFeeBps = "integrator_fee_bps"
        case integratorFeeRecipient = "integrator_fee_recipient"
        case integratorFee = "integrator_fee"
        case integratorFeeTx = "integrator_fee_tx"
    }
}

struct FindByDepositResponse: Decodable {
    let orders: [OrderResponse]
}

struct APIErrorBody: Decodable {
    let error: String
}

enum ISO8601Parser {
    private static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let basic = ISO8601DateFormatter()

    static func date(_ s: String?) -> Date? {
        guard let s, s.utf8.count <= 35,
              s.range(of: #"^\d{4}-\d\d-\d\dT(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d+)?(?:Z|[+-](?:[01]\d|2[0-3]):[0-5]\d)\z"#,
                      options: .regularExpression) != nil else { return nil }
        // ISO8601DateFormatter can roll an impossible day into the next month.
        let day = String(s.prefix(10))
        guard let midnight = basic.date(from: day + "T00:00:00Z"), basic.string(from: midnight).hasPrefix(day) else { return nil }
        return fractional.date(from: s) ?? basic.date(from: s)
    }
}

// MARK: - Local order record (persisted)

struct LocalOrder: Codable, Identifiable, Hashable {
    var id: String { localId }
    let localId: String
    let orderId: String
    let quoteId: String?
    let fromId: String
    let toId: String
    let fromKind: String?
    let toKind: String?
    var amountIn: String
    var amountOut: String?
    var estimatedOut: String?
    var hopCount: Int
    var status: String
    let depositAddress: String
    var depositDeadline: String?
    var depositTx: String?
    var payoutTx: String?
    var toAddress: String?
    var refundAddress: String?
    var createdAt: Date
    var xpAwardedDelivered: Bool = false
    // Set before handing control to another app. A timeout is NOT a rejection.
    var walletPending: Bool?
    var submittedTx: String?
    var quotedVenues: [String]?
    var trackingOnly: Bool?
    var manualOnly: Bool?
    var vaultId: String?
    // The local history encoder drops fractional seconds from Date.
    var riftCreatedAt: String?

    func unpaid(at date: Date = Date()) -> Bool {
        guard trackingOnly != true, status == "awaiting_deposit", depositTx == nil, submittedTx == nil,
              payoutTx == nil, amountOut == nil, walletPending != true,
              RiftValue.validID(orderId), RiftValue.validID(quoteId), RiftValue.validID(vaultId),
              RiftValue.amount(estimatedOut, in: toId) != nil, RiftValue.amount(amountIn, in: fromId) != nil,
              let created = ISO8601Parser.date(riftCreatedAt), created <= date.addingTimeInterval(60),
              let deadline = ISO8601Parser.date(depositDeadline) else { return false }
        return deadline > created && deadline > date.addingTimeInterval(30)
    }

    func acceptsDeposit(at date: Date = Date()) -> Bool {
        manualOnly != true && unpaid(at: date)
    }

    var isTerminal: Bool {
        ["delivered", "refunded", "expired", "frozen", "underfunded"].contains(status)
    }
}
