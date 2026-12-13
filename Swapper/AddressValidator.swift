import CryptoKit
import CryptoSwift
import Foundation
import SolanaSwift

/// Destination (`to_address`, on the TO chain) / refund (on the FROM chain)
/// validation per chain type. Mirrors the web app's rules.
enum AddressValidator {

    static func isValid(chainId: String, address: String) -> Bool {
        let a = address.trimmingCharacters(in: .whitespaces)
        guard !a.isEmpty, AssetRegistry.chains[chainId] != nil else { return false }
        switch AssetRegistry.chain(id: chainId).type {
        case .evm, .hyperliquid:
            return isEVMAddress(a) && !AssetRegistry.all.contains {
                $0.chain == chainId && $0.address?.lowercased() == a.lowercased()
            }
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
        guard a.utf8.count == 42, matches(a, pattern: "^0x[a-fA-F0-9]{40}$"),
              a != "0x" + String(repeating: "0", count: 40) else { return false }
        let hex = String(a.dropFirst(2))
        if hex == hex.lowercased() || hex == hex.uppercased() { return true }
        let digest = SHA3(variant: .keccak256).calculate(for: Array(hex.lowercased().utf8))
        return hex.enumerated().allSatisfy { i, digit in
            let nibble = i.isMultiple(of: 2) ? digest[i / 2] >> 4 : digest[i / 2] & 15
            return !digit.isLetter || digit.isUppercase == (nibble >= 8)
        }
    }

    static func isBitcoinAddress(_ a: String) -> Bool {
        guard (26...90).contains(a.utf8.count) else { return false }
        if a.hasPrefix("1") || a.hasPrefix("3") {
            let bytes = Data(Base58.decode(a))
            guard bytes.count == 25, [0, 5].contains(bytes[0]), Base58.encode(bytes) == a else { return false }
            let hash = CryptoKit.SHA256.hash(data: Data(CryptoKit.SHA256.hash(data: bytes.prefix(21))))
            return hash.prefix(4).elementsEqual(bytes.suffix(4))
        }
        // BIP-173 / BIP-350, mainnet P2WPKH, P2WSH and Taproot.
        guard a == a.lowercased() || a == a.uppercased(), a.lowercased().hasPrefix("bc1") else { return false }
        let alphabet = Array("qpzry9x8gf2tvdw0s3jn54khce6mua7l")
        let words = a.lowercased().dropFirst(3).compactMap { alphabet.firstIndex(of: $0) }
        guard words.count == a.utf8.count - 3, let version = words.first,
              (version == 0 && [42, 62].contains(a.count)) || (version == 1 && a.count == 62),
              a.count == 42 || words[words.count - 7] & 15 == 0 else { return false }
        let generators = [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3]
        var checksum = 1
        for word in [3, 3, 0, 2, 3] + words {
            let top = checksum >> 25
            checksum = ((checksum & 0x1ffffff) << 5) ^ word
            for i in 0..<5 where top & (1 << i) != 0 { checksum ^= generators[i] }
        }
        return checksum == (version == 0 ? 1 : 0x2bc830a3)
    }

    static func isSolanaWallet(_ a: String) -> Bool {
        // Base58 alphabet, 32–44 chars, not the System Program id, and not a
        // known mint (sending output to a mint would strand funds).
        guard (32...44).contains(a.count),
              a.allSatisfy({ "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz".contains($0) })
        else { return false }
        let bytes = Base58.decode(a)
        guard bytes.count == 32, Base58.encode(bytes) == a,
              a != "11111111111111111111111111111111" else { return false }
        let knownMint = AssetRegistry.all.contains { $0.chain == "solana" && $0.address == a }
        return !knownMint
    }

    static func explorerTxURL(chainId: String, hash: String) -> URL? {
        let meta = AssetRegistry.chain(id: chainId)
        switch meta.type {
        case .solana: return URL(string: "https://solscan.io/tx/\(hash)")
        case .bitcoin: return URL(string: "https://mempool.space/tx/\(hash)")
        case .evm:
            guard let network = EVMNetwork.all[meta.id] else { return nil }
            return URL(string: "https://\(network.explorer)/tx/\(hash)")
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
