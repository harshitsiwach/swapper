import Foundation

/// Destination (`to_address`, on the TO chain) / refund (on the FROM chain)
/// validation per chain type. Mirrors the web app's rules.
enum AddressValidator {

    static func isValid(chainId: String, address: String) -> Bool {
        let a = address.trimmingCharacters(in: .whitespaces)
        if a.isEmpty { return false }
        switch AssetRegistry.chain(id: chainId).type {
        case .evm, .hyperliquid:
            return isEVMAddress(a)
        case .bitcoin:
            return isBitcoinAddress(a)
        case .solana:
            return isSolanaWallet(a)
        }
    }

    static func hint(chainId: String) -> String {
        let meta = AssetRegistry.chain(id: chainId)
        switch meta.type {
        case .evm: return "0x… address on \(meta.name)"
        case .hyperliquid: return "Your Hyperliquid account address (0x…)"
        case .bitcoin: return "Bitcoin address (bc1q… preferred)"
        case .solana: return "Solana wallet address (Base58, not a token account)"
        }
    }

    static func isEVMAddress(_ a: String) -> Bool {
        matches(a, pattern: "^0x[a-fA-F0-9]{40}$")
    }

    static func isBitcoinAddress(_ a: String) -> Bool {
        matches(a, pattern: "^(bc1q[a-z0-9]{38,59}|bc1p[a-z0-9]{58,}|tb1q[a-z0-9]{38,59}|[13][a-km-zA-HJ-NP-Z1-9]{25,34})$")
    }

    static func isSolanaWallet(_ a: String) -> Bool {
        // Base58 alphabet, 32–44 chars, not the System Program id, and not a
        // known mint (sending output to a mint would strand funds).
        guard (32...44).contains(a.count),
              a.allSatisfy({ "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz".contains($0) })
        else { return false }
        if a == "11111111111111111111111111111111" { return false }
        let knownMint = AssetRegistry.all.contains { $0.chain == "solana" && $0.address == a }
        return !knownMint
    }

    static func explorerTxURL(chainId: String, hash: String) -> URL? {
        let meta = AssetRegistry.chain(id: chainId)
        switch meta.type {
        case .solana: return URL(string: "https://solscan.io/tx/\(hash)")
        case .bitcoin: return URL(string: "https://mempool.space/tx/\(hash)")
        case .evm:
            let explorers: [String: String] = [
                "ethereum": "https://etherscan.io/tx",
                "base": "https://basescan.org/tx",
                "arbitrum": "https://arbiscan.io/tx",
                "polygon": "https://polygonscan.com/tx",
                "bsc": "https://bscscan.com/tx",
                "robinhood": "https://robinhoodchain.blockscout.com/tx",
            ]
            guard let base = explorers[meta.id] else { return nil }
            return URL(string: "\(base)/\(hash)")
        case .hyperliquid:
            return nil
        }
    }

    private static func matches(_ s: String, pattern: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let range = NSRange(s.startIndex..., in: s)
        return regex.firstMatch(in: s, range: range) != nil
    }
}
