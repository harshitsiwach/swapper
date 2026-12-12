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

enum DepositMode: String {
    /// Deposit is sent from the user's own wallet app; Swapper shows the
    /// deposit address/QR and tracks the order. (In-app signing via
    /// WalletConnect/Reown is the documented next integration — see README.)
    case guided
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

    var depositMode: DepositMode { .guided }
}

// MARK: - Rift API

struct QuoteRequest: Encodable {
    var format: String = "formatted"
    let from: String
    let to: String
    let amountIn: String
    var quoteMode: String = "fast"
    var integratorId: String? = "swapper"

    enum CodingKeys: String, CodingKey {
        case format, from, to
        case amountIn = "amount_in"
        case quoteMode = "quote_mode"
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

    enum CodingKeys: String, CodingKey {
        case id, from, to, route
        case amountIn = "amount_in"
        case estimatedAmountOut = "estimated_amount_out"
        case estimatedExecutionCost = "estimated_execution_cost"
        case expiresAt = "expires_at"
    }

    var venueSteps: [RouteStep] { route.filter { $0.isVenue } }
    var expiresDate: Date? { ISO8601Parser.date(expiresAt) }
}

struct CreateOrderRequest: Encodable {
    let quoteId: String
    let toAddress: String
    var refundAddress: String?

    enum CodingKeys: String, CodingKey {
        case quoteId = "quote_id"
        case toAddress = "to_address"
        case refundAddress = "refund_address"
    }

    func encode(to encoder: Encoder) throws {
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

    enum CodingKeys: String, CodingKey {
        case id, from, to, status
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
    }
}

struct FindByDepositResponse: Decodable {
    let orders: [OrderResponse]
}

struct APIErrorBody: Decodable {
    let error: String
}

enum ISO8601Parser {
    static func date(_ s: String?) -> Date? {
        guard let s else { return nil }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = plain.date(from: s) { return d }
        let basic = ISO8601DateFormatter()
        basic.formatOptions = [.withInternetDateTime]
        return basic.date(from: s)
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

    var isTerminal: Bool {
        ["delivered", "refunded", "expired", "frozen", "underfunded"].contains(status)
    }
}
