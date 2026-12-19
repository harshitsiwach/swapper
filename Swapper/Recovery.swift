import Foundation
import SolanaSwift

enum RecoveryQuery: Equatable {
    case order(String)
    case hash(String)
    case bitcoin(String)
    case solana(String)

    init?(_ input: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if RiftValue.validID(text) {
            self = .order(text.lowercased())
        } else if text.lowercased().hasPrefix("0x"), BitcoinTransfer.validID(String(text.dropFirst(2))) {
            self = .hash(text.lowercased())
        } else if BitcoinTransfer.validID(text) {
            self = .bitcoin(text.lowercased())
        } else {
            guard (64...88).contains(text.utf8.count), text.utf8.allSatisfy({ $0 < 128 }) else { return nil }
            let bytes = Base58.decode(text)
            guard bytes.count == 64, bytes.contains(where: { $0 != 0 }), Base58.encode(bytes) == text else { return nil }
            self = .solana(text)
        }
    }

    var value: String {
        switch self {
        case .order(let id), .hash(let id), .bitcoin(let id), .solana(let id): return id
        }
    }

    func isTransaction(on chain: ChainType) -> Bool {
        switch (self, chain) {
        case (.hash, .evm), (.hash, .hyperliquid), (.bitcoin, .bitcoin), (.solana, .solana): return true
        default: return false
        }
    }

    func matches(_ response: OrderResponse, chain: ChainType) -> Bool {
        if case .order = self { return value == response.id.lowercased() }
        return isTransaction(on: chain) && response.depositTx.flatMap(RecoveryQuery.init) == self
    }
}

extension OrderResponse {
    static func sameAddress(_ a: String?, _ b: String?) -> Bool {
        if let a, let b, a.hasPrefix("0x") { return a.lowercased() == b.lowercased() }
        return a == b
    }

    // Creation, status checks and transaction lookups all return the same invoice.
    func verified() throws -> (source: Asset, target: Asset, amount: String, created: Date) {
        func asset(_ id: String) -> Asset? {
            guard RiftValue.assetName(id),
                  let parts = AssetRegistry.parseAssetId(id), AssetRegistry.chains[parts.chain] != nil else { return nil }
            return AssetRegistry.asset(id: id) ?? AssetRegistry.pseudoAsset(id: id)
        }
        func address(_ value: String, on asset: Asset) -> Bool {
            value == value.trimmingCharacters(in: .whitespacesAndNewlines) &&
                AddressValidator.isValid(chainId: asset.chain, address: value)
        }
        func transaction(_ value: String, on asset: Asset) -> Bool {
            value == value.trimmingCharacters(in: .whitespacesAndNewlines) &&
                RecoveryQuery(value)?.isTransaction(on: asset.chainMeta.type) == true
        }
        guard format == "formatted", RiftValue.validID(id), RiftValue.validID(quoteId), RiftValue.validID(vaultId),
              integratorFeeBps == nil, integratorFeeRecipient == nil, integratorFee == nil, integratorFeeTx == nil,
              let source = asset(from), let target = asset(to), !AssetRegistry.sameID(from, to),
              ["awaiting_deposit", "funded", "executing", "delivered", "refunded", "expired", "underfunded", "frozen"].contains(status),
              let amount = RiftValue.amount(amountIn, in: from),
              let created = ISO8601Parser.date(createdAt), created <= Date().addingTimeInterval(60),
              let deadline = ISO8601Parser.date(depositDeadline), deadline > created,
              let toAddress, address(toAddress, on: target), address(depositAddress, on: source),
              refundAddress.map({ address($0, on: source) }) ?? true,
              !Self.sameAddress(depositAddress, toAddress), !Self.sameAddress(depositAddress, refundAddress),
              depositTx.map({ transaction($0, on: source) }) ?? true
        else { throw RiftError.decoding("Rift returned an unsupported or mismatched order. Check the reference or contact support.") }
        if status == "delivered" || status == "refunded" {
            let payout = status == "refunded" ? source : target
            guard let payoutTx, transaction(payoutTx, on: payout),
                  RiftValue.amount(amountOut, in: payout.id, allowZero: true) != nil else {
                throw RiftError.decoding("Rift did not return a verifiable settlement. Check the order again.")
            }
        } else if payoutTx != nil || amountOut != nil {
            throw RiftError.decoding("Rift reported a payout before settlement. Check the order again.")
        }
        return (source, target, amount, created)
    }

    func matches(_ current: LocalOrder) -> Bool {
        guard !current.isTerminal, let details = try? verified(), id == current.orderId, quoteId == current.quoteId,
              current.vaultId == nil || current.vaultId == vaultId,
              current.riftCreatedAt == nil || current.riftCreatedAt == createdAt,
              ISO8601Parser.date(depositDeadline) == ISO8601Parser.date(current.depositDeadline),
              AssetRegistry.sameID(from, current.fromId), AssetRegistry.sameID(to, current.toId),
              details.amount == Amounts.canonical(current.amountIn),
              Self.sameAddress(depositAddress, current.depositAddress), Self.sameAddress(toAddress, current.toAddress),
              Self.sameAddress(refundAddress, current.refundAddress) || (current.refundAddress == nil && status != "awaiting_deposit"),
              status != "awaiting_deposit" || current.status == "awaiting_deposit",
              status != "funded" || current.status != "executing" else { return false }
        if let seen = current.depositTx {
            guard let depositTx else { return false }
            return details.source.chainMeta.type == .bitcoin || RecoveryQuery(seen) == RecoveryQuery(depositTx)
        }
        return true
    }
}

extension LocalOrder {
    static func tracker(_ response: OrderResponse, matching query: RecoveryQuery) throws -> LocalOrder {
        let (from, to, amount, created) = try response.verified()
        guard query.matches(response, chain: from.chainMeta.type) else {
            throw RiftError.decoding("The order does not match this reference.")
        }
        return LocalOrder(localId: UUID().uuidString, orderId: response.id, quoteId: response.quoteId,
                          fromId: from.id, toId: to.id, fromKind: from.kind.rawValue, toKind: to.kind.rawValue,
                          amountIn: amount, amountOut: response.amountOut, hopCount: 0, status: response.status,
                          depositAddress: response.depositAddress, depositDeadline: response.depositDeadline,
                          depositTx: response.depositTx, payoutTx: response.payoutTx, toAddress: response.toAddress,
                          refundAddress: response.refundAddress, createdAt: created, trackingOnly: true,
                          vaultId: response.vaultId, riftCreatedAt: response.createdAt)
    }
}
