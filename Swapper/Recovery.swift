import Foundation
import SolanaSwift

enum RecoveryQuery: Equatable {
    case order(String)
    case hash(String)
    case bitcoin(String)
    case solana(String)

    init?(_ input: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = UUID(uuidString: text) {
            self = .order(id.uuidString.lowercased())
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

extension LocalOrder {
    static func tracker(_ response: OrderResponse, matching query: RecoveryQuery) throws -> LocalOrder {
        func asset(_ id: String) -> Asset? {
            guard id.utf8.count <= 128, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }),
                  let parts = AssetRegistry.parseAssetId(id), AssetRegistry.chains[parts.chain] != nil else { return nil }
            return AssetRegistry.asset(id: id) ?? AssetRegistry.pseudoAsset(id: id)
        }
        guard response.format == "formatted", UUID(uuidString: response.id) != nil,
              let from = asset(response.from), let to = asset(response.to),
              query.matches(response, chain: from.chainMeta.type),
              !AssetRegistry.sameID(response.from, response.to),
              ["awaiting_deposit", "funded", "executing", "delivered", "refunded", "expired", "underfunded", "frozen"].contains(response.status),
              let amount = Amounts.canonical(response.amountIn),
              from.decimals.map({ (try? Amounts.baseUnitsString(amount, decimals: $0)) != nil }) ?? true,
              response.amountOut.map({ Amounts.isValid($0) || $0 == "0" }) ?? true,
              let created = ISO8601Parser.date(response.createdAt),
              let deadline = ISO8601Parser.date(response.depositDeadline), deadline > created,
              let recipient = response.toAddress,
              AddressValidator.isValid(chainId: to.chain, address: recipient),
              AddressValidator.isValid(chainId: from.chain, address: response.depositAddress),
              response.refundAddress.map({ AddressValidator.isValid(chainId: from.chain, address: $0) }) ?? true,
              response.depositTx.map({ RecoveryQuery($0)?.isTransaction(on: from.chainMeta.type) == true }) ?? true,
              response.payoutTx.map({ RecoveryQuery($0)?.isTransaction(on: response.status == "refunded" ? from.chainMeta.type : to.chainMeta.type) == true }) ?? true
        else { throw RiftError.decoding("Rift returned an unsupported or mismatched order. Check the reference or contact support.") }
        return LocalOrder(localId: UUID().uuidString, orderId: response.id, quoteId: response.quoteId,
                          fromId: from.id, toId: to.id, fromKind: from.kind.rawValue, toKind: to.kind.rawValue,
                          amountIn: amount, amountOut: response.amountOut, hopCount: 0, status: response.status,
                          depositAddress: response.depositAddress, depositDeadline: response.depositDeadline,
                          depositTx: response.depositTx, payoutTx: response.payoutTx, toAddress: recipient,
                          refundAddress: response.refundAddress, createdAt: created, trackingOnly: true)
    }
}
