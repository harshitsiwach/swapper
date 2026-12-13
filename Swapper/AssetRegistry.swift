import Foundation

// Asset registry built from the Rift docs (llms.txt token list).
// Only built-in native assets and verified contracts/mints can request a transfer.
// Resolve unknown decimals on-chain; never infer them from a ticker.

enum AssetRegistry {

    static let chains: [String: ChainMeta] = [
        "ethereum":    ChainMeta(id: "ethereum",    name: "Ethereum",    type: .evm,          accentHex: 0x627EEA, nativeSymbol: "eth"),
        "base":        ChainMeta(id: "base",        name: "Base",        type: .evm,          accentHex: 0x0052FF, nativeSymbol: "eth"),
        "arbitrum":    ChainMeta(id: "arbitrum",    name: "Arbitrum",    type: .evm,          accentHex: 0x28A0F0, nativeSymbol: "eth"),
        "polygon":     ChainMeta(id: "polygon",     name: "Polygon",     type: .evm,          accentHex: 0x8247E5, nativeSymbol: "pol"),
        "bsc":         ChainMeta(id: "bsc",         name: "BNB Chain",   type: .evm,          accentHex: 0xF0B90B, nativeSymbol: "bnb"),
        "ink":         ChainMeta(id: "ink",         name: "Ink",         type: .evm,          accentHex: 0x5B8DFF, nativeSymbol: "eth"),
        "mantle":      ChainMeta(id: "mantle",      name: "Mantle",      type: .evm,          accentHex: 0x65D4B0, nativeSymbol: "mnt"),
        "gnosis":      ChainMeta(id: "gnosis",      name: "Gnosis",      type: .evm,          accentHex: 0x04795B, nativeSymbol: "xdai"),
        "fraxtal":     ChainMeta(id: "fraxtal",     name: "Fraxtal",     type: .evm,          accentHex: 0x5F81FF, nativeSymbol: "frax"),
        "plasma":      ChainMeta(id: "plasma",      name: "Plasma",      type: .evm,          accentHex: 0xA7F8E8, nativeSymbol: "xpl"),
        "robinhood":   ChainMeta(id: "robinhood",   name: "Robinhood",   type: .evm,          accentHex: 0x00C805, nativeSymbol: "eth"),
        "bitcoin":     ChainMeta(id: "bitcoin",     name: "Bitcoin",     type: .bitcoin,      accentHex: 0xF7931A, nativeSymbol: "btc"),
        "hyperliquid": ChainMeta(id: "hyperliquid", name: "Hyperliquid", type: .hyperliquid,  accentHex: 0x6BFFCE, nativeSymbol: "hype"),
        "solana":      ChainMeta(id: "solana",      name: "Solana",      type: .solana,       accentHex: 0x9945FF, nativeSymbol: "sol"),
    ]

    static func chain(id: String) -> ChainMeta {
        chains[id.lowercased()] ?? ChainMeta(id: id, name: id, type: .evm, accentHex: 0xFF4FA3, nativeSymbol: "")
    }

    private static func A(_ chain: String, _ riftSymbol: String, _ ticker: String, _ name: String,
                          _ kind: AssetKind, _ decimals: Int?, _ address: String? = nil) -> Asset {
        Asset(id: "\(chain).\(riftSymbol)", chain: chain, riftSymbol: riftSymbol,
              ticker: ticker, name: name, kind: kind, decimals: decimals, address: address)
    }

    static let all: [Asset] = [
        // Ethereum
        A("ethereum", "eth", "ETH", "Ether", .native, 18),
        A("ethereum", "usdc", "USDC", "USD Coin", .stable, 6, "0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48"),
        A("ethereum", "usdt", "USDT", "Tether", .stable, 6, "0xdAC17F958D2ee523a2206206994597C13D831ec7"),
        A("ethereum", "weth", "WETH", "Wrapped Ether", .token, 18, "0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2"),
        A("ethereum", "steakhouseUSDCHighYield", "bbqUSDC", "Steakhouse USDC High Yield (Morpho)", .vault, 18, "0xbeeff2C5bF38f90e3482a8b19F12E5a6D2FCa757"),
        // Base
        A("base", "eth", "ETH", "Ether", .native, 18),
        A("base", "usdc", "USDC", "USD Coin", .stable, 6, "0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913"),
        A("base", "usdt", "USDT", "Tether (bridged)", .stable, 6, "0xfde4c96c8593536e31f229ea8f37b2ada2699bb2"),
        A("base", "weth", "WETH", "Wrapped Ether", .token, 18, "0x4200000000000000000000000000000000000006"),
        A("base", "steakhouseUSDC", "steakUSDC", "Steakhouse USDC (Morpho)", .vault, nil, "0xbeef010f9cb27031ad51e3333f9af9c6b1228183"),
        A("base", "gauntletUSDCPrimeV2", "gtUSDCp", "Gauntlet USDC Prime V2 (Morpho)", .vault, nil, "0x050ce30b927da55177a4914ec73480238bad56f0"),
        // Arbitrum
        A("arbitrum", "eth", "ETH", "Ether", .native, 18),
        A("arbitrum", "usdc", "USDC", "USD Coin", .stable, 6, "0xaf88d065e77c8cc2239327c5edb3a432268e5831"),
        A("arbitrum", "usdt0", "USDT0", "Tether0", .stable, 6, "0xfd086bc7cd5c481dcc9c85ebe478a1c0b69fcbb9"),
        // Polygon
        A("polygon", "pol", "POL", "Polygon Eco Token", .native, 18),
        A("polygon", "usdc", "USDC", "USD Coin", .stable, 6, "0x3c499c542cef5e3811e1192ce70d8cc03d5c3359"),
        A("polygon", "usdt0", "USDT0", "Tether0", .stable, 6, "0xc2132d05d31c914a87c6611c10748aeb04b58e8f"),
        // BNB Chain
        A("bsc", "bnb", "BNB", "BNB", .native, 18),
        A("bsc", "usdt", "USDT", "Tether (BSC-USD)", .stable, nil, "0x55d398326f99059ff775485246999027b3197955"),
        A("bsc", "usdc", "USDC", "USD Coin (BSC)", .stable, nil, "0x8ac76a51cc950d9822d68b83fe1ad97b32cd580d"),
        // Ink / Mantle / Gnosis / Plasma / Fraxtal
        A("ink", "eth", "ETH", "Ether", .native, 18),
        A("ink", "usdc", "USDC", "USD Coin", .stable, 6, "0x2d270e6886d130d724215a266106e6832161eaed"),
        A("mantle", "mnt", "MNT", "Mantle", .native, 18),
        A("mantle", "usdc", "USDC", "USD Coin (bridged)", .stable, 6, "0x09bc4e0d864854c6afb6eb9a9cdf58ac190d0df9"),
        A("gnosis", "xdai", "xDAI", "xDAI", .native, 18),
        A("gnosis", "usdc", "USDC.e", "USD Coin (bridged)", .stable, 6, "0x2a22f9c3b484c3629090feed35f17ff8f88f76f0"),
        A("plasma", "xpl", "XPL", "Plasma", .native, 18),
        A("plasma", "usdc", "USDC", "USD Coin", .stable, 6, "0x2d661c89d812261039af9764eceaaee884f5f67f"),
        A("fraxtal", "frax", "FRAX", "Frax", .native, 18),
        // Robinhood (tokenized stocks)
        A("robinhood", "eth", "ETH", "Ether", .native, 18),
        A("robinhood", "nvda", "NVDA", "NVIDIA (tokenized)", .stock, 18, "0xd0601CE157Db5bdC3162BbaC2a2C8aF5320D9EEC"),
        A("robinhood", "aapl", "AAPL", "Apple (tokenized)", .stock, nil, "0xaf3d76f1834a1d425780943c99ea8a608f8a93f9"),
        // Bitcoin
        A("bitcoin", "btc", "BTC", "Bitcoin", .native, 8),
        // Hyperliquid (guided deposits)
        A("hyperliquid", "usdc", "USDC", "USD Coin (HyperCore)", .stable, 6, "0x6d1e7cde53ba9467b783cb7c530ce054"),
        A("hyperliquid", "hype", "HYPE", "Hyperliquid", .native, 18),
        A("hyperliquid", "btc", "UBTC", "Unit Bitcoin (HyperCore)", .token, nil, "0x8f254b963e8468305d409b33aa137c67"),
        A("hyperliquid", "eth", "UETH", "Unit Ether (HyperCore)", .token, nil, "0xe1edd30daaf5caac3fe63569e24748da"),
        // Solana
        A("solana", "sol", "SOL", "Solana", .native, 9),
        A("solana", "usdc", "USDC", "USD Coin", .stable, 6, "EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v"),
        A("solana", "usdt", "USDT", "Tether", .stable, 6, "Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB"),
        A("solana", "pyusd", "PYUSD", "PayPal USD", .stable, 6, "2b1kV6DkPAnxd5ixfnxCpjxmKwqjjaYmCZfHsFu24GXo"),
        A("solana", "jitosol", "JitoSOL", "Jito Staked SOL", .token, nil, "J1toso1uCk3RLmjorhTtrVwY9HJ7X8V9yYac6Y7kGCPn"),
        A("solana", "nvda", "NVDA", "NVIDIA (Backpack tokenized)", .stock, nil, "NVDAVuiB7hwd3m5Wa1JuHNovPaPG6BH1QNztbKFxNjv"),
        A("solana", "aapl", "AAPL", "Apple (Backpack tokenized)", .stock, nil, "AAPLEDt8RpzPgXyhvFzkMBofvFSQw9gpeMCoUdPdLnB8"),
    ]

    private static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    static func asset(id: String, in list: [Asset]? = nil) -> Asset? {
        if list == nil, let exact = byID[id] { return exact }
        // Rift aliases are case insensitive, but Solana mints are not.
        return (list ?? all).first { sameID($0.id, id) }
    }

    static func sameID(_ lhs: String, _ rhs: String) -> Bool {
        guard let a = parseAssetId(lhs), let b = parseAssetId(rhs), a.chain == b.chain else { return false }
        if a.chain == "solana", a.asset.count >= 32 || b.asset.count >= 32 { return a.asset == b.asset }
        return a.asset.lowercased() == b.asset.lowercased()
    }

    static func search(_ query: String, in list: [Asset]? = nil) -> [Asset] {
        let haystack = list ?? all
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty { return haystack }
        return haystack.filter {
            $0.id.lowercased().contains(q)
                || $0.ticker.lowercased().contains(q)
                || $0.name.lowercased().contains(q)
                || chain(id: $0.chain).name.lowercased().contains(q)
        }
    }

    static func parseAssetId(_ id: String) -> (chain: String, asset: String)? {
        guard let dot = id.firstIndex(of: "."), dot != id.startIndex else { return nil }
        let after = id.index(after: dot)
        guard after != id.endIndex else { return nil }
        return (String(id[..<dot]).lowercased(), String(id[after...]))
    }

    static func pseudoAsset(id: String) -> Asset? {
        guard let p = parseAssetId(id) else { return nil }
        return Asset(id: id, chain: p.chain, riftSymbol: p.asset,
                     ticker: String(p.asset.uppercased().prefix(12)), name: id,
                     kind: .token, decimals: nil, address: nil)
    }

    static func shortAssetLabel(_ id: String?) -> String {
        guard let id, let p = parseAssetId(id) else { return "—" }
        let part = p.asset
        let alnum = part.allSatisfy { $0.isLetter || $0.isNumber }
        if alnum && part.count >= 2 && part.count <= 12 {
            return part.uppercased()
        }
        return String(part.prefix(6)) + "…"
    }
}
